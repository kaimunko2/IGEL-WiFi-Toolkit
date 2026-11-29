# Only the own client record from the Central client export is kept.
. "$(dirname "$0")/lib.sh"
EXP="$T_ROOT/tests/fixtures/exports/client"
setup_env

run_toolkit survey wlan0 1 1 "" "Station_A" "$EXP"
find_rundir
CMAP="$T_RUNDIR/aruba_clients.map"
assert_eq "survey exits 0" "0" "$T_RC"
assert_eq "client map has exactly 1 line" "1" "$(wc -l < "$CMAP" | tr -d ' ')"
assert_eq "client map line is the own client (lower-case MAC, 20 fields)" "1" \
  "$(awk -F';' '$1=="igel-own" && $2=="11:22:33:44:55:66" && NF==20' "$CMAP" | wc -l | tr -d ' ')"
leaks="$(grep -r -i -l -e 'de:ad:be:ef' -e 'max-laptop' -e 'anna-phone' -e '10.4.1.77' "$T_RUNDIR" | wc -l | tr -d ' ')"
assert_eq "no file in the run dir contains other clients" "0" "$leaks"
S="$T_RUNDIR/roaming_survey.csv"
assert_eq "survey row has central_client_snr 41" "41" "$(csv_col "$S" central_client_snr)"
assert_eq "survey row has central_client_health 95" "95" "$(csv_col "$S" central_client_health)"
assert_eq "survey row has central_client_tx 866" "866" "$(csv_col "$S" central_client_tx)"
assert_contains "import.log states read/kept client rows" "$(cat "$T_RUNDIR/import.log")" "3 Zeilen gelesen, 1 behalten"

# optional iface argument of import (default wlan0)
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit import "$EXP" wlan0
find_rundir
assert_eq "import <dir> <iface>: 1 client line" "1" "$(wc -l < "$T_RUNDIR/aruba_clients.map" | tr -d ' ')"

# own MAC unknown (info.txt without addr line): nothing is stored
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
copy_fixtures
grep -v 'addr' "$MOCK_FIXTURES/info.txt" > "$MOCK_FIXTURES/info.new" && mv "$MOCK_FIXTURES/info.new" "$MOCK_FIXTURES/info.txt"
run_toolkit survey wlan0 1 1 "" "Station_A" "$EXP"
find_rundir
assert_eq "no addr: client map is empty" "0" "$(wc -c < "$T_RUNDIR/aruba_clients.map" | tr -d ' ')"
assert_eq "no addr: no other client anywhere in run dir" "0" \
  "$(grep -r -i -l -e 'de:ad:be:ef' -e 'max-laptop' -e 'igel-own' "$T_RUNDIR" | wc -l | tr -d ' ')"
assert_contains "no addr: import.log states 3 read, 0 kept" "$(cat "$T_RUNDIR/import.log")" "3 Zeilen gelesen, 0 behalten"
finish
