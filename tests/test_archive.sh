# Archive creation/verification and `package <run_dir>`.
. "$(dirname "$0")/lib.sh"
setup_env

# --- survey archive: last stdout line is a valid archive
run_toolkit survey wlan0 1 1
assert_eq "survey: exit 0" "0" "$T_RC"
find_rundir
arch="$(tail -n 1 "$T_TMP/stdout")"
if [ -f "$arch" ]; then ok "last stdout line is an existing archive"; else bad "last stdout line is an existing archive" "line='$arch'"; fi
assert_eq "archive sits next to run dir" "$T_RUNDIR" "${arch%.*}"
rname="$(basename "$T_RUNDIR")"
listing="$(archive_listing "$arch" 2>/dev/null)"
assert_contains "archive lists <run>/roaming_survey.csv" "$listing" "$rname/roaming_survey.csv"
assert_eq "archive has no absolute/tmp prefix" "0" "$(printf '%s\n' "$listing" | grep -c -v "^$rname/")"
lines="$(archive_member "$arch" "$rname/roaming_survey.csv" 2>/dev/null | wc -l | tr -d ' ')"
[ "$lines" -ge 2 ] && ok "archived roaming_survey.csv has >= 2 lines" || bad "archived roaming_survey.csv has >= 2 lines" "lines=$lines"
assert_contains "archive contains README.txt" "$listing" "$rname/README.txt"

# --- package <run_dir>
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
mkdir -p "$T_TMP/igel_aruba_toolkit_empty" "$T_TMP/igel_aruba_toolkit_existing"
echo "a;b" > "$T_TMP/igel_aruba_toolkit_existing/roaming_survey.csv"
run_toolkit package "$T_TMP/igel_aruba_toolkit_existing"
assert_eq "package DIR: exit 0" "0" "$T_RC"
parch="$(tail -n 1 "$T_TMP/stdout")"
if [ -f "$parch" ]; then ok "package DIR: archive printed and exists"; else bad "package DIR: archive printed and exists" "line='$parch'"; fi
plist="$(archive_listing "$parch" 2>/dev/null)"
assert_contains "package DIR: contains csv" "$plist" "igel_aruba_toolkit_existing/roaming_survey.csv"
assert_contains "package DIR: README written into dir" "$(ls "$T_TMP/igel_aruba_toolkit_existing")" "README.txt"
assert_eq "package DIR: creates no run dir" "0" "$(count_rundirs)"

run_toolkit package
assert_eq "package without arg: exit 2" "2" "$T_RC"
assert_contains "package without arg: FEHLER" "$(cat "$T_TMP/stderr")" "FEHLER:"
run_toolkit package "$T_TMP/does-not-exist"
assert_eq "package missing dir: exit 2" "2" "$T_RC"
assert_contains "package missing dir: FEHLER" "$(cat "$T_TMP/stderr")" "FEHLER:"
assert_eq "package missing dir: nothing created" "0" "$(ls "$T_TMP" | grep -c 'does-not-exist')"
run_toolkit package "$T_TMP/igel_aruba_toolkit_empty"
assert_eq "package empty dir: exit 2" "2" "$T_RC"
assert_contains "package empty dir: FEHLER" "$(cat "$T_TMP/stderr")" "FEHLER:"
assert_eq "package empty dir: no archive, no README" "0" "$(ls -A "$T_TMP/igel_aruba_toolkit_empty" | wc -l | tr -d ' ')"
assert_eq "package empty dir: no archive file" "0" "$(ls "$T_TMP" | grep -c 'igel_aruba_toolkit_empty\.')"

# --- failing zip and tar: visible failure
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
mkdir -p "$T_TMP/failbin"
printf '#!/bin/sh\nexit 1\n' > "$T_TMP/failbin/zip"; cp "$T_TMP/failbin/zip" "$T_TMP/failbin/tar"
chmod +x "$T_TMP/failbin/zip" "$T_TMP/failbin/tar"
OLDPATH="$PATH"; PATH="$T_TMP/failbin:$PATH"
run_toolkit survey wlan0 1 1
PATH="$OLDPATH"
assert_eq "failing zip+tar: exit 1" "1" "$T_RC"
assert_contains "failing zip+tar: FEHLER: Archiv on stderr" "$(cat "$T_TMP/stderr")" "FEHLER: Archiv"
assert_not_contains "failing zip+tar: no archive path printed" "$(tail -n 1 "$T_TMP/stdout")" ".zip"
assert_not_contains "failing zip+tar: no tar.gz path printed" "$(tail -n 1 "$T_TMP/stdout")" ".tar.gz"

# --- failing zip only: falls back to tar
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
rm -f "$T_TMP/failbin/tar"
PATH="$T_TMP/failbin:$PATH"
run_toolkit survey wlan0 1 1
PATH="$OLDPATH"
assert_eq "failing zip: exit 0 via tar fallback" "0" "$T_RC"
assert_contains "failing zip: tar.gz printed" "$(tail -n 1 "$T_TMP/stdout")" ".tar.gz"

# --- I2: package rebuilds the archive; deleted files vanish from it
rm -rf "$T_OUT"; mkdir -p "$T_OUT"
run_toolkit survey wlan0 1 1
find_rundir
rname="$(basename "$T_RUNDIR")"
rm -f "$T_RUNDIR/live_history.log"
run_toolkit package "$T_RUNDIR"
assert_eq "repackage: exit 0" "0" "$T_RC"
parch="$(tail -n 1 "$T_TMP/stdout")"
plist="$(archive_listing "$parch" 2>/dev/null)"
assert_not_contains "repackage: deleted file not in archive" "$plist" "live_history.log"
assert_contains "repackage: remaining file in archive" "$plist" "$rname/roaming_survey.csv"
assert_eq "repackage: no temp files left" "0" "$(ls -A "$T_OUT" | grep -c 'tmp')"

# --- I2: failing zip+tar keep a pre-existing archive unchanged
echo "OLDARCHIVE" > "$T_RUNDIR.zip"
PATH="$T_TMP/failbin:$PATH"
printf '#!/bin/sh\nexit 1\n' > "$T_TMP/failbin/tar"; chmod +x "$T_TMP/failbin/tar"
run_toolkit package "$T_RUNDIR"
PATH="$OLDPATH"
assert_eq "failing zip+tar package: exit 1" "1" "$T_RC"
assert_eq "pre-existing archive unchanged" "OLDARCHIVE" "$(cat "$T_RUNDIR.zip")"
assert_eq "failing package: no temp files left" "0" "$(ls -A "$T_OUT" | grep -c 'tmp')"
finish
