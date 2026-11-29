# SIGTERM (same handler as SIGINT) during an unlimited survey still archives.
. "$(dirname "$0")/lib.sh"
setup_env

$TEST_SHELL "$T_ROOT/igel_aruba_toolkit_v7.1.sh" survey wlan0 1 0 >"$T_TMP/stdout" 2>"$T_TMP/stderr" &
pid=$!

# wait (max 15 s) until the survey csv has >= 2 lines
n=0; lines=0
while [ "$n" -lt 150 ]; do
  f="$(find "$T_OUT" -name roaming_survey.csv 2>/dev/null | head -1)"
  [ -n "$f" ] && lines="$(wc -l < "$f" | tr -d ' ')"
  [ "$lines" -ge 2 ] && break
  sleep 0.1; n=$((n + 1))
done
[ "$lines" -ge 2 ] && ok "survey produced >= 2 csv lines before signal" || bad "survey produced >= 2 csv lines before signal" "lines=$lines"

kill -TERM "$pid" 2>/dev/null
wait "$pid"
rc=$?
assert_eq "SIGTERM: exit status 143" "143" "$rc"

arch="$(tail -n 1 "$T_TMP/stdout")"
if [ -f "$arch" ]; then ok "SIGTERM: archive path printed and exists"; else bad "SIGTERM: archive path printed and exists" "line='$arch'"; fi
listing="$(archive_listing "$arch" 2>/dev/null)"
assert_contains "SIGTERM: archive contains roaming_survey.csv" "$listing" "/roaming_survey.csv"
assert_not_contains "SIGTERM: no tmp_ entries in archive" "$listing" "tmp_"
find_rundir
assert_eq "SIGTERM: no tmp_ files in run dir" "0" "$(ls -A "$T_RUNDIR" | grep -c '^tmp_')"
finish
