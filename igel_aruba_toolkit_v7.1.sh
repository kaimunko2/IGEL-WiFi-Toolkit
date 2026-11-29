#!/bin/sh
# IGEL Aruba WLAN Field Analyzer v7.1
# POSIX/BusyBox compatible.
#
# Ziel:
# - Begehung funktioniert immer, auch ohne Aruba Central Exporte.
# - Aruba Central Exporte werden optional automatisch importiert, wenn vorhanden.
# - Unvollständige Exporte führen nicht zum Abbruch, sondern zu n/a/UNKNOWN.
# - Zusätzliche Ausgabedateien:
#   roaming_events.csv
#   rf_health.csv
#   ap_neighbors.csv
#   client_history.csv
#   roaming_timeline.csv
#
# Nutzung:
#   ./igel_aruba_toolkit_v7.1.sh survey wlan0 2 600 10.10.10.50 "Station_A" /tmp/central_exports
#   ./igel_aruba_toolkit_v7.1.sh survey wlan0 2 600 "" "Station_A"
#   ./igel_aruba_toolkit_v7.1.sh assess wlan0 /tmp/central_exports
#   ./igel_aruba_toolkit_v7.1.sh import [export_dir] [iface]
#   ./igel_aruba_toolkit_v7.1.sh package <run_dir>
#   ./igel_aruba_toolkit_v7.1.sh help

VERSION="7.1"
RUN_TS="$(date +%Y%m%d_%H%M%S)"
OUTDIR="${IGEL_TOOLKIT_OUTDIR:-/tmp}"
BASE="${OUTDIR}/igel_aruba_toolkit_${RUN_TS}"

AP_MAP="$BASE/aruba_ap_inventory.map"
RADIO_MAP="$BASE/aruba_radio.map"
CLIENT_MAP="$BASE/aruba_clients.map"

EVENT_LOG="$BASE/live_events.log"
HISTORY_LOG="$BASE/live_history.log"

ROAM_EVENTS="$BASE/roaming_events.csv"
RF_HEALTH="$BASE/rf_health.csv"
AP_NEIGHBORS="$BASE/ap_neighbors.csv"
CLIENT_HISTORY="$BASE/client_history.csv"
ROAM_TIMELINE="$BASE/roaming_timeline.csv"

# Run directory and map files are created lazily by the commands that need
# them (survey, point, assess, import); help and errors create nothing.
init_run_dir() {
  umask 077
  mkdir -p "$BASE" 2>/dev/null || { echo "FEHLER: Ausgabeordner $BASE kann nicht angelegt werden" >&2; exit 1; }
  : > "$AP_MAP"
  : > "$RADIO_MAP"
  : > "$CLIENT_MAP"
}

cmd_exists() { command -v "$1" >/dev/null 2>&1; }
safe_name() { echo "$1" | sed 's/[^A-Za-z0-9_.-]/_/g'; }
lower_mac() { echo "$1" | tr 'A-F' 'a-f'; }
mac_prefix5() { echo "$1" | tr 'A-F' 'a-f' | awk -F: '{print $1":"$2":"$3":"$4":"$5}'; }
csv_escape() { printf '%s' "$1" | tr '\r\n;' '   '; }

print_help() {
  cat <<EOF
IGEL Aruba WLAN Field Analyzer v$VERSION

Kommandos:
  import [export_dir] [iface]
      Aruba Central CSV-Exporte einlesen. Optional. iface (Standard wlan0)
      bestimmt die eigene MAC fuer den Client-Filter.

  assess [iface] [export_dir]
      Geraeteanalyse erzeugen. Exporte optional.

  survey [iface] [interval] [duration_seconds] [ping_target] [location] [export_dir]
      Kontinuierliche Roaming-Messung mit Dashboard-Live-Log.
      Funktioniert auch ohne export_dir.
      duration_seconds=0 bedeutet unbegrenzt bis Ctrl+C.

  point [iface] "location" [ping_target] [export_dir]
      Einzelmessung fuer einen Messpunkt.

  package run_dir
      Vorhandenes Ausgabeverzeichnis als ZIP oder TAR.GZ archivieren.

Beispiele:
  ./igel_aruba_toolkit_v7.1.sh survey wlan0 2 600 "" "Station_A"
  ./igel_aruba_toolkit_v7.1.sh survey wlan0 2 600 "" "Station_A" /tmp/central_exports

Ausgabeordner:
  ${OUTDIR}/igel_aruba_toolkit_<YYYYMMDD_HHMMSS>
  (wird erst beim Start von import, assess, survey oder point angelegt)
EOF
}

run_cmd() {
  _rc_NAME="$1"; shift
  _rc_OUT="$BASE/$(safe_name "$_rc_NAME").txt"
  { echo "===== $_rc_NAME ====="; echo "Command: $*"; echo "Timestamp: $(date)"; echo; "$@" 2>&1; } > "$_rc_OUT"
}

run_shell() {
  _rs_NAME="$1"; _rs_CMD="$2"
  _rs_OUT="$BASE/$(safe_name "$_rs_NAME").txt"
  { echo "===== $_rs_NAME ====="; echo "Command: $_rs_CMD"; echo "Timestamp: $(date)"; echo; sh -c "$_rs_CMD" 2>&1; } > "$_rs_OUT"
}

freq_to_channel() {
  _fc_F="$1"
  case "$_fc_F" in ''|*[!0-9]*) echo ""; return ;; esac
  if [ "$_fc_F" -ge 2412 ] 2>/dev/null && [ "$_fc_F" -le 2472 ] 2>/dev/null; then echo $(( (_fc_F - 2407) / 5 ))
  elif [ "$_fc_F" -eq 2484 ] 2>/dev/null; then echo 14
  elif [ "$_fc_F" -ge 5000 ] 2>/dev/null && [ "$_fc_F" -le 5900 ] 2>/dev/null; then echo $(( (_fc_F - 5000) / 5 ))
  elif [ "$_fc_F" -ge 5955 ] 2>/dev/null; then echo $(( (_fc_F - 5950) / 5 ))
  else echo ""; fi
}

get_gateway() { ip route 2>/dev/null | awk '/default/ {print $3; exit}'; }
get_active_conn() { nmcli -t -f NAME,DEVICE connection show --active 2>/dev/null | awk -F: -v iface="$1" '$2==iface {print $1; exit}'; }
ping_once_ms() { [ -z "$1" ] && echo "" && return; ping -c 1 -W 1 "$1" 2>/dev/null | awk -F'time=' '/time=/ {print $2}' | awk '{print $1; exit}'; }
get_width() { iw dev "$1" info 2>/dev/null | awk -F'width: ' '/width:/ {print $2}' | awk -F',' '{print $1; exit}'; }
get_channel() { iw dev "$1" info 2>/dev/null | awk '/channel/ {print $2; exit}'; }
get_own_wlan_mac() { iw dev "$1" info 2>/dev/null | awk '/addr/ {print tolower($2); exit}'; }

get_link_field() {
  _glf_FIELD="$1"; _glf_FILE="$2"
  case "$_glf_FIELD" in
    bssid) awk '/Connected to/ {print $3; exit}' "$_glf_FILE" ;;
    ssid) awk -F'SSID: ' '/SSID:/ {print $2; exit}' "$_glf_FILE" ;;
    freq) awk '/freq:/ {print $2; exit}' "$_glf_FILE" ;;
    rssi) awk '/signal:/ {print $2; exit}' "$_glf_FILE" ;;
    rxrate) awk -F'rx bitrate: ' '/rx bitrate/ {print $2; exit}' "$_glf_FILE" ;;
    txrate) awk -F'tx bitrate: ' '/tx bitrate/ {print $2; exit}' "$_glf_FILE" ;;
  esac
}

extract_rate_mbps() { echo "$1" | awk '{print $1}'; }
extract_phy() { echo "$1" | grep -q "HE-" && echo "11ax/HE" && return; echo "$1" | grep -q "VHT-" && echo "11ac/VHT" && return; echo "$1" | grep -q "HT-" && echo "11n/HT" && return; echo "unknown"; }
extract_mcs() { echo "$1" | awk '{for(i=1;i<=NF;i++){if($i~"MCS" && (i+1)<=NF) print $(i+1)}}' | head -1; }
extract_nss() { echo "$1" | awk '{for(i=1;i<=NF;i++){if($i~"NSS" && (i+1)<=NF) print $(i+1)}}' | head -1; }

