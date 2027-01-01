#!/system/bin/sh
# Reads and edits the profiles in TEESimulator's config.json.
#   --get                     print config.json
#   --edit PROFILE JSON       change the fields given in JSON
#   --rename PROFILE NAME
#   --delete PROFILE
set -e
MODDIR=${0%/*}
. "$MODDIR/../lib/common.sh"
. "$MODDIR/../lib/constants.sh"

detect_keystore_manager
[ "$KSM" = "teesim" ] || die "teesim_profiles.sh requires JingMatrix TEESimulator (teesim)"

if [ "${1:-}" = --get ]; then
  if [ -s "$TEESIM_CONFIG" ]; then
    cat "$TEESIM_CONFIG"
  else
    cat "$MODULES_BASE/teesim/config.default.json"
  fi
  exit 0
fi

_conflict_claimed teesim_profiles && die "TEESimulator WebUI owns the profiles (Control → Conflict Resolution to change)"

case "$#:${1:-}" in
  3:--edit) _command=edit-profile ;;
  3:--rename) _command=rename-profile ;;
  2:--delete) _command=delete-profile ;;
  *) die "teesim_profiles.sh --get | --edit PROFILE JSON | --rename PROFILE NAME | --delete PROFILE" ;;
esac
shift
_teesim_edit "$TEESIM_CONFIG" "$_command" "$@" || exit 1
log_i "TEESIM" "Profile $1: $_command done"
