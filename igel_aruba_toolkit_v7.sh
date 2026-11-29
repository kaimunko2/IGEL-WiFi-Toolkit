#!/bin/sh
# IGEL Aruba WLAN Field Analyzer v7.0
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
#   ./igel_aruba_toolkit_v7.sh survey wlan0 2 600 10.10.10.50 "Station_A" /tmp/central_exports
#   ./igel_aruba_toolkit_v7.sh survey wlan0 2 600 "" "Station_A"
#   ./igel_aruba_toolkit_v7.sh assess wlan0 /tmp/central_exports
#   ./igel_aruba_toolkit_v7.sh import /tmp/central_exports
#   ./igel_aruba_toolkit_v7.sh help

VERSION="7.0"
RUN_TS="$(date +%Y%m%d_%H%M%S)"
BASE="/tmp/igel_aruba_toolkit_${RUN_TS}"
mkdir -p "$BASE" 2>/dev/null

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

: > "$AP_MAP"
: > "$RADIO_MAP"
: > "$CLIENT_MAP"

cmd_exists() { command -v "$1" >/dev/null 2>&1; }
safe_name() { echo "$1" | sed 's/[^A-Za-z0-9_.-]/_/g'; }
lower_mac() { echo "$1" | tr 'A-F' 'a-f'; }
mac_prefix5() { echo "$1" | tr 'A-F' 'a-f' | awk -F: '{print $1":"$2":"$3":"$4":"$5}'; }
csv_escape() { echo "$1" | tr '\r\n;' '   '; }

print_help() {
  cat <<EOF
IGEL Aruba WLAN Field Analyzer v$VERSION

Kommandos:
  import [export_dir]
      Aruba Central CSV-Exporte einlesen. Optional.

  assess [iface] [export_dir]
      Geraeteanalyse erzeugen. Exporte optional.

  survey [iface] [interval] [duration_seconds] [ping_target] [location] [export_dir]
      Kontinuierliche Roaming-Messung mit Dashboard-Live-Log.
      Funktioniert auch ohne export_dir.
      duration_seconds=0 bedeutet unbegrenzt bis Ctrl+C.

  point [iface] "location" [ping_target] [export_dir]
      Einzelmessung fuer einen Messpunkt.

  package
      ZIP oder TAR.GZ erzeugen.

Beispiele:
  ./igel_aruba_toolkit_v7.sh survey wlan0 2 600 "" "Station_A"
  ./igel_aruba_toolkit_v7.sh survey wlan0 2 600 "" "Station_A" /tmp/central_exports

Ausgabeordner:
  $BASE
EOF
}

run_cmd() {
  NAME="$1"; shift
  OUT="$BASE/$(safe_name "$NAME").txt"
  { echo "===== $NAME ====="; echo "Command: $*"; echo "Timestamp: $(date)"; echo; "$@" 2>&1; } > "$OUT"
}

run_shell() {
  NAME="$1"; CMD="$2"
  OUT="$BASE/$(safe_name "$NAME").txt"
  { echo "===== $NAME ====="; echo "Command: $CMD"; echo "Timestamp: $(date)"; echo; sh -c "$CMD" 2>&1; } > "$OUT"
}

freq_to_channel() {
  F="$1"
  case "$F" in ''|*[!0-9]*) echo ""; return ;; esac
  if [ "$F" -ge 2412 ] 2>/dev/null && [ "$F" -le 2472 ] 2>/dev/null; then echo $(( (F - 2407) / 5 ))
  elif [ "$F" -eq 2484 ] 2>/dev/null; then echo 14
  elif [ "$F" -ge 5000 ] 2>/dev/null && [ "$F" -le 5900 ] 2>/dev/null; then echo $(( (F - 5000) / 5 ))
  elif [ "$F" -ge 5955 ] 2>/dev/null; then echo $(( (F - 5950) / 5 ))
  else echo ""; fi
}

get_gateway() { ip route 2>/dev/null | awk '/default/ {print $3; exit}'; }
get_active_conn() { nmcli -t -f NAME,DEVICE connection show --active 2>/dev/null | awk -F: -v iface="$1" '$2==iface {print $1; exit}'; }
ping_once_ms() { [ -z "$1" ] && echo "" && return; ping -c 1 -W 1 "$1" 2>/dev/null | awk -F'time=' '/time=/ {print $2}' | awk '{print $1; exit}'; }
get_width() { iw dev "$1" info 2>/dev/null | awk -F'width: ' '/width:/ {print $2}' | awk -F',' '{print $1; exit}'; }
get_channel() { iw dev "$1" info 2>/dev/null | awk '/channel/ {print $2; exit}'; }
get_own_wlan_mac() { iw dev "$1" info 2>/dev/null | awk '/addr/ {print tolower($2); exit}'; }