parse_scan_to_file() {
  _psf_if="$1"; _psf_out="$2"
  iw dev "$_psf_if" scan 2>/dev/null | awk '
    /^BSS / {
      if (bssid != "") print bssid ";" ssid ";" signal ";" freq
      bssid=$2
      gsub(/\(on.*/, "", bssid)
      ssid=""; signal=""; freq=""
    }
    /freq:/ {freq=$2}
    /signal:/ {signal=$2}
    /^[ \t]*SSID:/ {ssid=$0; sub(/^[ \t]*SSID: /, "", ssid)}
    END {if (bssid != "") print bssid ";" ssid ";" signal ";" freq}' > "$_psf_out"
}

detect_csv_type() {
  _dct_FILE="$1"
  _dct_HEADER="$(head -1 "$_dct_FILE" 2>/dev/null | tr 'a-z' 'A-Z')"
  echo "$_dct_HEADER" | grep -q "RADIO MAC ADDRESS" && echo "radio" && return
  echo "$_dct_HEADER" | grep -q "DEVICE NAME" && echo "$_dct_HEADER" | grep -q "LLDP" && echo "ap" && return
  echo "$_dct_HEADER" | grep -q "CLIENT NAME" && echo "$_dct_HEADER" | grep -q "BSSID" && echo "client" && return
  echo "unknown"
}

# Shared awk source for all Central CSV imports (POSIX awk, no \x escapes).
# Handles quoted fields with commas and "" escapes, UTF-8 BOM (passed in -v bom),
# CRLF (-v cr), any column order, case-insensitive trimmed headers.
# Not supported: line breaks inside quoted fields.
# The program that uses it must define emit(); val("HEADER NAME") returns the
# trimmed value of that column in the current row (";" replaced by " ", because
# the .map files are ";"-separated). Missing columns give "".
CSV_AWK_LIB='
function csv_trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function csv_split(line, arr,   n, i, c, inq, cur, len) {
  split("", arr); n = 0; cur = ""; inq = 0; len = length(line)
  for (i = 1; i <= len; i++) {
    c = substr(line, i, 1)
    if (inq) {
      if (c == "\"") { if (substr(line, i + 1, 1) == "\"") { cur = cur "\""; i++ } else inq = 0 }
      else cur = cur c
    } else if (c == "\"") inq = 1
    else if (c == ",") { arr[++n] = cur; cur = "" }
    else cur = cur c
  }
  arr[++n] = cur
  return n
}
function val(name,   v) {
  if (!(name in idx)) return ""
  v = csv_trim(f[idx[name]]); gsub(/;/, " ", v); return v
}
{
  line = $0
  if (NR == 1 && bom != "" && index(line, bom) == 1) line = substr(line, length(bom) + 1)
  if (substr(line, length(line), 1) == cr) line = substr(line, 1, length(line) - 1)
  nf = csv_split(line, f)
  if (NR == 1) { for (i = 1; i <= nf; i++) { h = toupper(csv_trim(f[i])); if (!(h in idx)) idx[h] = i }; next }
  if (csv_trim(line) == "") next
  emit()
}
'

# run_csv_awk file 'function emit() {...}' [extra awk args, e.g. -v x=y]
run_csv_awk() {
  _rca_FILE="$1"; _rca_PROG="$2"; shift 2
  awk -v bom="$(printf '\357\273\277')" -v cr="$(printf '\r')" "$@" "$CSV_AWK_LIB $_rca_PROG" "$_rca_FILE"
}

import_ap_csv() {
  run_csv_awk "$1" '
  function emit(   ap, mac) {
    ap = val("DEVICE NAME"); mac = tolower(val("MAC"))
    if (ap != "" && mac != "") print ap ";" mac ";" val("MODEL") ";" val("SITE") ";" val("GROUP") ";" val("FIRMWARE VERSION") ";" val("LLDP NEIGHBOR") ";" val("LLDP PORT") ";" val("IP ADDRESS") ";" val("SERIAL") ";" val("STATUS") ";" val("CLIENTS")
  }' >> "$AP_MAP"
}

import_radio_csv() {
  run_csv_awk "$1" '
  function emit(   ap, mac) {
    ap = val("ACCESS POINT"); mac = tolower(val("RADIO MAC ADDRESS"))
    if (ap != "" && mac != "" && mac != "-") print ap ";" mac ";" val("BAND") ";" val("BANDWIDTH") ";" val("CHANNEL") ";" val("UTILIZATION (%)") ";" val("POWER (DBM)") ";" val("NOISE FLOOR (DBM)") ";" val("STATUS") ";" val("CHANNEL CHANGES") ";" val("POWER CHANGES")
  }' >> "$RADIO_MAP"
}

# import_client_csv file own_mac: keeps only the row of the own client (data
# minimisation); other clients are never stored. No own MAC -> nothing kept.
import_client_csv() {
  _icc_COUNT="$BASE/.client_count"
  run_csv_awk "$1" '
  function emit(   cmac, bssid) {
    read++
    cmac = tolower(val("MAC ADDRESS")); bssid = tolower(val("BSSID"))
    if (own == "" || cmac != own) return
    if (cmac != "" || bssid != "") { kept++; print val("CLIENT NAME") ";" cmac ";" val("CLIENT TYPE") ";" val("CLIENT STATUS") ";" val("IP ADDRESS") ";" val("AP NAME") ";" tolower(val("AP MAC ADDRESS")) ";" val("SSID") ";" bssid ";" val("CHANNEL") ";" val("BAND") ";" val("MAX SPEED") ";" val("TX SPEED") ";" val("RX SPEED") ";" val("SNR") ";" val("CLIENT HEALTH") ";" val("AUTH STATE") ";" val("OS") ";" val("CONNECTED SINCE") ";" val("CAPABILITIES") }
  }
  END { print read + 0, kept + 0 > cnt }' -v own="$(lower_mac "$2")" -v cnt="$_icc_COUNT" >> "$CLIENT_MAP"
  _icc_READ=0; _icc_KEPT=0
  [ -f "$_icc_COUNT" ] && read -r _icc_READ _icc_KEPT < "$_icc_COUNT"
  rm -f "$_icc_COUNT"
  _icc_NOTE=""; [ -z "$2" ] && _icc_NOTE=" (eigene MAC unbekannt, nichts gespeichert)"
  echo "Clients $1: $_icc_READ Zeilen gelesen, $_icc_KEPT behalten (nur eigener Client)$_icc_NOTE" >> "$BASE/import.log"
}

import_central_exports() {
  _ice_DIR="$1"; _ice_IFACE="${2:-wlan0}"
  : > "$AP_MAP"; : > "$RADIO_MAP"; : > "$CLIENT_MAP"; : > "$BASE/import.log"

  if [ -z "$_ice_DIR" ] || [ ! -d "$_ice_DIR" ]; then
    echo "INFO: Kein Exportverzeichnis angegeben oder nicht vorhanden. Begehung laeuft nur mit Clientdaten." | tee -a "$BASE/import.log"
    return
  fi

  echo "Importiere Aruba Central Exporte aus: $_ice_DIR"
  _ice_OWN_MAC="$(get_own_wlan_mac "$_ice_IFACE")"
  _ice_FOUND=0
  for _ice_FILE in "$_ice_DIR"/*.csv "$_ice_DIR"/*.CSV; do
    [ -f "$_ice_FILE" ] || continue
    _ice_FOUND=1
    _ice_TYPE="$(detect_csv_type "$_ice_FILE")"
    echo "$(date) $_ice_TYPE $_ice_FILE" >> "$BASE/import.log"
    case "$_ice_TYPE" in
      ap) import_ap_csv "$_ice_FILE" ;;
      radio) import_radio_csv "$_ice_FILE" ;;
      client) import_client_csv "$_ice_FILE" "$_ice_OWN_MAC" ;;
      *) echo "unknown $_ice_FILE" >> "$BASE/import.log" ;;
    esac
  done

  [ "$_ice_FOUND" -eq 0 ] && echo "INFO: Keine CSV-Dateien gefunden. Begehung laeuft nur mit Clientdaten." >> "$BASE/import.log"

  sort -u -o "$AP_MAP" "$AP_MAP" 2>/dev/null
  sort -u -o "$RADIO_MAP" "$RADIO_MAP" 2>/dev/null
  sort -u -o "$CLIENT_MAP" "$CLIENT_MAP" 2>/dev/null

  echo "AP Inventory: $(wc -l < "$AP_MAP" 2>/dev/null) Eintraege"
  echo "Radio List:   $(wc -l < "$RADIO_MAP" 2>/dev/null) Eintraege"
  echo "Clients:      $(wc -l < "$CLIENT_MAP" 2>/dev/null) Eintraege"
}

lookup_radio_by_bssid() {
  _lrb_BSSID="$(lower_mac "$1")"
  [ -z "$_lrb_BSSID" ] && echo "UNKNOWN_AP;;;;;;;;;;" && return
  if [ -s "$RADIO_MAP" ]; then
    _lrb_HIT="$(awk -F';' -v b="$_lrb_BSSID" 'tolower($2)==b {print $0; exit}' "$RADIO_MAP")"
    [ -n "$_lrb_HIT" ] && echo "$_lrb_HIT" && return
    _lrb_PFX="$(mac_prefix5 "$_lrb_BSSID")"
    _lrb_HIT="$(awk -F';' -v p="$_lrb_PFX" 'index(tolower($2),p)==1 {print $0; exit}' "$RADIO_MAP")"
    [ -n "$_lrb_HIT" ] && echo "$_lrb_HIT" && return
  fi
  echo "UNKNOWN_AP;;;;;;;;;;"
}

lookup_ap_by_name() {
  _lab_AP="$1"
  [ -z "$_lab_AP" ] && echo ";;;;;;;;;;;" && return
  if [ -s "$AP_MAP" ]; then
    awk -F';' -v ap="$_lab_AP" '$1==ap {print $0; found=1; exit} END{if(!found) print ";;;;;;;;;;;"}' "$AP_MAP"
  else
    echo ";;;;;;;;;;;"
  fi
}

lookup_client_by_mac() {
  _lcm_CMAC="$(lower_mac "$1")"
  [ -z "$_lcm_CMAC" ] && echo ";;;;;;;;;;;;;;;;;;;" && return
  if [ -s "$CLIENT_MAP" ]; then
    awk -F';' -v m="$_lcm_CMAC" 'tolower($2)==m {print $0; found=1; exit} END{if(!found) print ";;;;;;;;;;;;;;;;;;;"}' "$CLIENT_MAP"
  else
    echo ";;;;;;;;;;;;;;;;;;;"
  fi
}

resolve_ap_fields_for_bssid() {
  _raf_RADIO_LINE="$(lookup_radio_by_bssid "$1")"
  _raf_AP_NAME="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $1}')"
  _raf_RADIO_BAND="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $3}')"
  _raf_RADIO_WIDTH="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $4}')"
  _raf_RADIO_CHANNEL="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $5}')"
  _raf_RADIO_UTIL="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $6}')"
  _raf_RADIO_POWER="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $7}')"
  _raf_RADIO_NOISE="$(echo "$_raf_RADIO_LINE" | awk -F';' '{print $8}')"

  _raf_AP_LINE="$(lookup_ap_by_name "$_raf_AP_NAME")"
  _raf_AP_MODEL="$(echo "$_raf_AP_LINE" | awk -F';' '{print $3}')"
  _raf_AP_SITE="$(echo "$_raf_AP_LINE" | awk -F';' '{print $4}')"
  _raf_AP_GROUP="$(echo "$_raf_AP_LINE" | awk -F';' '{print $5}')"
  _raf_AP_FW="$(echo "$_raf_AP_LINE" | awk -F';' '{print $6}')"
  _raf_AP_LLDP="$(echo "$_raf_AP_LINE" | awk -F';' '{print $7}')"
  _raf_AP_PORT="$(echo "$_raf_AP_LINE" | awk -F';' '{print $8}')"
  echo "$_raf_AP_NAME;$_raf_AP_MODEL;$_raf_AP_SITE;$_raf_AP_GROUP;$_raf_AP_FW;$_raf_AP_LLDP;$_raf_AP_PORT;$_raf_RADIO_BAND;$_raf_RADIO_CHANNEL;$_raf_RADIO_WIDTH;$_raf_RADIO_POWER;$_raf_RADIO_UTIL;$_raf_RADIO_NOISE"
}

score_health() {
  _sh_RSSI="$(echo "$1" | awk -F. '{print $1}')"; _sh_TXMBPS="$2"; _sh_RETRY_DELTA="$3"; _sh_UTIL="$4"; _sh_GOOD_APS="$5"; _sh_STATE="$6"
  _sh_SCORE=100
  [ "$_sh_STATE" != "CONNECTED" ] && _sh_SCORE=$((_sh_SCORE-60))
  if [ -n "$_sh_RSSI" ]; then
    if [ "$_sh_RSSI" -lt -75 ] 2>/dev/null; then _sh_SCORE=$((_sh_SCORE-35))
    elif [ "$_sh_RSSI" -lt -72 ] 2>/dev/null; then _sh_SCORE=$((_sh_SCORE-25))
    elif [ "$_sh_RSSI" -lt -67 ] 2>/dev/null; then _sh_SCORE=$((_sh_SCORE-12)); fi
  fi
  _sh_TXI="$(echo "$_sh_TXMBPS" | awk -F. '{print $1}')"
  if [ -n "$_sh_TXI" ]; then
    if [ "$_sh_TXI" -lt 100 ] 2>/dev/null; then _sh_SCORE=$((_sh_SCORE-25))
    elif [ "$_sh_TXI" -lt 300 ] 2>/dev/null; then _sh_SCORE=$((_sh_SCORE-15))
    elif [ "$_sh_TXI" -lt 600 ] 2>/dev/null; then _sh_SCORE=$((_sh_SCORE-8)); fi
  fi
  [ "$_sh_RETRY_DELTA" -gt 50 ] 2>/dev/null && _sh_SCORE=$((_sh_SCORE-20))
  [ "$_sh_RETRY_DELTA" -gt 15 ] 2>/dev/null && [ "$_sh_RETRY_DELTA" -le 50 ] 2>/dev/null && _sh_SCORE=$((_sh_SCORE-10))
  _sh_UI="$(echo "$_sh_UTIL" | awk -F. '{print $1}')"
  [ "$_sh_UI" -gt 80 ] 2>/dev/null && _sh_SCORE=$((_sh_SCORE-20))
  [ "$_sh_UI" -gt 60 ] 2>/dev/null && [ "$_sh_UI" -le 80 ] 2>/dev/null && _sh_SCORE=$((_sh_SCORE-10))
  [ "$_sh_GOOD_APS" -lt 1 ] 2>/dev/null && _sh_SCORE=$((_sh_SCORE-10))
  [ "$_sh_SCORE" -lt 0 ] && _sh_SCORE=0
  [ "$_sh_SCORE" -gt 100 ] && _sh_SCORE=100
  echo "$_sh_SCORE"
}

score_candidate() {
  _sc_RSSI="$(echo "$1" | awk -F. '{print $1}')"; _sc_UTIL="$2"; _sc_SCORE=100
  if [ -n "$_sc_RSSI" ]; then
    if [ "$_sc_RSSI" -lt -80 ] 2>/dev/null; then _sc_SCORE=$((_sc_SCORE-55))
    elif [ "$_sc_RSSI" -lt -75 ] 2>/dev/null; then _sc_SCORE=$((_sc_SCORE-40))
    elif [ "$_sc_RSSI" -lt -70 ] 2>/dev/null; then _sc_SCORE=$((_sc_SCORE-25))
    elif [ "$_sc_RSSI" -lt -67 ] 2>/dev/null; then _sc_SCORE=$((_sc_SCORE-12)); fi
  fi
  _sc_UI="$(echo "$_sc_UTIL" | awk -F. '{print $1}')"
  [ "$_sc_UI" -gt 80 ] 2>/dev/null && _sc_SCORE=$((_sc_SCORE-25))
  [ "$_sc_UI" -gt 60 ] 2>/dev/null && [ "$_sc_UI" -le 80 ] 2>/dev/null && _sc_SCORE=$((_sc_SCORE-15))
  [ "$_sc_UI" -gt 40 ] 2>/dev/null && [ "$_sc_UI" -le 60 ] 2>/dev/null && _sc_SCORE=$((_sc_SCORE-8))
  [ "$_sc_SCORE" -lt 0 ] && _sc_SCORE=0
  [ "$_sc_SCORE" -gt 100 ] && _sc_SCORE=100
  echo "$_sc_SCORE"
}

make_top_candidates_file() {
  _mtc_TMP_SCAN="$1"; _mtc_SSID="$2"; _mtc_CURRENT_BSSID="$3"; _mtc_OUT="$4"
  : > "$_mtc_OUT"
  awk -F';' -v ssid="$_mtc_SSID" '$2 == ssid {print $0}' "$_mtc_TMP_SCAN" | sort -t';' -k3,3nr | sed -n '1,5p' | while IFS=";" read _mtc_CBSSID _mtc_CSSID _mtc_CSIGNAL _mtc_CFREQ; do
    _mtc_CFIELDS="$(resolve_ap_fields_for_bssid "$_mtc_CBSSID")"
    _mtc_CAP="$(echo "$_mtc_CFIELDS" | awk -F';' '{print $1}')"; [ -z "$_mtc_CAP" ] && _mtc_CAP="UNKNOWN_AP"
    _mtc_CCHAN="$(echo "$_mtc_CFIELDS" | awk -F';' '{print $9}')"
    _mtc_CWIDTH="$(echo "$_mtc_CFIELDS" | awk -F';' '{print $10}')"
    _mtc_CUTIL="$(echo "$_mtc_CFIELDS" | awk -F';' '{print $12}')"
    [ -z "$_mtc_CCHAN" ] && _mtc_CCHAN="$(freq_to_channel "$_mtc_CFREQ")"
    _mtc_CSCORE="$(score_candidate "$_mtc_CSIGNAL" "$_mtc_CUTIL")"
    _mtc_MARK=" "; [ "$(lower_mac "$_mtc_CBSSID")" = "$(lower_mac "$_mtc_CURRENT_BSSID")" ] && _mtc_MARK="*"
    printf "%s;%s;%s;%s;%s;%s;%s;%s\n" "$_mtc_CSCORE" "$_mtc_MARK" "$_mtc_CAP" "$_mtc_CBSSID" "$_mtc_CSIGNAL" "$_mtc_CCHAN" "$_mtc_CWIDTH" "$_mtc_CUTIL" >> "$_mtc_OUT"
  done
  sort -t';' -k1,1nr -o "$_mtc_OUT" "$_mtc_OUT" 2>/dev/null
}

bar() {
  _bar_VAL="$1"; _bar_MAX="$2"; [ -z "$_bar_VAL" ] && _bar_VAL=0; [ -z "$_bar_MAX" ] && _bar_MAX=100
  _bar_N=$((_bar_VAL * 20 / _bar_MAX)); [ "$_bar_N" -lt 0 ] && _bar_N=0; [ "$_bar_N" -gt 20 ] && _bar_N=20
  _bar_i=0; while [ "$_bar_i" -lt "$_bar_N" ]; do printf "#"; _bar_i=$((_bar_i+1)); done
  while [ "$_bar_i" -lt 20 ]; do printf "."; _bar_i=$((_bar_i+1)); done
}

append_history() {
  _ah_TS="$1"; _ah_AP="$2"; _ah_RSSI="$3"; _ah_TX="$4"; _ah_RX="$5"; _ah_RET="$6"; _ah_HEALTH="$7"; _ah_WARN="$8"
  _ah_SHORTAP="$(echo "$_ah_AP" | sed 's/^AP//' | cut -c1-12)"
  echo "$_ah_TS;$_ah_SHORTAP;$_ah_RSSI;$_ah_TX;$_ah_RX;$_ah_RET;$_ah_HEALTH;$_ah_WARN" >> "$HISTORY_LOG"
  tail -12 "$HISTORY_LOG" > "$HISTORY_LOG.tmp" 2>/dev/null && mv "$HISTORY_LOG.tmp" "$HISTORY_LOG"
}

append_event_if_changed() {
  _ae_TS="$1"; _ae_NEW="$2"; _ae_FILE="$3"; _ae_TEXT="$4"
  _ae_OLD=""; [ -f "$_ae_FILE" ] && _ae_OLD="$(cat "$_ae_FILE" 2>/dev/null)"
  if [ "$_ae_OLD" != "$_ae_NEW" ]; then
    echo "$_ae_NEW" > "$_ae_FILE"
    echo "$_ae_TS  $_ae_TEXT" >> "$EVENT_LOG"
    echo "$_ae_TS;$(csv_escape "$_ae_TEXT")" >> "$ROAM_TIMELINE"
    tail -8 "$EVENT_LOG" > "$EVENT_LOG.tmp" 2>/dev/null && mv "$EVENT_LOG.tmp" "$EVENT_LOG"
  fi
}

write_headers() {
  echo "timestamp;location;from_ap;from_bssid;to_ap;to_bssid;rssi_before;rssi_after;tx_before;tx_after;rx_before;rx_after;retry_before;retry_after;health_before;health_after;rating" > "$ROAM_EVENTS"
  echo "timestamp;ap_name;bssid;band;channel;width;power_dbm;util_pct;noise_floor;rf_score;source" > "$RF_HEALTH"
  echo "timestamp;location;current_ap;current_bssid;neighbor_ap;neighbor_bssid;neighbor_rssi;neighbor_channel;neighbor_width;neighbor_util;neighbor_score" > "$AP_NEIGHBORS"
  echo "timestamp;location;state;ssid;bssid;ap_name;rssi;signal_avg;tx_mbps;rx_mbps;tx_phy;rx_phy;tx_mcs;rx_mcs;tx_nss;rx_nss;retry_delta;retries_per_sec;health;gw_ping;target_ping;warnings" > "$CLIENT_HISTORY"
  echo "timestamp;event" > "$ROAM_TIMELINE"
}

print_dashboard() {
  _pd_TS_NOW="$1"; _pd_LOCATION="$2"; _pd_HEALTH="$3"; _pd_STATE="$4"; _pd_SSID="$5"; _pd_OWN_MAC="$6"; _pd_AP_NAME="$7"; _pd_AP_MODEL="$8"; _pd_AP_SITE="$9"; _pd_AP_GROUP="${10}"; _pd_AP_LLDP="${11}"; _pd_AP_PORT="${12}"; _pd_BSSID="${13}"; _pd_RSSI="${14}"; _pd_SIGNAL_AVG="${15}"; _pd_C_SNR="${16}"; _pd_RADIO_NOISE="${17}"; _pd_TXMBPS="${18}"; _pd_RXMBPS="${19}"; _pd_TXPHY="${20}"; _pd_TXMCS="${21}"; _pd_TXNSS="${22}"; _pd_RADIO_CHANNEL="${23}"; _pd_RADIO_WIDTH="${24}"; _pd_RADIO_POWER="${25}"; _pd_RADIO_UTIL="${26}"; _pd_RETRY_DELTA="${27}"; _pd_RETRIES_PER_SEC="${28}"; _pd_VISIBLE_AP_COUNT="${29}"; _pd_VISIBLE_GOOD_AP_COUNT="${30}"; _pd_GW_PING="${31}"; _pd_TARGET_PING="${32}"; _pd_ROAM="${33}"; _pd_WARN="${34}"; _pd_CAND_FILE="${35}"; _pd_OUT="${36}"; _pd_EXPORT_STATE="${37}"
  clear 2>/dev/null
  echo "================================================================================"
  printf " IGEL WLAN FIELD ANALYZER v%-5s                         %s\n" "$VERSION" "$_pd_TS_NOW"
  echo "================================================================================"
  printf " Status      %-12s     WLAN Health %3s%%  " "$_pd_STATE" "$_pd_HEALTH"; bar "$_pd_HEALTH" 100; echo
  printf " SSID        %-18s Standort     %s\n" "$_pd_SSID" "$_pd_LOCATION"
  printf " Client MAC  %-18s Exportdaten  %s\n" "$_pd_OWN_MAC" "$_pd_EXPORT_STATE"
  echo "================================================================================"
  echo " Aktuelle Verbindung"
  echo "================================================================================"
  printf " AP          %-18s Modell       %s\n" "${_pd_AP_NAME:-UNKNOWN_AP}" "$_pd_AP_MODEL"
  printf " BSSID       %-18s Site/Gruppe  %s / %s\n" "$_pd_BSSID" "$_pd_AP_SITE" "$_pd_AP_GROUP"
  printf " Switch      %-18s Port         %s\n" "$_pd_AP_LLDP" "$_pd_AP_PORT"
  echo
  printf " RSSI        %-7s dBm       Signal Avg   %s dBm\n" "$_pd_RSSI" "$_pd_SIGNAL_AVG"
  printf " SNR         %-7s           Noise Floor  %s dBm\n" "${_pd_C_SNR:-n/a}" "${_pd_RADIO_NOISE:-n/a}"
  echo
  printf " TX          %-7s MBit/s    RX           %s MBit/s\n" "${_pd_TXMBPS:-n/a}" "${_pd_RXMBPS:-n/a}"
  printf " PHY         %-12s      MCS/NSS      %s / %s\n" "$_pd_TXPHY" "$_pd_TXMCS" "$_pd_TXNSS"
  echo
  printf " Kanal       %-7s          Breite       %s\n" "$_pd_RADIO_CHANNEL" "$_pd_RADIO_WIDTH"
  printf " AP Power    %-7s dBm      Utilization  %s %%\n" "${_pd_RADIO_POWER:-n/a}" "${_pd_RADIO_UTIL:-n/a}"
  printf " Retry       %-7s          Retry/s      %s\n" "$_pd_RETRY_DELTA" "$_pd_RETRIES_PER_SEC"
  printf " GW RTT      %-7s ms       Target RTT   %s ms\n" "${_pd_GW_PING:-n/a}" "${_pd_TARGET_PING:-n/a}"
  printf " Sichtbar    %-7s          Roam-Kand.   %s\n" "$_pd_VISIBLE_AP_COUNT" "$_pd_VISIBLE_GOOD_AP_COUNT"
  echo "================================================================================"
  echo " Top 5 Kandidaten, * = aktuell verbunden"
  echo "================================================================================"
  if [ -f "$_pd_CAND_FILE" ]; then
    while IFS=";" read _pd_CSCORE _pd_MARK _pd_CAP _pd_CBSSID _pd_CSIGNAL _pd_CCHAN _pd_CWIDTH _pd_CUTIL; do
      printf " %s %-13s RSSI=%4s  Ch=%-4s Width=%-7s Util=%-4s Score=%3s\n" "$_pd_MARK" "$_pd_CAP" "$_pd_CSIGNAL" "$_pd_CCHAN" "$_pd_CWIDTH" "$_pd_CUTIL" "$_pd_CSCORE"
    done < "$_pd_CAND_FILE"
  fi
  echo "================================================================================"
  echo " Verlauf, letzte 12 Messungen"
  echo "================================================================================"
  printf " Zeit      AP            RSSI    TX      RX      Ret/s   H%%   Warnung\n"
  [ -f "$HISTORY_LOG" ] && while IFS=";" read _pd_HTS _pd_HAP _pd_HRSSI _pd_HTX _pd_HRX _pd_HRET _pd_HHEALTH _pd_HWARN; do
    printf " %-8s %-12s %-7s %-7s %-7s %-7s %-4s %s\n" "$(echo "$_pd_HTS" | awk '{print $2}')" "$_pd_HAP" "$_pd_HRSSI" "$_pd_HTX" "$_pd_HRX" "$_pd_HRET" "$_pd_HHEALTH" "$_pd_HWARN"
  done < "$HISTORY_LOG"
  echo "================================================================================"
  echo " Ereignisse"
  echo "================================================================================"
  [ -f "$EVENT_LOG" ] && cat "$EVENT_LOG"
  echo "================================================================================"
  echo " Warnungen: ${_pd_WARN:-keine}"
  [ "$_pd_ROAM" = "YES" ] && echo " ROAMING erkannt"
  echo " CSV: $_pd_OUT"
  echo " Beenden mit Ctrl+C"
  echo "================================================================================"
}

survey_header() {
  _shdr_OUT="$1"
  echo "timestamp;location;type;health_score;state;ssid;bssid;ap_name;ap_model;ap_site;ap_group;ap_fw;ap_lldp_neighbor;ap_lldp_port;radio_band;radio_channel;radio_width;radio_power_dbm;radio_util_pct;radio_noise_floor;freq_mhz;channel;width;rssi_dbm;signal_avg_dbm;beacon_signal_avg_dbm;tx_mbps;rx_mbps;tx_phy;rx_phy;tx_mcs;rx_mcs;tx_nss;rx_nss;tx_bitrate_live;rx_bitrate_live;tx_retries_delta;retries_per_sec;tx_failed;visible_ap_count;visible_good_ap_count;best_visible_bssid;best_visible_ap;best_visible_rssi;second_visible_bssid;second_visible_ap;second_visible_rssi;roam_event;gateway_ping_ms;target_ping_ms;central_client_tx;central_client_rx;central_client_snr;central_client_health;central_client_auth;warnings" > "$_shdr_OUT"
}

single_measurement() {
  IFACE="$1"; LOCATION="$2"; TARGET="$3"; OUT="$4"; LOG="$5"; LAST_BSSID_FILE="$6"; LAST_RETRIES_FILE="$7"; INTERVAL="$8"; EXPORT_STATE="$9"
  TS_NOW="$(date '+%Y-%m-%d %H:%M:%S')"
  TMP_LINK="$BASE/tmp_link_$$.txt"; TMP_STATION="$BASE/tmp_station_$$.txt"; TMP_SCAN="$BASE/tmp_scan_$$.txt"; TMP_CAND="$BASE/tmp_candidates_$$.txt"

  iw dev "$IFACE" link 2>/dev/null > "$TMP_LINK"
  iw dev "$IFACE" station dump 2>/dev/null > "$TMP_STATION"
  WIDTH="$(get_width "$IFACE")"; CUR_CHANNEL="$(get_channel "$IFACE")"; GW="$(get_gateway)"; OWN_MAC="$(get_own_wlan_mac "$IFACE")"

  if grep -q "Connected to" "$TMP_LINK"; then
    STATE="CONNECTED"; BSSID="$(get_link_field bssid "$TMP_LINK")"; SSID="$(get_link_field ssid "$TMP_LINK")"; FREQ="$(get_link_field freq "$TMP_LINK")"; RSSI="$(get_link_field rssi "$TMP_LINK")"; RXRATE="$(get_link_field rxrate "$TMP_LINK")"; TXRATE="$(get_link_field txrate "$TMP_LINK")"
  else
    STATE="DISCONNECTED"; BSSID=""; SSID=""; FREQ=""; RSSI=""; RXRATE=""; TXRATE=""
  fi

  TXMBPS="$(extract_rate_mbps "$TXRATE")"; RXMBPS="$(extract_rate_mbps "$RXRATE")"; TXPHY="$(extract_phy "$TXRATE")"; RXPHY="$(extract_phy "$RXRATE")"; TXMCS="$(extract_mcs "$TXRATE")"; RXMCS="$(extract_mcs "$RXRATE")"; TXNSS="$(extract_nss "$TXRATE")"; RXNSS="$(extract_nss "$RXRATE")"
  SIGNAL_AVG="$(awk '/signal avg:/ {print $3; exit}' "$TMP_STATION")"; BEACON_AVG="$(awk '/beacon signal avg:/ {print $4; exit}' "$TMP_STATION")"
  TX_RETRIES="$(awk '/tx retries:/ {print $3; exit}' "$TMP_STATION")"; TX_FAILED="$(awk '/tx failed:/ {print $3; exit}' "$TMP_STATION")"; [ -z "$TX_RETRIES" ] && TX_RETRIES=0

  LAST_TX_RETRIES=""; [ -f "$LAST_RETRIES_FILE" ] && LAST_TX_RETRIES="$(cat "$LAST_RETRIES_FILE" 2>/dev/null)"
  if [ -z "$LAST_TX_RETRIES" ]; then RETRY_DELTA=0; else RETRY_DELTA=$((TX_RETRIES - LAST_TX_RETRIES)); [ "$RETRY_DELTA" -lt 0 ] && RETRY_DELTA=0; fi
  echo "$TX_RETRIES" > "$LAST_RETRIES_FILE"
  [ -z "$INTERVAL" ] && INTERVAL=1
  RETRIES_PER_SEC=$((RETRY_DELTA / INTERVAL))

  LAST_BSSID=""; [ -f "$LAST_BSSID_FILE" ] && LAST_BSSID="$(cat "$LAST_BSSID_FILE" 2>/dev/null)"
  ROAM="NO"

  AP_FIELDS="$(resolve_ap_fields_for_bssid "$BSSID")"
  AP_NAME="$(echo "$AP_FIELDS" | awk -F';' '{print $1}')"; AP_MODEL="$(echo "$AP_FIELDS" | awk -F';' '{print $2}')"; AP_SITE="$(echo "$AP_FIELDS" | awk -F';' '{print $3}')"; AP_GROUP="$(echo "$AP_FIELDS" | awk -F';' '{print $4}')"; AP_FW="$(echo "$AP_FIELDS" | awk -F';' '{print $5}')"; AP_LLDP="$(echo "$AP_FIELDS" | awk -F';' '{print $6}')"; AP_PORT="$(echo "$AP_FIELDS" | awk -F';' '{print $7}')"; RADIO_BAND="$(echo "$AP_FIELDS" | awk -F';' '{print $8}')"; RADIO_CHANNEL="$(echo "$AP_FIELDS" | awk -F';' '{print $9}')"; RADIO_WIDTH="$(echo "$AP_FIELDS" | awk -F';' '{print $10}')"; RADIO_POWER="$(echo "$AP_FIELDS" | awk -F';' '{print $11}')"; RADIO_UTIL="$(echo "$AP_FIELDS" | awk -F';' '{print $12}')"; RADIO_NOISE="$(echo "$AP_FIELDS" | awk -F';' '{print $13}')"

  CLIENT_LINE="$(lookup_client_by_mac "$OWN_MAC")"
  C_TX="$(echo "$CLIENT_LINE" | awk -F';' '{print $13}')"; C_RX="$(echo "$CLIENT_LINE" | awk -F';' '{print $14}')"; C_SNR="$(echo "$CLIENT_LINE" | awk -F';' '{print $15}')"; C_HEALTH="$(echo "$CLIENT_LINE" | awk -F';' '{print $16}')"; C_AUTH="$(echo "$CLIENT_LINE" | awk -F';' '{print $17}')"

  parse_scan_to_file "$IFACE" "$TMP_SCAN"
  VISIBLE_AP_COUNT="$(awk -F';' -v ssid="$SSID" '$2 == ssid {c++} END {print c+0}' "$TMP_SCAN")"
  VISIBLE_GOOD_AP_COUNT="$(awk -F';' -v ssid="$SSID" '$2 == ssid && $3 >= -70 {c++} END {print c+0}' "$TMP_SCAN")"
  BEST_LINE="$(awk -F';' -v ssid="$SSID" '$2 == ssid {print $0}' "$TMP_SCAN" | sort -t';' -k3,3nr | sed -n '1p')"
  SECOND_LINE="$(awk -F';' -v ssid="$SSID" '$2 == ssid {print $0}' "$TMP_SCAN" | sort -t';' -k3,3nr | sed -n '2p')"
  BEST_BSSID="$(echo "$BEST_LINE" | awk -F';' '{print $1}')"; BEST_RSSI="$(echo "$BEST_LINE" | awk -F';' '{print $3}')"; SECOND_BSSID="$(echo "$SECOND_LINE" | awk -F';' '{print $1}')"; SECOND_RSSI="$(echo "$SECOND_LINE" | awk -F';' '{print $3}')"; BEST_AP="$(resolve_ap_fields_for_bssid "$BEST_BSSID" | awk -F';' '{print $1}')"; SECOND_AP="$(resolve_ap_fields_for_bssid "$SECOND_BSSID" | awk -F';' '{print $1}')"

  GW_PING=""; [ -n "$GW" ] && GW_PING="$(ping_once_ms "$GW")"
  TARGET_PING=""; [ -n "$TARGET" ] && TARGET_PING="$(ping_once_ms "$TARGET")"

  WARN=""
  [ "$STATE" != "CONNECTED" ] && WARN="${WARN}DISCONNECTED,"
  if [ -n "$RSSI" ]; then
    if [ "$RSSI" -lt -72 ] 2>/dev/null; then WARN="${WARN}RSSI_CRITICAL,"
    elif [ "$RSSI" -lt -67 ] 2>/dev/null; then WARN="${WARN}RSSI_WEAK,"; fi
  fi
  UI="$(echo "$RADIO_UTIL" | awk -F. '{print $1}')"
  if echo "$RADIO_WIDTH$WIDTH" | grep -q "80"; then
    if [ -n "$UI" ] && [ "$UI" -gt 50 ] 2>/dev/null; then WARN="${WARN}WIDTH_80MHZ_HIGH_UTIL,"; fi
  fi
  [ "$VISIBLE_GOOD_AP_COUNT" -lt 1 ] 2>/dev/null && WARN="${WARN}NO_ROAM_CANDIDATE,"
  [ "$RETRY_DELTA" -gt 50 ] 2>/dev/null && WARN="${WARN}HIGH_RETRIES,"
  [ "$AP_NAME" = "UNKNOWN_AP" ] && [ "$EXPORT_STATE" != "none" ] && WARN="${WARN}UNKNOWN_AP,"
  WARN="$(echo "$WARN" | sed 's/,$//')"

  HEALTH="$(score_health "$RSSI" "$TXMBPS" "$RETRY_DELTA" "$RADIO_UTIL" "$VISIBLE_GOOD_AP_COUNT" "$STATE")"
  make_top_candidates_file "$TMP_SCAN" "$SSID" "$BSSID" "$TMP_CAND"

  if [ -n "$LAST_BSSID" ] && [ -n "$BSSID" ] && [ "$LAST_BSSID" != "$BSSID" ]; then
    ROAM="YES"
    PREV_LINE=""; [ -f "$BASE/.last_summary" ] && PREV_LINE="$(cat "$BASE/.last_summary")"
    PREV_AP="$(echo "$PREV_LINE" | awk -F';' '{print $1}')"; PREV_RSSI="$(echo "$PREV_LINE" | awk -F';' '{print $2}')"; PREV_TX="$(echo "$PREV_LINE" | awk -F';' '{print $3}')"; PREV_RX="$(echo "$PREV_LINE" | awk -F';' '{print $4}')"; PREV_RET="$(echo "$PREV_LINE" | awk -F';' '{print $5}')"; PREV_HEALTH="$(echo "$PREV_LINE" | awk -F';' '{print $6}')"
    RATING="OK"
    [ "$RSSI" -lt -72 ] 2>/dev/null && RATING="LATE_OR_WEAK"
    echo "$TS_NOW;$(csv_escape "$LOCATION");$(csv_escape "$PREV_AP");$LAST_BSSID;$(csv_escape "$AP_NAME");$BSSID;$PREV_RSSI;$RSSI;$PREV_TX;$TXMBPS;$PREV_RX;$RXMBPS;$PREV_RET;$RETRIES_PER_SEC;$PREV_HEALTH;$HEALTH;$RATING" >> "$ROAM_EVENTS"
    echo "$TS_NOW ROAM $LAST_BSSID -> $BSSID at $LOCATION RSSI=$RSSI TX=$TXMBPS RX=$RXMBPS rating=$RATING" >> "$LOG"
    echo "$TS_NOW  ROAM $PREV_AP -> $AP_NAME  RSSI $PREV_RSSI -> $RSSI  TX $PREV_TX -> $TXMBPS  H $PREV_HEALTH -> $HEALTH" >> "$EVENT_LOG"
    echo "$TS_NOW;ROAM $(csv_escape "$PREV_AP") -> $(csv_escape "$AP_NAME") RSSI $PREV_RSSI -> $RSSI TX $PREV_TX -> $TXMBPS HEALTH $PREV_HEALTH -> $HEALTH" >> "$ROAM_TIMELINE"
  fi
  [ -n "$BSSID" ] && echo "$BSSID" > "$LAST_BSSID_FILE"

  echo "$AP_NAME;$RSSI;$TXMBPS;$RXMBPS;$RETRIES_PER_SEC;$HEALTH" > "$BASE/.last_summary"

  echo "$TS_NOW;$(csv_escape "$LOCATION");SUMMARY;$HEALTH;$STATE;$(csv_escape "$SSID");$BSSID;$(csv_escape "$AP_NAME");$(csv_escape "$AP_MODEL");$(csv_escape "$AP_SITE");$(csv_escape "$AP_GROUP");$(csv_escape "$AP_FW");$(csv_escape "$AP_LLDP");$(csv_escape "$AP_PORT");$(csv_escape "$RADIO_BAND");$(csv_escape "$RADIO_CHANNEL");$(csv_escape "$RADIO_WIDTH");$(csv_escape "$RADIO_POWER");$(csv_escape "$RADIO_UTIL");$(csv_escape "$RADIO_NOISE");$FREQ;$CUR_CHANNEL;$WIDTH;$RSSI;$SIGNAL_AVG;$BEACON_AVG;$TXMBPS;$RXMBPS;$(csv_escape "$TXPHY");$(csv_escape "$RXPHY");$TXMCS;$RXMCS;$TXNSS;$RXNSS;$(csv_escape "$TXRATE");$(csv_escape "$RXRATE");$RETRY_DELTA;$RETRIES_PER_SEC;$TX_FAILED;$VISIBLE_AP_COUNT;$VISIBLE_GOOD_AP_COUNT;$BEST_BSSID;$(csv_escape "$BEST_AP");$BEST_RSSI;$SECOND_BSSID;$(csv_escape "$SECOND_AP");$SECOND_RSSI;$ROAM;$GW_PING;$TARGET_PING;$(csv_escape "$C_TX");$(csv_escape "$C_RX");$(csv_escape "$C_SNR");$(csv_escape "$C_HEALTH");$(csv_escape "$C_AUTH");$WARN" >> "$OUT"

  echo "$TS_NOW;$(csv_escape "$LOCATION");$STATE;$(csv_escape "$SSID");$BSSID;$(csv_escape "$AP_NAME");$RSSI;$SIGNAL_AVG;$TXMBPS;$RXMBPS;$(csv_escape "$TXPHY");$(csv_escape "$RXPHY");$TXMCS;$RXMCS;$TXNSS;$RXNSS;$RETRY_DELTA;$RETRIES_PER_SEC;$HEALTH;$GW_PING;$TARGET_PING;$(csv_escape "$WARN")" >> "$CLIENT_HISTORY"
  echo "$TS_NOW;$(csv_escape "$AP_NAME");$BSSID;$(csv_escape "$RADIO_BAND");$(csv_escape "$RADIO_CHANNEL");$(csv_escape "$RADIO_WIDTH");$(csv_escape "$RADIO_POWER");$(csv_escape "$RADIO_UTIL");$(csv_escape "$RADIO_NOISE");$HEALTH;$EXPORT_STATE" >> "$RF_HEALTH"

  while IFS=";" read CSCORE MARK CAP CBSSID CSIGNAL CCHAN CWIDTH CUTIL; do
    echo "$TS_NOW;$(csv_escape "$LOCATION");$(csv_escape "$AP_NAME");$BSSID;$(csv_escape "$CAP");$CBSSID;$CSIGNAL;$CCHAN;$CWIDTH;$CUTIL;$CSCORE" >> "$AP_NEIGHBORS"
  done < "$TMP_CAND"

  append_history "$TS_NOW" "$AP_NAME" "$RSSI" "$TXMBPS" "$RXMBPS" "$RETRIES_PER_SEC" "$HEALTH" "$WARN"
  append_event_if_changed "$TS_NOW" "$AP_NAME" "$BASE/.last_event_ap" "AP-Status: $AP_NAME BSSID=$BSSID RSSI=$RSSI"
  append_event_if_changed "$TS_NOW" "$WARN" "$BASE/.last_event_warn" "Warnstatus: ${WARN:-keine}"

  print_dashboard "$TS_NOW" "$LOCATION" "$HEALTH" "$STATE" "$SSID" "$OWN_MAC" "$AP_NAME" "$AP_MODEL" "$AP_SITE" "$AP_GROUP" "$AP_LLDP" "$AP_PORT" "$BSSID" "$RSSI" "$SIGNAL_AVG" "$C_SNR" "$RADIO_NOISE" "$TXMBPS" "$RXMBPS" "$TXPHY" "$TXMCS" "$TXNSS" "$RADIO_CHANNEL" "$RADIO_WIDTH" "$RADIO_POWER" "$RADIO_UTIL" "$RETRY_DELTA" "$RETRIES_PER_SEC" "$VISIBLE_AP_COUNT" "$VISIBLE_GOOD_AP_COUNT" "$GW_PING" "$TARGET_PING" "$ROAM" "$WARN" "$TMP_CAND" "$OUT" "$EXPORT_STATE"

  rm -f "$TMP_LINK" "$TMP_STATION" "$TMP_SCAN" "$TMP_CAND" 2>/dev/null
}

assess() {
  IFACE="${1:-wlan0}"; EXPORT_DIR="$2"; import_central_exports "$EXPORT_DIR" "$IFACE"
  echo "Starte Geraeteanalyse fuer Interface $IFACE ..."
  ACTIVE_CONN="$(get_active_conn "$IFACE")"
  cmd_exists date && run_cmd "date" date
  cmd_exists hostname && run_cmd "hostname" hostname
  [ -f /etc/os-release ] && run_cmd "os-release" cat /etc/os-release
  cmd_exists uname && run_cmd "kernel" uname -a
  cmd_exists ip && run_cmd "ip-addr" ip addr
  cmd_exists ip && run_cmd "ip-route" ip route
  if cmd_exists iw; then run_cmd "iw-dev" iw dev; run_cmd "iw-link" iw dev "$IFACE" link; run_cmd "iw-info" iw dev "$IFACE" info; run_cmd "iw-station-dump" iw dev "$IFACE" station dump; run_cmd "iw-phy" iw phy; fi
  if cmd_exists lspci; then run_cmd "lspci-nn" lspci -nn; run_cmd "lspci-k" lspci -k; run_shell "wifi-driver" "lspci -k | grep -A8 -i 'network controller'"; fi
  if cmd_exists nmcli; then run_cmd "nmcli-general" nmcli general; run_cmd "nmcli-device" nmcli device; run_cmd "nmcli-device-show" nmcli device show "$IFACE"; run_cmd "nmcli-connection-show" nmcli connection show; [ -n "$ACTIVE_CONN" ] && run_cmd "nmcli-active-wlan-connection" nmcli connection show "$ACTIVE_CONN"; fi
  run_shell "grep-bgscan" "grep -R bgscan /etc /config 2>/dev/null"
  if cmd_exists journalctl; then run_shell "journal-wlan-last2h" "journalctl --since '2 hours ago' 2>/dev/null | grep -Ei 'wlan|wifi|NetworkManager|wpa|iwlwifi|beacon|disconnect|deauth|authenticat|associat|roam|PMKSA|bgscan|FT:'"; fi
  run_shell "iwlwifi-parameters" 'for f in /sys/module/iwlwifi/parameters/*; do [ -e "$f" ] && echo "$(basename "$f")=$(cat "$f" 2>/dev/null)"; done'
  cat > "$BASE/assessment-summary.txt" <<EOF
IGEL Aruba WLAN Assessment Summary
Timestamp: $RUN_TS
Interface: $IFACE
Active NetworkManager connection: ${ACTIVE_CONN:-none}
Export dir: ${EXPORT_DIR:-none}
AP Inventory entries: $(wc -l < "$AP_MAP" 2>/dev/null)
Radio entries: $(wc -l < "$RADIO_MAP" 2>/dev/null)
Client entries: $(wc -l < "$CLIENT_MAP" 2>/dev/null)
EOF
  echo "Geraeteanalyse abgeschlossen: $BASE"
}

survey() {
  IFACE="${1:-wlan0}"; INTERVAL="${2:-2}"; DURATION="${3:-0}"; TARGET="${4:-}"; LOCATION="${5:-walk}"; EXPORT_DIR="$6"
  import_central_exports "$EXPORT_DIR" "$IFACE"
  EXPORT_STATE="none"
  [ -s "$AP_MAP" ] || [ -s "$RADIO_MAP" ] || [ -s "$CLIENT_MAP" ] && EXPORT_STATE="partial"
  [ -s "$AP_MAP" ] && [ -s "$RADIO_MAP" ] && EXPORT_STATE="ap+radio"
  [ -s "$AP_MAP" ] && [ -s "$RADIO_MAP" ] && [ -s "$CLIENT_MAP" ] && EXPORT_STATE="full"

  OUT="$BASE/roaming_survey.csv"; LOG="$BASE/roaming_events.log"; LAST_BSSID_FILE="$BASE/.last_bssid"; LAST_RETRIES_FILE="$BASE/.last_retries"
  : > "$EVENT_LOG"; : > "$HISTORY_LOG"
  survey_header "$OUT"; write_headers
  echo "Starte Survey, Ausgabe: $OUT"; sleep 1
  START_EPOCH="$(date +%s)"
  SURVEY_SIG=""
  trap 'SURVEY_SIG=INT' INT
  trap 'SURVEY_SIG=TERM' TERM
  while [ -z "$SURVEY_SIG" ]; do
    single_measurement "$IFACE" "$LOCATION" "$TARGET" "$OUT" "$LOG" "$LAST_BSSID_FILE" "$LAST_RETRIES_FILE" "$INTERVAL" "$EXPORT_STATE"
    [ -n "$SURVEY_SIG" ] && break
    if [ "$DURATION" -gt 0 ] 2>/dev/null; then NOW_EPOCH="$(date +%s)"; ELAPSED=$((NOW_EPOCH - START_EPOCH)); [ "$ELAPSED" -ge "$DURATION" ] && break; fi
    # sleep in the background so a signal interrupts the wait immediately
    sleep "$INTERVAL" &
    _sv_sleep_pid=$!
    wait "$_sv_sleep_pid" 2>/dev/null
    [ -n "$SURVEY_SIG" ] && kill "$_sv_sleep_pid" 2>/dev/null
  done
  trap - INT TERM
  rm -f "$BASE"/tmp_* 2>/dev/null
  echo "Survey beendet: $OUT"
  if [ -n "$SURVEY_SIG" ]; then
    echo "Signal $SURVEY_SIG empfangen, Survey wird abgeschlossen."
    package_results || exit 1
    [ "$SURVEY_SIG" = "INT" ] && exit 130
    exit 143
  fi
}

point() {
  IFACE="${1:-wlan0}"; LOCATION="${2:-point}"; TARGET="${3:-}"; EXPORT_DIR="$4"
  import_central_exports "$EXPORT_DIR" "$IFACE"
  EXPORT_STATE="none"; [ -s "$AP_MAP" ] || [ -s "$RADIO_MAP" ] || [ -s "$CLIENT_MAP" ] && EXPORT_STATE="partial"
  OUT="$BASE/point_$(safe_name "$LOCATION").csv"; LOG="$BASE/point_$(safe_name "$LOCATION").log"; LAST_BSSID_FILE="$BASE/.point_last_bssid"; LAST_RETRIES_FILE="$BASE/.point_last_retries"
  : > "$EVENT_LOG"; : > "$HISTORY_LOG"; survey_header "$OUT"; write_headers
  single_measurement "$IFACE" "$LOCATION" "$TARGET" "$OUT" "$LOG" "$LAST_BSSID_FILE" "$LAST_RETRIES_FILE" "1" "$EXPORT_STATE"
  echo "Point-Messung gespeichert: $OUT"
}

package_results() {
  umask 077
  cat > "$BASE/README.txt" <<EOF
IGEL Aruba WLAN Field Analyzer v$VERSION
Zeitpunkt: $RUN_TS

Dieses Toolkit funktioniert auch ohne Aruba Central Exporte.
Exportstatus wird im Live-Dashboard angezeigt:
- none: keine Exporte
- partial: mindestens ein Export
- ap+radio: AP- und Radio-Export vorhanden
- full: AP-, Radio- und Client-Export vorhanden, und der eigene Client
  kommt im Client-Export vor (sonst bleibt der Status ap+radio)

Wichtige Dateien:
- roaming_survey.csv
- roaming_events.csv
- rf_health.csv
- ap_neighbors.csv
- client_history.csv
- roaming_timeline.csv
- live_events.log
- live_history.log
- roaming_events.log
- import.log
- aruba_ap_inventory.map
- aruba_radio.map
- aruba_clients.map
- assessment-summary.txt
EOF
  archive_run_dir
}

# archive_run_dir: archives $BASE from its parent directory (relative paths),
# verifies the archive and prints its path as the last stdout line.
# The archive is built under a temporary name and only moved over the final
# name after verification, so a pre-existing archive is replaced atomically
# and survives a failed run. Returns 1 with "FEHLER: Archiv ..." on stderr
# if no valid archive was made.
archive_run_dir() {
  umask 077
  _ar_parent="$(dirname "$BASE")"; _ar_name="$(basename "$BASE")"
  _ar_file=""; _ar_tmp=""; _ar_list="${BASE}.list.tmp$$"
  if cmd_exists zip && cmd_exists unzip; then
    _ar_tmp="${BASE}.tmp$$.zip"
    if (cd "$_ar_parent" && zip -r "${_ar_name}.tmp$$.zip" "$_ar_name") >/dev/null 2>&1 \
       && unzip -l "$_ar_tmp" > "$_ar_list" 2>/dev/null \
       && _ar_archive_ok; then
      _ar_file="${BASE}.zip"
    else
      rm -f "$_ar_tmp" 2>/dev/null
    fi
  fi
  if [ -z "$_ar_file" ] && cmd_exists tar; then
    _ar_tmp="${BASE}.tmp$$.tar.gz"
    if (cd "$_ar_parent" && tar -czf "${_ar_name}.tmp$$.tar.gz" "$_ar_name") >/dev/null 2>&1 \
       && tar -tzf "$_ar_tmp" > "$_ar_list" 2>/dev/null \
       && _ar_archive_ok; then
      _ar_file="${BASE}.tar.gz"
    else
      rm -f "$_ar_tmp" 2>/dev/null
    fi
  fi
  rm -f "$_ar_list" 2>/dev/null
  if [ -n "$_ar_file" ] && mv -f "$_ar_tmp" "$_ar_file" 2>/dev/null; then
    echo "$_ar_file"
    return 0
  fi
  rm -f "$_ar_tmp" 2>/dev/null
  echo "FEHLER: Archiv fuer $BASE konnte nicht erstellt oder nicht verifiziert werden." >&2
  return 1
}

# _ar_archive_ok: the verify listing must name <run>/roaming_survey.csv when
# the run directory has one (uses _ar_name/_ar_list of archive_run_dir).
_ar_archive_ok() {
  [ -f "$BASE/roaming_survey.csv" ] || return 0
  grep -q "${_ar_name}/roaming_survey.csv" "$_ar_list"
}

# validate_survey_args interval duration
# Normalises both values to plain decimal (leading zeros stripped, at most 9
# digits) and returns them in SURVEY_INTERVAL / SURVEY_DURATION.
validate_survey_args() {
  _vs_i="$1"; _vs_d="$2"
  case "$_vs_i" in ''|*[!0-9]*) echo "FEHLER: interval muss eine ganze Zahl >= 1 sein (erhalten: '$1')." >&2; return 1 ;; esac
  case "$_vs_d" in ''|*[!0-9]*) echo "FEHLER: duration_seconds muss eine ganze Zahl >= 0 sein (erhalten: '$2')." >&2; return 1 ;; esac
  while :; do case "$_vs_i" in 0?*) _vs_i="${_vs_i#0}" ;; *) break ;; esac; done
  while :; do case "$_vs_d" in 0?*) _vs_d="${_vs_d#0}" ;; *) break ;; esac; done
  [ "${#_vs_i}" -le 9 ] || { echo "FEHLER: interval ist zu gross (maximal 9 Stellen, erhalten: '$1')." >&2; return 1; }
  [ "${#_vs_d}" -le 9 ] || { echo "FEHLER: duration_seconds ist zu gross (maximal 9 Stellen, erhalten: '$2')." >&2; return 1; }
  [ "$_vs_i" -ge 1 ] 2>/dev/null || { echo "FEHLER: interval muss eine ganze Zahl >= 1 sein (erhalten: '$1')." >&2; return 1; }
  SURVEY_INTERVAL="$_vs_i"; SURVEY_DURATION="$_vs_d"
  return 0
}

# package_existing dir: validates an existing run directory and archives it.
package_existing() {
  [ -n "$1" ] || { echo "FEHLER: package benoetigt ein Ausgabeverzeichnis (package <run_dir>)." >&2; return 2; }
  [ -d "$1" ] || { echo "FEHLER: Verzeichnis nicht gefunden: $1" >&2; return 2; }
  case "$(basename "$1")" in igel_aruba_toolkit_*) ;; *) echo "FEHLER: package akzeptiert nur Laufverzeichnisse mit dem Namen igel_aruba_toolkit_* (erhalten: $1)." >&2; return 2 ;; esac
  [ -n "$(find "$1" -type f 2>/dev/null | head -n 1)" ] || { echo "FEHLER: Verzeichnis enthaelt keine Dateien: $1" >&2; return 2; }
  BASE="$(cd "$1" && pwd)" || return 2
  RUN_TS="$(basename "$BASE" | sed 's/^igel_aruba_toolkit_//')"
  package_results
}

CMD="${1:-}"; [ $# -gt 0 ] && shift
case "$CMD" in
  import) init_run_dir; import_central_exports "${1:-}" "${2:-wlan0}"; package_results || exit 1 ;;
  assess) init_run_dir; assess "${1:-wlan0}" "$2"; package_results || exit 1 ;;
  survey) validate_survey_args "${2:-2}" "${3:-0}" || exit 2
          init_run_dir; survey "${1:-wlan0}" "$SURVEY_INTERVAL" "$SURVEY_DURATION" "${4:-}" "${5:-walk}" "$6"; package_results || exit 1 ;;
  point) init_run_dir; point "${1:-wlan0}" "${2:-point}" "${3:-}" "$4"; package_results || exit 1 ;;
  package) package_existing "${1:-}"; _pk_rc=$?; [ "$_pk_rc" -eq 0 ] || exit "$_pk_rc" ;;
  help|-h|--help|"") print_help ;;
  *) echo "FEHLER: Unbekanntes Kommando: $CMD" >&2; print_help; exit 1 ;;
esac
