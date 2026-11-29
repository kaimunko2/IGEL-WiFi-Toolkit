# The original v7 script must stay untouched.
. "$(dirname "$0")/lib.sh"
sum="$(sha256sum "$T_ROOT/igel_aruba_toolkit_v7.sh" | awk '{print $1}')"
assert_eq "original v7 sha256 unchanged" "ceb48bc4d63369cf16b4caff302e1aa8200e30d6bac441bc5f9d81c149766dfb" "$sum"
finish
