# Test helpers, sourced by tests/test_*.sh. POSIX sh only.
# Test files are started by tests/run_tests.sh with TEST_SHELL set to the
# shell under test (dash, busybox sh). Output lines: "PASS: name" / "FAIL: name".

T_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_SHELL="${TEST_SHELL:-sh}"
T_FAILS=0
T_TMP=""

# setup_env [fixture]: temp dir, mocks first in PATH, fixture selection.
setup_env() {
  T_TMP="$(mktemp -d)" || exit 1
  trap 'rm -rf "$T_TMP"' EXIT
  T_OUT="$T_TMP/out"; mkdir -p "$T_OUT"
  MOCK_FIXTURES="$T_ROOT/tests/fixtures/${1:-connected}"
  PATH="$T_ROOT/tests/mocks:$PATH"
  IGEL_TOOLKIT_OUTDIR="$T_OUT"
  export MOCK_FIXTURES PATH IGEL_TOOLKIT_OUTDIR
}

# run_toolkit args...: run the real script; stdout/stderr/exit code are kept
# in $T_TMP/stdout, $T_TMP/stderr and $T_RC.
run_toolkit() {
  (cd "$T_ROOT" && $TEST_SHELL ./igel_aruba_toolkit_v7.1.sh "$@") >"$T_TMP/stdout" 2>"$T_TMP/stderr"
  T_RC=$?
}

# find_rundir: sets T_RUNDIR to the single run directory inside $T_OUT (empty if none).
find_rundir() {
  T_RUNDIR="$(find "$T_OUT" -maxdepth 1 -type d -name 'igel_aruba_toolkit_*' | head -1)"
}

ok()  { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; [ -n "$2" ] && echo "      $2"; T_FAILS=$((T_FAILS + 1)); }

assert_eq() { # name expected actual
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected '$2' got '$3'"; fi
}
assert_contains() { # name haystack needle
  if printf '%s\n' "$2" | grep -F -q -- "$3"; then ok "$1"; else bad "$1" "missing '$3'"; fi
}
assert_not_contains() { # name haystack needle
  if printf '%s\n' "$2" | grep -F -q -- "$3"; then bad "$1" "unexpected '$3'"; else ok "$1"; fi
}

# finish: exit status of a test file.
finish() { [ "$T_FAILS" -eq 0 ]; exit $?; }

# count_rundirs: number of run directories inside $T_OUT.
count_rundirs() {
  find "$T_OUT" -maxdepth 1 -type d -name 'igel_aruba_toolkit_*' | wc -l | tr -d ' '
}

# archive_listing FILE: prints the member list of a .zip or .tar.gz archive.
archive_listing() {
  case "$1" in
    *.zip) unzip -Z1 "$1" ;;
    *) tar -tzf "$1" ;;
  esac
}

# archive_member FILE MEMBER: prints the content of one archive member.
archive_member() {
  case "$1" in
    *.zip) unzip -p "$1" "$2" ;;
    *) tar -xzOf "$1" "$2" ;;
  esac
}
