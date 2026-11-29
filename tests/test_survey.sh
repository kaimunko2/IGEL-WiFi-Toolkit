# Survey rows are persisted; candidate scores use the scan RSSI.
. "$(dirname "$0")/lib.sh"
setup_env
run_toolkit survey wlan0 1 2 "" "Station_A"
find_rundir
if [ -z "$T_RUNDIR" ] || [ ! -f "$T_RUNDIR/roaming_survey.csv" ]; then
  bad "run dir with roaming_survey.csv exists in IGEL_TOOLKIT_OUTDIR" "T_RUNDIR=$T_RUNDIR"
  finish
fi
SURVEY="$T_RUNDIR/roaming_survey.csv"
NEIGH="$T_RUNDIR/ap_neighbors.csv"
stdout="$(cat "$T_TMP/stdout")"

# --- roaming_survey.csv
rows="$(tail -n +2 "$SURVEY" | wc -l | tr -d ' ')"
[ "$rows" -ge 2 ] && ok "survey csv has at least 2 data rows" || bad "survey csv has at least 2 data rows" "rows=$rows"
hdr_fields="$(head -1 "$SURVEY" | awk -F';' '{print NF}')"
assert_eq "survey header has 56 fields" "56" "$hdr_fields"
bad_rows="$(tail -n +2 "$SURVEY" | awk -F';' -v n="$hdr_fields" '$3!="SUMMARY" || $7!="aa:bb:cc:dd:ee:10" || $24!="-46" || NF!=n {c++} END{print c+0}')"
assert_eq "every survey row: SUMMARY, bssid ee:10, rssi -46, 56 fields" "0" "$bad_rows"

# --- ap_neighbors.csv
nrows="$(tail -n +2 "$NEIGH" | wc -l | tr -d ' ')"
assert_eq "neighbors: 2 rows per measurement" "$((rows * 2))" "$nrows"
bad_n="$(tail -n +2 "$NEIGH" | awk -F';' 'NF!=11 || /SUMMARY/ {c++} END{print c+0}')"
assert_eq "neighbors: 11 fields, no SUMMARY" "0" "$bad_n"
assert_eq "neighbors: one row per measurement for ee:10" "$rows" "$(awk -F';' '$6=="aa:bb:cc:dd:ee:10"' "$NEIGH" | wc -l | tr -d ' ')"
assert_eq "neighbors: one row per measurement for ff:20" "$rows" "$(awk -F';' '$6=="aa:bb:cc:dd:ff:20"' "$NEIGH" | wc -l | tr -d ' ')"

# --- stdout
assert_contains "stdout reports survey end" "$stdout" "Survey beendet: $T_RUNDIR/roaming_survey.csv"
cycles="$(printf '%s\n' "$stdout" | grep -c 'Top 5 Kandidaten')"
cands="$(printf '%s\n' "$stdout" | grep -c 'Ch=.*Width=.*Util=.*Score=')"
assert_eq "dashboard: 2 candidate lines per cycle" "$((cycles * 2))" "$cands"
assert_eq "dashboard: cycles equal survey rows" "$rows" "$cycles"
assert_not_contains "dashboard: no SUMMARY candidate" "$(printf '%s\n' "$stdout" | grep 'Score=')" "SUMMARY"

# --- candidate score uses the scan RSSI
assert_eq "score for -85.00 candidate is 45" "45" "$(awk -F';' '$6=="aa:bb:cc:dd:ff:20" {print $11; exit}' "$NEIGH")"
assert_eq "score for -46.00 candidate is 100" "100" "$(awk -F';' '$6=="aa:bb:cc:dd:ee:10" {print $11; exit}' "$NEIGH")"
finish
