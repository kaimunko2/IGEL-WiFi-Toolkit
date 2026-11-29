# Run dir lifecycle, no-argument help, survey argument validation.
. "$(dirname "$0")/lib.sh"
setup_env

run_toolkit help
assert_eq "help: exit 0" "0" "$T_RC"
assert_eq "help: creates nothing in outdir" "0" "$(ls -A "$T_OUT" | wc -l | tr -d ' ')"
assert_not_contains "help: no concrete run dir" "$(cat "$T_TMP/stdout")" "igel_aruba_toolkit_20"
assert_contains "help: shows location pattern" "$(cat "$T_TMP/stdout")" "igel_aruba_toolkit_<"

run_toolkit
assert_eq "no args: exit 0" "0" "$T_RC"
assert_contains "no args: prints Kommandos:" "$(cat "$T_TMP/stdout")" "Kommandos:"
assert_eq "no args: creates no run dir" "0" "$(count_rundirs)"

run_toolkit frobnicate
assert_eq "unknown command: exit 1" "1" "$T_RC"
assert_contains "unknown command: help on stdout" "$(cat "$T_TMP/stdout")" "Kommandos:"
assert_contains "unknown command: FEHLER on stderr" "$(cat "$T_TMP/stderr")" "FEHLER:"
assert_eq "unknown command: creates nothing" "0" "$(ls -A "$T_OUT" | wc -l | tr -d ' ')"

# survey argument validation: interval >= 1 integer, duration >= 0 integer
check_bad_survey() { # name interval duration
  run_toolkit survey wlan0 "$2" "$3"
  assert_eq "survey $1: exit 2" "2" "$T_RC"
  assert_contains "survey $1: FEHLER on stderr" "$(cat "$T_TMP/stderr")" "FEHLER:"
  assert_eq "survey $1: creates nothing" "0" "$(ls -A "$T_OUT" | wc -l | tr -d ' ')"
}
check_bad_survey "interval 0" 0 1
check_bad_survey "interval 0.5" 0.5 1
check_bad_survey "interval abc" abc 1
assert_contains "bad interval is named" "$(cat "$T_TMP/stderr")" "interval"
check_bad_survey "duration -1" 1 -1
check_bad_survey "duration x" 1 x
assert_contains "bad duration is named" "$(cat "$T_TMP/stderr")" "duration_seconds"

run_toolkit survey wlan0 1 1
assert_eq "survey wlan0 1 1: exit 0" "0" "$T_RC"
assert_eq "survey wlan0 1 1: one run dir" "1" "$(count_rundirs)"
# I1: leading zeros are normalised (decimal), over-long numbers rejected
run_toolkit survey wlan0 08 1
assert_eq "survey interval 08: exit 0" "0" "$T_RC"
find_rundir
rows="$(tail -n +2 "$T_RUNDIR/roaming_survey.csv" 2>/dev/null | wc -l | tr -d ' ')"
[ "$rows" -ge 1 ] && ok "survey interval 08: >= 1 data row" || bad "survey interval 08: >= 1 data row" "rows=$rows"
assert_not_contains "survey interval 08: no Illegal number" "$(cat "$T_TMP/stderr")" "Illegal number"
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit survey wlan0 1 001
assert_eq "survey duration 001: exit 0" "0" "$T_RC"
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit survey wlan0 1 08
assert_eq "survey duration 08: exit 0" "0" "$T_RC"
find_rundir
rows="$(tail -n +2 "$T_RUNDIR/roaming_survey.csv" 2>/dev/null | wc -l | tr -d ' ')"
[ "$rows" -ge 1 ] && ok "survey duration 08: >= 1 data row" || bad "survey duration 08: >= 1 data row" "rows=$rows"
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
check_bad_survey "interval 10 digits" 1234567890 1
check_bad_survey "duration 10 digits" 1 1234567890
check_bad_survey "interval 00" 00 1

# M3: package only accepts igel_aruba_toolkit_* directories
mkdir -p "$T_TMP/other"; echo x > "$T_TMP/other/f.txt"
run_toolkit package "$T_TMP/other"
assert_eq "package foreign dir: exit 2" "2" "$T_RC"
assert_contains "package foreign dir: FEHLER" "$(cat "$T_TMP/stderr")" "FEHLER:"
assert_eq "package foreign dir: nothing written" "f.txt" "$(ls "$T_TMP/other")"

# M5: run dir not accessible to group/other
run_toolkit survey wlan0 1 1
find_rundir
perm="$(ls -ld "$T_RUNDIR" | cut -c5-10)"
assert_eq "run dir has no group/other bits" "------" "$perm"
arch="$(tail -n 1 "$T_TMP/stdout")"
perm="$(ls -l "$arch" | cut -c5-10)"
assert_eq "archive has no group/other bits" "------" "$perm"
finish
