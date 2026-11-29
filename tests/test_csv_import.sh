# Quote-aware CSV import (BOM, CRLF, column order) and damaged exports.
. "$(dirname "$0")/lib.sh"
EXP="$T_ROOT/tests/fixtures/exports"
setup_env

# --- AP export with BOM, quoted commas, ';' in a value
run_toolkit import "$EXP/ap_radio"
find_rundir
APMAP="$T_RUNDIR/aruba_ap_inventory.map"
RADIOMAP="$T_RUNDIR/aruba_radio.map"
assert_eq "import exits 0" "0" "$T_RC"
assert_eq "AP map line: BOM stripped, quoted comma kept, ';' -> space, MAC lower-case" \
  "APKAS001019;aa:bb:cc:dd:ee:00;AP-515;Kassel, Haus 1;grp x;10.7.1;sw-kas-01;1/1/7;10.4.0.7;SN123;Up;3" \
  "$(cat "$APMAP" 2>/dev/null)"

# --- radio export with CRLF, noise floor as last column
assert_eq "radio map line has noise floor -92" \
  "APKAS001019;aa:bb:cc:dd:ee:10;5 GHz;80 MHz;149;35;18;-92;Up;2;1" "$(cat "$RADIOMAP" 2>/dev/null)"
cr="$(cat "$T_RUNDIR"/*.map | tr -d -c '\r' | wc -c | tr -d ' ')"
assert_eq "no CR byte in any .map file" "0" "$cr"
cp "$RADIOMAP" "$T_TMP/radio_first.map"

# --- different column order gives the same radio map line
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit import "$EXP/radio_reordered"
find_rundir
assert_eq "radio export with other column order yields same map line" \
  "$(cat "$T_TMP/radio_first.map")" "$(cat "$T_RUNDIR/aruba_radio.map" 2>/dev/null)"

# --- survey with AP + radio fixtures: values reach roaming_survey.csv
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit survey wlan0 1 1 "" "Station_A" "$EXP/ap_radio"
find_rundir
S="$T_RUNDIR/roaming_survey.csv"
assert_eq "survey: ap_name from radio map" "APKAS001019" "$(csv_col "$S" ap_name)"
assert_eq "survey: ap_site with comma" "Kassel, Haus 1" "$(csv_col "$S" ap_site)"
assert_eq "survey: radio_noise_floor" "-92" "$(csv_col "$S" radio_noise_floor)"

# --- damaged exports do not abort the import
# Fake `date` whose output contains lowercase "u" and the type names, so the
# log assertions cannot depend on the date text.
REAL_DATE="$(command -v date)"
mkdir -p "$T_TMP/fakedate"
printf '#!/bin/sh\n[ $# -eq 0 ] && { echo "Mon Jun  1 10:00:00 UTC 2026 unknown ap radio client"; exit 0; }\nexec %s "$@"\n' "$REAL_DATE" > "$T_TMP/fakedate/date"
chmod +x "$T_TMP/fakedate/date"
OLD_PATH="$PATH"; PATH="$T_TMP/fakedate:$PATH"
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit import "$EXP/damaged"
PATH="$OLD_PATH"
find_rundir
LOG="$T_RUNDIR/import.log"
assert_eq "damaged import exits 0" "0" "$T_RC"
assert_contains "fake date was used in import.log" "$(cat "$LOG")" "Mon Jun  1 10:00:00 UTC 2026"
# log_has TYPE FILE: number of log lines ending in " TYPE <export dir>/FILE"
log_has() { awk -v s=" $1 $EXP/damaged/$2" 'length($0) >= length(s) && substr($0, length($0) - length(s) + 1) == s {c++} END {print c+0}' "$LOG"; }
assert_eq "import.log: radio_ok.csv detected as radio" "1" "$(log_has radio radio_ok.csv)"
assert_eq "import.log: unknown.csv detected as unknown" "1" "$(log_has unknown unknown.csv)"
assert_eq "import.log: empty.csv detected as unknown" "1" "$(log_has unknown empty.csv)"
assert_eq "import.log: ap_short.csv detected as ap" "1" "$(log_has ap ap_short.csv)"
assert_eq "AP map: short row and unterminated-quote row kept with empty fields" \
  "APBAD2;aa:bb:cc:dd:ee:30;AP-5;;;;;;;;;
APSHORT1;aa:bb:cc:dd:ee:20;AP-505;;;;;;;;;" "$(cat "$T_RUNDIR/aruba_ap_inventory.map")"
assert_eq "valid radio row imported" "APKAS001019;aa:bb:cc:dd:ee:10;5 GHz;80 MHz;149;35;18;-92;Up;2;1" \
  "$(cat "$T_RUNDIR/aruba_radio.map")"
badap="$(awk -F';' 'NF!=12 {c++} END{print c+0}' "$T_RUNDIR/aruba_ap_inventory.map")"
assert_eq "AP map: every line has 12 fields" "0" "$badap"
badradio="$(awk -F';' 'NF!=11 {c++} END{print c+0}' "$T_RUNDIR/aruba_radio.map")"
assert_eq "radio map: every line has 11 fields" "0" "$badradio"
badcl="$(awk -F';' 'NF!=20 {c++} END{print c+0}' "$T_RUNDIR/aruba_clients.map")"
assert_eq "client map: every line has 20 fields (or is empty)" "0" "$badcl"
finish
