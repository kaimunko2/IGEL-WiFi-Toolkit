# IGEL_TOOLKIT_OUTDIR is the parent of the run directory.
. "$(dirname "$0")/lib.sh"
setup_env
run_toolkit survey wlan0 1 1
dirs="$(find "$T_OUT" -maxdepth 1 -type d -name 'igel_aruba_toolkit_*' | wc -l | tr -d ' ')"
assert_eq "survey creates exactly one run dir in IGEL_TOOLKIT_OUTDIR" "1" "$dirs"
find_rundir
assert_eq "run dir is named igel_aruba_toolkit_<YYYYMMDD_HHMMSS>" "1" \
  "$(basename "$T_RUNDIR" | grep -c '^igel_aruba_toolkit_[0-9]\{8\}_[0-9]\{6\}$')"
finish
