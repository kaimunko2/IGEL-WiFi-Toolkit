# Every output CSV is escaped: no row has more fields than its header.
. "$(dirname "$0")/lib.sh"
setup_env
copy_fixtures
# Roam scenario: cycle 1 sees ee:10 (link.txt), cycle 2 sees ff:20.
sed 's/aa:bb:cc:dd:ee:10/aa:bb:cc:dd:ff:20/' "$MOCK_FIXTURES/link.txt" > "$MOCK_FIXTURES/link.2.txt"
MOCK_COUNTER="$T_TMP/counter"; export MOCK_COUNTER

run_toolkit survey wlan0 1 2 "" "Flur;A"
find_rundir
assert_eq "survey exits 0" "0" "$T_RC"
for f in roaming_survey roaming_events rf_health ap_neighbors client_history roaming_timeline; do
  F="$T_RUNDIR/$f.csv"
  hdr="$(head -1 "$F" | awk -F';' '{print NF}')"
  rows="$(tail -n +2 "$F" | wc -l | tr -d ' ')"
  bad="$(tail -n +2 "$F" | awk -F';' -v n="$hdr" 'NF!=n {c++} END{print c+0}')"
  [ "$rows" -ge 1 ] && ok "$f.csv has data rows" || bad "$f.csv has data rows" "rows=$rows"
  assert_eq "$f.csv: every row has $hdr fields" "0" "$bad"
done

S="$T_RUNDIR/roaming_survey.csv"
assert_eq "survey location stored as 'Flur A'" "Flur A" "$(csv_col "$S" location)"
assert_eq "events location stored as 'Flur A'" "Flur A" "$(csv_col "$T_RUNDIR/roaming_events.csv" location)"
assert_eq "history location stored as 'Flur A'" "Flur A" "$(csv_col "$T_RUNDIR/client_history.csv" location)"
assert_eq "neighbors location stored as 'Flur A'" "Flur A" "$(csv_col "$T_RUNDIR/ap_neighbors.csv" location)"
assert_eq "roaming_events has an ee:10 -> ff:20 row" "1" \
  "$(awk -F';' 'NR>1 && $4=="aa:bb:cc:dd:ee:10" && $6=="aa:bb:cc:dd:ff:20"' "$T_RUNDIR/roaming_events.csv" | head -1 | wc -l | tr -d ' ')"
finish
