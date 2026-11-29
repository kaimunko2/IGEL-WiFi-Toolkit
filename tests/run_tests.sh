#!/bin/sh
# Runs every tests/test_*.sh under each available shell.
# Usage: sh tests/run_tests.sh
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
total_pass=0; total_fail=0; shells=""
command -v dash >/dev/null 2>&1 && shells="dash"
command -v busybox >/dev/null 2>&1 && shells="$shells|busybox sh"
[ -z "$shells" ] && shells="sh"
echo "$shells" | tr '|' '\n' | while IFS= read -r shell; do
  [ -n "$shell" ] || continue
  echo "== Shell: $shell"
  for t in "$here"/test_*.sh; do
    [ -f "$t" ] || continue
    echo "-- $(basename "$t")"
    TEST_SHELL="$shell" $shell "$t" > "$tmp/out" 2>&1
    rc=$?
    cat "$tmp/out"
    p="$(grep -c '^PASS: ' "$tmp/out")"; f="$(grep -c '^FAIL: ' "$tmp/out")"
    [ "$rc" -ne 0 ] && [ "$f" -eq 0 ] && { echo "FAIL: $(basename "$t") exited with $rc"; f=1; }
    echo "$p $f" >> "$tmp/counts"
  done
done
p=0; f=0
if [ -f "$tmp/counts" ]; then
  while read -r cp cf; do p=$((p + cp)); f=$((f + cf)); done < "$tmp/counts"
fi
echo "== Summary: $p passed, $f failed"
[ "$f" -eq 0 ] && [ "$p" -gt 0 ]