get_link_field() {
  FIELD="$1"; FILE="$2"
  case "$FIELD" in
    bssid) awk '/Connected to/ {print $3; exit}' "$FILE" ;;
    ssid) awk -F'SSID: ' '/SSID:/ {print $2; exit}' "$FILE" ;;
    freq) awk '/freq:/ {print $2; exit}' "$FILE" ;;
    rssi) awk '/signal:/ {print $2; exit}' "$FILE" ;;
    rxrate) awk -F'rx bitrate: ' '/rx bitrate/ {print $2; exit}' "$FILE" ;;
    txrate) awk -F'tx bitrate: ' '/tx bitrate/ {print $2; exit}' "$FILE" ;;
  esac
}

extract_rate_mbps() { echo "$1" | awk '{print $1}'; }
extract_phy() { echo "$1" | grep -q "HE-" && echo "11ax/HE" && return; echo "$1" | grep -q "VHT-" && echo "11ac/VHT" && return; echo "$1" | grep -q "HT-" && echo "11n/HT" && return; echo "unknown"; }
extract_mcs() { echo "$1" | awk '{for(i=1;i<=NF;i++){if($i~"MCS" && (i+1)<=NF) print $(i+1)}}' | head -1; }
extract_nss() { echo "$1" | awk '{for(i=1;i<=NF;i++){if($i~"NSS" && (i+1)<=NF) print $(i+1)}}' | head -1; }

parse_scan_to_file() {
  IFACE="$1"; OUTFILE="$2"
  iw dev "$IFACE" scan 2>/dev/null | awk '
    /^BSS / {
      if (bssid != "") print bssid ";" ssid ";" signal ";" freq
      bssid=$2
      gsub(/\(on.*/, "", bssid)
      ssid=""; signal=""; freq=""
    }
    /freq:/ {freq=$2}
    /signal:/ {signal=$2}
    /^[ \t]*SSID:/ {ssid=$0; sub(/^[ \t]*SSID: /, "", ssid)}
    END {if (bssid != "") print bssid ";" ssid ";" signal ";" freq}' > "$OUTFILE"
}

detect_csv_type() {
  FILE="$1"
  HEADER="$(head -1 "$FILE" 2>/dev/null | tr 'a-z' 'A-Z')"
  echo "$HEADER" | grep -q "RADIO MAC ADDRESS" && echo "radio" && return
  echo "$HEADER" | grep -q "DEVICE NAME" && echo "$HEADER" | grep -q "LLDP" && echo "ap" && return
  echo "$HEADER" | grep -q "CLIENT NAME" && echo "$HEADER" | grep -q "BSSID" && echo "client" && return
  echo "unknown"
}

import_ap_csv() {
  awk -F',' '
  function norm(s){gsub(/^\xef\xbb\xbf/,"",s);gsub(/"/,"",s);gsub(/^[ \t]+|[ \t]+$/,"",s);return toupper(s)}
  function clean(s){gsub(/^\xef\xbb\xbf/,"",s);gsub(/"/,"",s);gsub(/^[ \t]+|[ \t]+$/,"",s);return s}
  function val(n){return (idx[n]?clean($idx[n]):"")}
  NR==1{for(i=1;i<=NF;i++)idx[norm($i)]=i;next}
  NR>1{ap=val("DEVICE NAME");mac=tolower(val("MAC"));if(ap!=""&&mac!="")print ap ";" mac ";" val("MODEL") ";" val("SITE") ";" val("GROUP") ";" val("FIRMWARE VERSION") ";" val("LLDP NEIGHBOR") ";" val("LLDP PORT") ";" val("IP ADDRESS") ";" val("SERIAL") ";" val("STATUS") ";" val("CLIENTS")}' "$1" >> "$AP_MAP"
}

import_radio_csv() {
  awk -F',' '
  function norm(s){gsub(/^\xef\xbb\xbf/,"",s);gsub(/"/,"",s);gsub(/^[ \t]+|[ \t]+$/,"",s);return toupper(s)}
  function clean(s){gsub(/^\xef\xbb\xbf/,"",s);gsub(/"/,"",s);gsub(/^[ \t]+|[ \t]+$/,"",s);return s}
  function val(n){return (idx[n]?clean($idx[n]):"")}
  NR==1{for(i=1;i<=NF;i++)idx[norm($i)]=i;next}
  NR>1{ap=val("ACCESS POINT");mac=tolower(val("RADIO MAC ADDRESS"));if(ap!=""&&mac!=""&&mac!="-")print ap ";" mac ";" val("BAND") ";" val("BANDWIDTH") ";" val("CHANNEL") ";" val("UTILIZATION (%)") ";" val("POWER (DBM)") ";" val("NOISE FLOOR (DBM)") ";" val("STATUS") ";" val("CHANNEL CHANGES") ";" val("POWER CHANGES")}' "$1" >> "$RADIO_MAP"
}

import_client_csv() {
  awk -F',' '
  function norm(s){gsub(/^\xef\xbb\xbf/,"",s);gsub(/"/,"",s);gsub(/^[ \t]+|[ \t]+$/,"",s);return toupper(s)}
  function clean(s){gsub(/^\xef\xbb\xbf/,"",s);gsub(/"/,"",s);gsub(/^[ \t]+|[ \t]+$/,"",s);return s}
  function val(n){return (idx[n]?clean($idx[n]):"")}
  NR==1{for(i=1;i<=NF;i++)idx[norm($i)]=i;next}
  NR>1{cmac=tolower(val("MAC ADDRESS"));bssid=tolower(val("BSSID"));if(cmac!=""||bssid!="")print val("CLIENT NAME") ";" cmac ";" val("CLIENT TYPE") ";" val("CLIENT STATUS") ";" val("IP ADDRESS") ";" val("AP NAME") ";" tolower(val("AP MAC ADDRESS")) ";" val("SSID") ";" bssid ";" val("CHANNEL") ";" val("BAND") ";" val("MAX SPEED") ";" val("TX SPEED") ";" val("RX SPEED") ";" val("SNR") ";" val("CLIENT HEALTH") ";" val("AUTH STATE") ";" val("OS") ";" val("CONNECTED SINCE") ";" val("CAPABILITIES")}' "$1" >> "$CLIENT_MAP"
}

import_central_exports() {
  DIR="$1"
  : > "$AP_MAP"; : > "$RADIO_MAP"; : > "$CLIENT_MAP"; : > "$BASE/import.log"

  if [ -z "$DIR" ] || [ ! -d "$DIR" ]; then
    echo "INFO: Kein Exportverzeichnis angegeben oder nicht vorhanden. Begehung laeuft nur mit Clientdaten." | tee -a "$BASE/import.log"
    return
  fi

  echo "Importiere Aruba Central Exporte aus: $DIR"
  FOUND=0
  for FILE in "$DIR"/*.csv "$DIR"/*.CSV; do
    [ -f "$FILE" ] || continue
    FOUND=1
    TYPE="$(detect_csv_type "$FILE")"
    echo "$(date) $TYPE $FILE" >> "$BASE/import.log"
    case "$TYPE" in
      ap) import_ap_csv "$FILE" ;;
      radio) import_radio_csv "$FILE" ;;
      client) import_client_csv "$FILE" ;;
      *) echo "unknown $FILE" >> "$BASE/import.log" ;;
    esac
  done

  [ "$FOUND" -eq 0 ] && echo "INFO: Keine CSV-Dateien gefunden. Begehung laeuft nur mit Clientdaten." >> "$BASE/import.log"

  sort -u "$AP_MAP" -o "$AP_MAP" 2>/dev/null
  sort -u "$RADIO_MAP" -o "$RADIO_MAP" 2>/dev/null
  sort -u "$CLIENT_MAP" -o "$CLIENT_MAP" 2>/dev/null

  echo "AP Inventory: $(wc -l < "$AP_MAP" 2>/dev/null) Eintraege"
  echo "Radio List:   $(wc -l < "$RADIO_MAP" 2>/dev/null) Eintraege"
  echo "Clients:      $(wc -l < "$CLIENT_MAP" 2>/dev/null) Eintraege"
}

lookup_radio_by_bssid() {
  BSSID="$(lower_mac "$1")"
  [ -z "$BSSID" ] && echo "UNKNOWN_AP;;;;;;;;;;" && return
  if [ -s "$RADIO_MAP" ]; then
    HIT="$(awk -F';' -v b="$BSSID" 'tolower($2)==b {print $0; exit}' "$RADIO_MAP")"
    [ -n "$HIT" ] && echo "$HIT" && return
    PFX="$(mac_prefix5 "$BSSID")"
    HIT="$(awk -F';' -v p="$PFX" 'index(tolower($2),p)==1 {print $0; exit}' "$RADIO_MAP")"
    [ -n "$HIT" ] && echo "$HIT" && return
  fi
  echo "UNKNOWN_AP;;;;;;;;;;"
}

lookup_ap_by_name() {
  AP="$1"
  [ -z "$AP" ] && echo ";;;;;;;;;;;" && return
  if [ -s "$AP_MAP" ]; then
    awk -F';' -v ap="$AP" '$1==ap {print $0; found=1; exit} END{if(!found) print ";;;;;;;;;;;"}' "$AP_MAP"
  else
    echo ";;;;;;;;;;;"
  fi
}

lookup_client_by_mac() {
  CMAC="$(lower_mac "$1")"
  [ -z "$CMAC" ] && echo ";;;;;;;;;;;;;;;;;;;" && return
  if [ -s "$CLIENT_MAP" ]; then
    awk -F';' -v m="$CMAC" 'tolower($2)==m {print $0; found=1; exit} END{if(!found) print ";;;;;;;;;;;;;;;;;;;"}' "$CLIENT_MAP"
  else
    echo ";;;;;;;;;;;;;;;;;;;"
  fi
}

resolve_ap_fields_for_bssid() {
  RADIO_LINE="$(lookup_radio_by_bssid "$1")"
  AP_NAME="$(echo "$RADIO_LINE" | awk -F';' '{print $1}')"
  RADIO_BAND="$(echo "$RADIO_LINE" | awk -F';' '{print $3}')"
  RADIO_WIDTH="$(echo "$RADIO_LINE" | awk -F';' '{print $4}')"
  RADIO_CHANNEL="$(echo "$RADIO_LINE" | awk -F';' '{print $5}')"
  RADIO_UTIL="$(echo "$RADIO_LINE" | awk -F';' '{print $6}')"
  RADIO_POWER="$(echo "$RADIO_LINE" | awk -F';' '{print $7}')"
  RADIO_NOISE="$(echo "$RADIO_LINE" | awk -F';' '{print $8}')"

  AP_LINE="$(lookup_ap_by_name "$AP_NAME")"
  AP_MODEL="$(echo "$AP_LINE" | awk -F';' '{print $3}')"
  AP_SITE="$(echo "$AP_LINE" | awk -F';' '{print $4}')"
  AP_GROUP="$(echo "$AP_LINE" | awk -F';' '{print $5}')"
  AP_FW="$(echo "$AP_LINE" | awk -F';' '{print $6}')"
  AP_LLDP="$(echo "$AP_LINE" | awk -F';' '{print $7}')"
  AP_PORT="$(echo "$AP_LINE" | awk -F';' '{print $8}')"
  echo "$AP_NAME;$AP_MODEL;$AP_SITE;$AP_GROUP;$AP_FW;$AP_LLDP;$AP_PORT;$RADIO_BAND;$RADIO_CHANNEL;$RADIO_WIDTH;$RADIO_POWER;$RADIO_UTIL;$RADIO_NOISE"
}

score_health() {
  RSSI="$1"; TXMBPS="$2"; RETRY_DELTA="$3"; UTIL="$4"; GOOD_APS="$5"; STATE="$6"
  SCORE=100
  [ "$STATE" != "CONNECTED" ] && SCORE=$((SCORE-60))
  if [ -n "$RSSI" ]; then
    if [ "$RSSI" -lt -75 ] 2>/dev/null; then SCORE=$((SCORE-35))
    elif [ "$RSSI" -lt -72 ] 2>/dev/null; then SCORE=$((SCORE-25))
    elif [ "$RSSI" -lt -67 ] 2>/dev/null; then SCORE=$((SCORE-12)); fi
  fi
  TXI="$(echo "$TXMBPS" | awk -F. '{print $1}')"
  if [ -n "$TXI" ]; then
    if [ "$TXI" -lt 100 ] 2>/dev/null; then SCORE=$((SCORE-25))
    elif [ "$TXI" -lt 300 ] 2>/dev/null; then SCORE=$((SCORE-15))
    elif [ "$TXI" -lt 600 ] 2>/dev/null; then SCORE=$((SCORE-8)); fi
  fi
  [ "$RETRY_DELTA" -gt 50 ] 2>/dev/null && SCORE=$((SCORE-20))
  [ "$RETRY_DELTA" -gt 15 ] 2>/dev/null && [ "$RETRY_DELTA" -le 50 ] 2>/dev/null && SCORE=$((SCORE-10))
  UI="$(echo "$UTIL" | awk -F. '{print $1}')"
  [ "$UI" -gt 80 ] 2>/dev/null && SCORE=$((SCORE-20))
  [ "$UI" -gt 60 ] 2>/dev/null && [ "$UI" -le 80 ] 2>/dev/null && SCORE=$((SCORE-10))
  [ "$GOOD_APS" -lt 1 ] 2>/dev/null && SCORE=$((SCORE-10))
  [ "$SCORE" -lt 0 ] && SCORE=0
  [ "$SCORE" -gt 100 ] && SCORE=100
  echo "$SCORE"
}

score_candidate() {
  RSSI="$1"; UTIL="$2"; SCORE=100
  if [ -n "$RSSI" ]; then
    if [ "$RSSI" -lt -80 ] 2>/dev/null; then SCORE=$((SCORE-55))
    elif [ "$RSSI" -lt -75 ] 2>/dev/null; then SCORE=$((SCORE-40))
    elif [ "$RSSI" -lt -70 ] 2>/dev/null; then SCORE=$((SCORE-25))
    elif [ "$RSSI" -lt -67 ] 2>/dev/null; then SCORE=$((SCORE-12)); fi
  fi
  UI="$(echo "$UTIL" | awk -F. '{print $1}')"
  [ "$UI" -gt 80 ] 2>/dev/null && SCORE=$((SCORE-25))
  [ "$UI" -gt 60 ] 2>/dev/null && [ "$UI" -le 80 ] 2>/dev/null && SCORE=$((SCORE-15))
  [ "$UI" -gt 40 ] 2>/dev/null && [ "$UI" -le 60 ] 2>/dev/null && SCORE=$((SCORE-8))
  [ "$SCORE" -lt 0 ] && SCORE=0
  [ "$SCORE" -gt 100 ] && SCORE=100
  echo "$SCORE"
}

make_top_candidates_file() {
  TMP_SCAN="$1"; SSID="$2"; CURRENT_BSSID="$3"; OUT="$4"
  : > "$OUT"
  awk -F';' -v ssid="$SSID" '$2 == ssid {print $0}' "$TMP_SCAN" | sort -t';' -k3,3nr | sed -n '1,5p' | while IFS=";" read CBSSID CSSID CSIGNAL CFREQ; do
    CFIELDS="$(resolve_ap_fields_for_bssid "$CBSSID")"
    CAP="$(echo "$CFIELDS" | awk -F';' '{print $1}')"; [ -z "$CAP" ] && CAP="UNKNOWN_AP"
    CCHAN="$(echo "$CFIELDS" | awk -F';' '{print $9}')"
    CWIDTH="$(echo "$CFIELDS" | awk -F';' '{print $10}')"
    CUTIL="$(echo "$CFIELDS" | awk -F';' '{print $12}')"
    [ -z "$CCHAN" ] && CCHAN="$(freq_to_channel "$CFREQ")"
    CSCORE="$(score_candidate "$CSIGNAL" "$CUTIL")"
    MARK=" "; [ "$(lower_mac "$CBSSID")" = "$(lower_mac "$CURRENT_BSSID")" ] && MARK="*"
    printf "%s;%s;%s;%s;%s;%s;%s;%s\n" "$CSCORE" "$MARK" "$CAP" "$CBSSID" "$CSIGNAL" "$CCHAN" "$CWIDTH" "$CUTIL" >> "$OUT"
  done
  sort -t';' -k1,1nr "$OUT" -o "$OUT" 2>/dev/null
}

bar() {
  VAL="$1"; MAX="$2"; [ -z "$VAL" ] && VAL=0; [ -z "$MAX" ] && MAX=100
  N=$((VAL * 20 / MAX)); [ "$N" -lt 0 ] && N=0; [ "$N" -gt 20 ] && N=20
  i=0; while [ "$i" -lt "$N" ]; do printf "#"; i=$((i+1)); done
  while [ "$i" -lt 20 ]; do printf "."; i=$((i+1)); done
}

append_history() {
  TS="$1"; AP="$2"; RSSI="$3"; TX="$4"; RX="$5"; RET="$6"; HEALTH="$7"; WARN="$8"
  SHORTAP="$(echo "$AP" | sed 's/^AP//' | cut -c1-12)"
  echo "$TS;$SHORTAP;$RSSI;$TX;$RX;$RET;$HEALTH;$WARN" >> "$HISTORY_LOG"
  tail -12 "$HISTORY_LOG" > "$HISTORY_LOG.tmp" 2>/dev/null && mv "$HISTORY_LOG.tmp" "$HISTORY_LOG"
}

append_event_if_changed() {
  TS="$1"; NEW="$2"; FILE="$3"; TEXT="$4"
  OLD=""; [ -f "$FILE" ] && OLD="$(cat "$FILE" 2>/dev/null)"
  if [ "$OLD" != "$NEW" ]; then
    echo "$NEW" > "$FILE"
    echo "$TS  $TEXT" >> "$EVENT_LOG"
    echo "$TS;$TEXT" >> "$ROAM_TIMELINE"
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
  TS_NOW="$1"; LOCATION="$2"; HEALTH="$3"; STATE="$4"; SSID="$5"; OWN_MAC="$6"; AP_NAME="$7"; AP_MODEL="$8"; AP_SITE="$9"; AP_GROUP="${10}"; AP_LLDP="${11}"; AP_PORT="${12}"; BSSID="${13}"; RSSI="${14}"; SIGNAL_AVG="${15}"; C_SNR="${16}"; RADIO_NOISE="${17}"; TXMBPS="${18}"; RXMBPS="${19}"; TXPHY="${20}"; TXMCS="${21}"; TXNSS="${22}"; RADIO_CHANNEL="${23}"; RADIO_WIDTH="${24}"; RADIO_POWER="${25}"; RADIO_UTIL="${26}"; RETRY_DELTA="${27}"; RETRIES_PER_SEC="${28}"; VISIBLE_AP_COUNT="${29}"; VISIBLE_GOOD_AP_COUNT="${30}"; GW_PING="${31}"; TARGET_PING="${32}"; ROAM="${33}"; WARN="${34}"; CAND_FILE="${35}"; OUT="${36}"; EXPORT_STATE="${37}"
  clear 2>/dev/null
  echo "================================================================================"
  printf " IGEL WLAN FIELD ANALYZER v%-5s                         %s\n" "$VERSION" "$TS_NOW"
  echo "================================================================================"
  printf " Status      %-12s     WLAN Health %3s%%  " "$STATE" "$HEALTH"; bar "$HEALTH" 100; echo
  printf " SSID        %-18s Standort     %s\n" "$SSID" "$LOCATION"
  printf " Client MAC  %-18s Exportdaten  %s\n" "$OWN_MAC" "$EXPORT_STATE"
  echo "================================================================================"
  echo " Aktuelle Verbindung"
  echo "================================================================================"
  printf " AP          %-18s Modell       %s\n" "${AP_NAME:-UNKNOWN_AP}" "$AP_MODEL"
  printf " BSSID       %-18s Site/Gruppe  %s / %s\n" "$BSSID" "$AP_SITE" "$AP_GROUP"
  printf " Switch      %-18s Port         %s\n" "$AP_LLDP" "$AP_PORT"
  echo
  printf " RSSI        %-7s dBm       Signal Avg   %s dBm\n" "$RSSI" "$SIGNAL_AVG"
  printf " SNR         %-7s           Noise Floor  %s dBm\n" "${C_SNR:-n/a}" "${RADIO_NOISE:-n/a}"
  echo
  printf " TX          %-7s MBit/s    RX           %s MBit/s\n" "${TXMBPS:-n/a}" "${RXMBPS:-n/a}"
  printf " PHY         %-12s      MCS/NSS      %s / %s\n" "$TXPHY" "$TXMCS" "$TXNSS"
  echo
  printf " Kanal       %-7s          Breite       %s\n" "$RADIO_CHANNEL" "$RADIO_WIDTH"
  printf " AP Power    %-7s dBm      Utilization  %s %%\n" "${RADIO_POWER:-n/a}" "${RADIO_UTIL:-n/a}"
  printf " Retry       %-7s          Retry/s      %s\n" "$RETRY_DELTA" "$RETRIES_PER_SEC"
  printf " GW RTT      %-7s ms       Target RTT   %s ms\n" "${GW_PING:-n/a}" "${TARGET_PING:-n/a}"
  printf " Sichtbar    %-7s          Roam-Kand.   %s\n" "$VISIBLE_AP_COUNT" "$VISIBLE_GOOD_AP_COUNT"
  echo "================================================================================"
  echo " Top 5 Kandidaten, * = aktuell verbunden"
  echo "================================================================================"
  if [ -f "$CAND_FILE" ]; then
    while IFS=";" read CSCORE MARK CAP CBSSID CSIGNAL CCHAN CWIDTH CUTIL; do
      printf " %s %-13s RSSI=%4s  Ch=%-4s Width=%-7s Util=%-4s Score=%3s\n" "$MARK" "$CAP" "$CSIGNAL" "$CCHAN" "$CWIDTH" "$CUTIL" "$CSCORE"
    done < "$CAND_FILE"
  fi
  echo "================================================================================"
  echo " Verlauf, letzte 12 Messungen"
  echo "================================================================================"
  printf " Zeit      AP            RSSI    TX      RX      Ret/s   H%%   Warnung\n"
  [ -f "$HISTORY_LOG" ] && while IFS=";" read HTS HAP HRSSI HTX HRX HRET HHEALTH HWARN; do
    printf " %-8s %-12s %-7s %-7s %-7s %-7s %-4s %s\n" "$(echo "$HTS" | awk '{print $2}')" "$HAP" "$HRSSI" "$HTX" "$HRX" "$HRET" "$HHEALTH" "$HWARN"
  done < "$HISTORY_LOG"
  echo "================================================================================"
  echo " Ereignisse"
  echo "================================================================================"
  [ -f "$EVENT_LOG" ] && cat "$EVENT_LOG"
  echo "================================================================================"
  echo " Warnungen: ${WARN:-keine}"
  [ "$ROAM" = "YES" ] && echo " ROAMING erkannt"
  echo " CSV: $OUT"
  echo " Beenden mit Ctrl+C"
  echo "================================================================================"
}

survey_header() {
  OUT="$1"
  echo "timestamp;location;type;health_score;state;ssid;bssid;ap_name;ap_model;ap_site;ap_group;ap_fw;ap_lldp_neighbor;ap_lldp_port;radio_band;radio_channel;radio_width;radio_power_dbm;radio_util_pct;radio_noise_floor;freq_mhz;channel;width;rssi_dbm;signal_avg_dbm;beacon_signal_avg_dbm;tx_mbps;rx_mbps;tx_phy;rx_phy;tx_mcs;rx_mcs;tx_nss;rx_nss;tx_bitrate_live;rx_bitrate_live;tx_retries_delta;retries_per_sec;tx_failed;visible_ap_count;visible_good_ap_count;best_visible_bssid;best_visible_ap;best_visible_rssi;second_visible_bssid;second_visible_ap;second_visible_rssi;roam_event;gateway_ping_ms;target_ping_ms;central_client_tx;central_client_rx;central_client_snr;central_client_health;central_client_auth;warnings" > "$OUT"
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
    echo "$TS_NOW;$LOCATION;$PREV_AP;$LAST_BSSID;$AP_NAME;$BSSID;$PREV_RSSI;$RSSI;$PREV_TX;$TXMBPS;$PREV_RX;$RXMBPS;$PREV_RET;$RETRIES_PER_SEC;$PREV_HEALTH;$HEALTH;$RATING" >> "$ROAM_EVENTS"
    echo "$TS_NOW ROAM $LAST_BSSID -> $BSSID at $LOCATION RSSI=$RSSI TX=$TXMBPS RX=$RXMBPS rating=$RATING" >> "$LOG"
    echo "$TS_NOW  ROAM $PREV_AP -> $AP_NAME  RSSI $PREV_RSSI -> $RSSI  TX $PREV_TX -> $TXMBPS  H $PREV_HEALTH -> $HEALTH" >> "$EVENT_LOG"
    echo "$TS_NOW;ROAM $PREV_AP -> $AP_NAME RSSI $PREV_RSSI -> $RSSI TX $PREV_TX -> $TXMBPS HEALTH $PREV_HEALTH -> $HEALTH" >> "$ROAM_TIMELINE"
  fi
  [ -n "$BSSID" ] && echo "$BSSID" > "$LAST_BSSID_FILE"

  echo "$AP_NAME;$RSSI;$TXMBPS;$RXMBPS;$RETRIES_PER_SEC;$HEALTH" > "$BASE/.last_summary"

  echo "$TS_NOW;$(csv_escape "$LOCATION");SUMMARY;$HEALTH;$STATE;$(csv_escape "$SSID");$BSSID;$(csv_escape "$AP_NAME");$(csv_escape "$AP_MODEL");$(csv_escape "$AP_SITE");$(csv_escape "$AP_GROUP");$(csv_escape "$AP_FW");$(csv_escape "$AP_LLDP");$(csv_escape "$AP_PORT");$(csv_escape "$RADIO_BAND");$(csv_escape "$RADIO_CHANNEL");$(csv_escape "$RADIO_WIDTH");$(csv_escape "$RADIO_POWER");$(csv_escape "$RADIO_UTIL");$(csv_escape "$RADIO_NOISE");$FREQ;$CUR_CHANNEL;$WIDTH;$RSSI;$SIGNAL_AVG;$BEACON_AVG;$TXMBPS;$RXMBPS;$(csv_escape "$TXPHY");$(csv_escape "$RXPHY");$TXMCS;$RXMCS;$TXNSS;$RXNSS;$(csv_escape "$TXRATE");$(csv_escape "$RXRATE");$RETRY_DELTA;$RETRIES_PER_SEC;$TX_FAILED;$VISIBLE_AP_COUNT;$VISIBLE_GOOD_AP_COUNT;$BEST_BSSID;$(csv_escape "$BEST_AP");$BEST_RSSI;$SECOND_BSSID;$(csv_escape "$SECOND_AP");$SECOND_RSSI;$ROAM;$GW_PING;$TARGET_PING;$(csv_escape "$C_TX");$(csv_escape "$C_RX");$(csv_escape "$C_SNR");$(csv_escape "$C_HEALTH");$(csv_escape "$C_AUTH");$WARN" >> "$OUT"

  echo "$TS_NOW;$LOCATION;$STATE;$SSID;$BSSID;$AP_NAME;$RSSI;$SIGNAL_AVG;$TXMBPS;$RXMBPS;$TXPHY;$RXPHY;$TXMCS;$RXMCS;$TXNSS;$RXNSS;$RETRY_DELTA;$RETRIES_PER_SEC;$HEALTH;$GW_PING;$TARGET_PING;$WARN" >> "$CLIENT_HISTORY"
  echo "$TS_NOW;$AP_NAME;$BSSID;$RADIO_BAND;$RADIO_CHANNEL;$RADIO_WIDTH;$RADIO_POWER;$RADIO_UTIL;$RADIO_NOISE;$HEALTH;$EXPORT_STATE" >> "$RF_HEALTH"

  while IFS=";" read CSCORE MARK CAP CBSSID CSIGNAL CCHAN CWIDTH CUTIL; do
    echo "$TS_NOW;$LOCATION;$AP_NAME;$BSSID;$CAP;$CBSSID;$CSIGNAL;$CCHAN;$CWIDTH;$CUTIL;$CSCORE" >> "$AP_NEIGHBORS"
  done < "$TMP_CAND"

  append_history "$TS_NOW" "$AP_NAME" "$RSSI" "$TXMBPS" "$RXMBPS" "$RETRIES_PER_SEC" "$HEALTH" "$WARN"
  append_event_if_changed "$TS_NOW" "$AP_NAME" "$BASE/.last_event_ap" "AP-Status: $AP_NAME BSSID=$BSSID RSSI=$RSSI"
  append_event_if_changed "$TS_NOW" "$WARN" "$BASE/.last_event_warn" "Warnstatus: ${WARN:-keine}"

  print_dashboard "$TS_NOW" "$LOCATION" "$HEALTH" "$STATE" "$SSID" "$OWN_MAC" "$AP_NAME" "$AP_MODEL" "$AP_SITE" "$AP_GROUP" "$AP_LLDP" "$AP_PORT" "$BSSID" "$RSSI" "$SIGNAL_AVG" "$C_SNR" "$RADIO_NOISE" "$TXMBPS" "$RXMBPS" "$TXPHY" "$TXMCS" "$TXNSS" "$RADIO_CHANNEL" "$RADIO_WIDTH" "$RADIO_POWER" "$RADIO_UTIL" "$RETRY_DELTA" "$RETRIES_PER_SEC" "$VISIBLE_AP_COUNT" "$VISIBLE_GOOD_AP_COUNT" "$GW_PING" "$TARGET_PING" "$ROAM" "$WARN" "$TMP_CAND" "$OUT" "$EXPORT_STATE"

  rm -f "$TMP_LINK" "$TMP_STATION" "$TMP_SCAN" "$TMP_CAND" 2>/dev/null
}

assess() {
  IFACE="${1:-wlan0}"; EXPORT_DIR="$2"; import_central_exports "$EXPORT_DIR"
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
  import_central_exports "$EXPORT_DIR"
  EXPORT_STATE="none"
  [ -s "$AP_MAP" ] || [ -s "$RADIO_MAP" ] || [ -s "$CLIENT_MAP" ] && EXPORT_STATE="partial"
  [ -s "$AP_MAP" ] && [ -s "$RADIO_MAP" ] && EXPORT_STATE="ap+radio"
  [ -s "$AP_MAP" ] && [ -s "$RADIO_MAP" ] && [ -s "$CLIENT_MAP" ] && EXPORT_STATE="full"

  OUT="$BASE/roaming_survey.csv"; LOG="$BASE/roaming_events.log"; LAST_BSSID_FILE="$BASE/.last_bssid"; LAST_RETRIES_FILE="$BASE/.last_retries"
  : > "$EVENT_LOG"; : > "$HISTORY_LOG"
  survey_header "$OUT"; write_headers
  echo "Starte Survey, Ausgabe: $OUT"; sleep 1
  START_EPOCH="$(date +%s)"
  while true; do
    single_measurement "$IFACE" "$LOCATION" "$TARGET" "$OUT" "$LOG" "$LAST_BSSID_FILE" "$LAST_RETRIES_FILE" "$INTERVAL" "$EXPORT_STATE"
    if [ "$DURATION" -gt 0 ] 2>/dev/null; then NOW_EPOCH="$(date +%s)"; ELAPSED=$((NOW_EPOCH - START_EPOCH)); [ "$ELAPSED" -ge "$DURATION" ] && break; fi
    sleep "$INTERVAL"
  done
  echo "Survey beendet: $OUT"
}

point() {
  IFACE="${1:-wlan0}"; LOCATION="${2:-point}"; TARGET="${3:-}"; EXPORT_DIR="$4"
  import_central_exports "$EXPORT_DIR"
  EXPORT_STATE="none"; [ -s "$AP_MAP" ] || [ -s "$RADIO_MAP" ] || [ -s "$CLIENT_MAP" ] && EXPORT_STATE="partial"
  OUT="$BASE/point_$(safe_name "$LOCATION").csv"; LOG="$BASE/point_$(safe_name "$LOCATION").log"; LAST_BSSID_FILE="$BASE/.point_last_bssid"; LAST_RETRIES_FILE="$BASE/.point_last_retries"
  : > "$EVENT_LOG"; : > "$HISTORY_LOG"; survey_header "$OUT"; write_headers
  single_measurement "$IFACE" "$LOCATION" "$TARGET" "$OUT" "$LOG" "$LAST_BSSID_FILE" "$LAST_RETRIES_FILE" "1" "$EXPORT_STATE"
  echo "Point-Messung gespeichert: $OUT"
}

package_results() {
  cat > "$BASE/README.txt" <<EOF
IGEL Aruba WLAN Field Analyzer v$VERSION
Zeitpunkt: $RUN_TS

Dieses Toolkit funktioniert auch ohne Aruba Central Exporte.
Exportstatus wird im Live-Dashboard angezeigt:
- none: keine Exporte
- partial: mindestens ein Export
- ap+radio: AP- und Radio-Export vorhanden
- full: AP-, Radio- und Client-Export vorhanden

Wichtige Dateien:
- roaming_survey.csv
- roaming_events.csv
- rf_health.csv
- ap_neighbors.csv
- client_history.csv
- roaming_timeline.csv
- live_events.log
- live_history.log
- import.log
- aruba_ap_inventory.map
- aruba_radio.map
- aruba_clients.map
- assessment-summary.txt
EOF
  if cmd_exists zip; then zip -r "${BASE}.zip" "$BASE" >/dev/null 2>&1; echo "${BASE}.zip"; else tar -czf "${BASE}.tar.gz" "$BASE" 2>/dev/null; echo "${BASE}.tar.gz"; fi
}

CMD="$1"; shift 2>/dev/null
case "$CMD" in
  import) import_central_exports "${1:-}"; package_results ;;
  assess) assess "${1:-wlan0}" "$2"; package_results ;;
  survey) survey "${1:-wlan0}" "${2:-2}" "${3:-0}" "${4:-}" "${5:-walk}" "$6"; package_results ;;
  point) point "${1:-wlan0}" "${2:-point}" "${3:-}" "$4"; package_results ;;
  package) package_results ;;
  help|-h|--help|"") print_help ;;
  *) echo "Unbekanntes Kommando: $CMD"; print_help; exit 1 ;;
esac
