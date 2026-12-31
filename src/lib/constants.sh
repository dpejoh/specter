# shellcheck shell=ksh disable=SC2034

# -- URL definitions --
KEYBOX_URL="https://rawbin.dpejoh.com/key"
KEYBOX_URL_FALLBACK="https://rawbin.dpejoh.workers.dev/key"
ATTESTATION_URL="https://rawbin.dpejoh.com/clips/attestation"
CATALOG_URL="https://rawbin.dpejoh.com/catalog"
CATALOG_URL_FALLBACK="https://rawbin.dpejoh.workers.dev/catalog"
GOOGLE_REVOCATION_URL="https://android.googleapis.com/attestation/status?encrypted=0"
FALLBACK_KEYBOXES="Yuri/8"
KEYBOX_XML_MAX_BYTES=10240
# Allow base64 overhead and line wrapping before enforcing the decoded limit.
KEYBOX_DOWNLOAD_MAX_BYTES=16384
KEYBOX_CATALOG_MAX_BYTES=122880
KEYBOX_REVOCATION_MAX_BYTES=4194304

# -- Paths (defaults, overridable by env) --
: "${MODULES_BASE:=/data/adb/modules}"
: "${SPECTER_DIR:=/data/adb/specter}"
: "${CONFIG_DIR:=$SPECTER_DIR/config}"
: "${TRICKY_DIR:=/data/adb/tricky_store}"
# PIF module id: Fork renamed from playintegrityfix to playintegrityfork.
# Prefer the Fork id when present, else the legacy id.
pif_module_id() {
  for _pmi in playintegrityfork playintegrityfix; do
    if [ -f "$MODULES_BASE/$_pmi/module.prop" ] || [ -f "${MODULES_BASE}_update/$_pmi/module.prop" ]; then
      printf '%s\n' "$_pmi"; unset _pmi; return 0
    fi
  done
  unset _pmi
  printf '%s\n' playintegrityfix
}
: "${PIF_DIR:=$MODULES_BASE/$(pif_module_id)}"
: "${ZYNEXT_DIR:=$MODULES_BASE/zygisksu}"
: "${TARGET_FILE:=$TRICKY_DIR/keybox.xml}"
: "${BACKUP_FILE:=$SPECTER_DIR/backup/keybox.xml.bak}"
: "${TARGET_TXT:=$TRICKY_DIR/target.txt}"
: "${TRICKY_CONFIG:=$TRICKY_DIR/config.ini}"
: "${SECURITY_PATCH_FILE:=$TRICKY_DIR/security_patch.txt}"
: "${GMS_PROPS_FILE:=/data/system/gms_certified_props.json}"
: "${BACKUP_DIR:=$SPECTER_DIR/backup}"

pif_prop_for_module() {
  case "$1" in
    *Fork*) printf '%s\n' "${PIF_DIR:-$MODULES_BASE/$(pif_module_id)}/custom.pif.prop" ;;
    *) printf '%s\n' "/data/adb/pif.prop" ;;
  esac
}

pif_prop_candidates() {
  _ppc_own=""
  if [ -f "$PIF_DIR/module.prop" ]; then
    _ppc_name=$(grep '^name=' "$PIF_DIR/module.prop" 2>/dev/null | cut -d= -f2-)
    if [ -n "$_ppc_name" ]; then
      _ppc_own=$(pif_prop_for_module "$_ppc_name")
    fi
    unset _ppc_name
  fi
  if [ -n "$_ppc_own" ]; then
    printf '%s\n' "$_ppc_own"
  fi
  for _ppc_p in \
    "/data/adb/pif.prop" \
    "$PIF_DIR/custom.pif.prop" \
    "$PIF_DIR/pif.prop" \
    "/data/adb/pif.json" \
    "$PIF_DIR/pif.json" \
    "$PIF_DIR/autopif.json" \
    "$PIF_DIR/custom.pif.json"; do
    if [ "$_ppc_p" != "$_ppc_own" ]; then
      printf '%s\n' "$_ppc_p"
    fi
  done
  unset _ppc_own _ppc_p
}

# -- OhMyKeymint (OMK) paths (defaults, overridable by env) --
: "${OMK_MODULE:=$MODULES_BASE/oh_my_keymint}"
: "${OMK_DIR:=/data/misc/keystore/omk}"
: "${OMK_KEYBOX:=$OMK_DIR/keybox.xml}"
: "${OMK_INJECTOR:=$OMK_DIR/injector.toml}"
: "${OMK_CONFIG:=$OMK_DIR/config.toml}"
: "${OMK_RESTART_DIR:=/data/adb/omk}"

# -- JingMatrix TEESimulator (id=teesim); RS still uses TRICKY_DIR --
: "${TEESIM_DIR:=/data/adb/teesim}"
: "${TEESIM_CONFIG:=$TEESIM_DIR/config.json}"
: "${TEESIM_KEYBOX:=$TEESIM_DIR/keybox.xml}"

# -- HMA-OSS (service data dir is /data/misc/hide_my_applist<random>) --
: "${HMAOSS_BASE:=/data/misc}"
: "${HMAOSS_UID:=1000}"

# -- Package lists --
GMS_APPS="com.android.vending com.google.android.gsf com.google.android.gms com.google.android.contactkeys com.google.android.ims com.google.android.safetycore com.google.android.apps.walletnfcrel com.google.android.apps.nbu.paisa.user"
FIXED_TARGETS="$GMS_APPS"
GMS_KILL_LIST="$GMS_APPS com.google.android.gms.persistent com.google.android.gms.unstable com.google.android.rkpdapp com.android.chrome com.google.android.googlequicksearchbox"
TOOL_APPS="bin.mt.plus bin.mt.plus.canary com.omarea.vtools moe.shizuku.privileged.api com.estrongs.android.pop com.coolapk.market com.sevtinge.hyperceiler com.coderstory.toolkit"

# -- Decode substitution --
STD_ALPHABET="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
SHUFFLED_ALPHABET="1dgWnocayqxU3r6vA5lCIPYfHmkV08b4tz+KMsp2NQ9LRXihODwSj7BEFJ/ZuGTe"

decode_substitution() {
  tr "$SHUFFLED_ALPHABET" "$STD_ALPHABET" < "$1" > "$2"
}

# -- Config env --
cfg_get() {
  _cg_key="$1" _cg_default="$2"
  _cg_val=""
  if [ -f "$CONFIG_DIR/val/$_cg_key.val" ]; then
    IFS= read -r _cg_val < "$CONFIG_DIR/val/$_cg_key.val" || true
  fi
  printf '%s' "${_cg_val:-$_cg_default}"
  unset _cg_key _cg_default _cg_val
}

cfg_set() {
  mkdir -p "$CONFIG_DIR/val" 2>/dev/null
  printf '%s' "$2" > "$CONFIG_DIR/val/$1.val"
}

# gms_clear_data:0 — pm clear wipes Play purchase/login (biometric prompt on next open).
SPECTER_TOGGLE_DEFAULTS="
toggle_prop_handler:1 toggle_boot_state_props:1 toggle_bootmode_spoof:1
toggle_boot_hash:1
toggle_adb_disabler:0
toggle_adb_disabler_dev_options:1 toggle_adb_disabler_usb_debug:1
toggle_adb_disabler_oem_unlock:1
toggle_rom_fingerprint:1 toggle_custom_rom_props:0 toggle_pif_props:1
rom_fingerprint_pif:1
toggle_rom_fingerprint_names:0 toggle_rom_fingerprint_prefix:1
toggle_rom_fingerprint_build_type:1
toggle_action_gms:1 toggle_action_target:1
toggle_action_security_patch:0 toggle_action_pif:1 toggle_action_keybox:1
toggle_action_hma:0
toggle_action_force_target:0
toggle_action_force_hma:0
toggle_action_force_keybox:0
toggle_action_security_patch_device:1 toggle_action_security_patch_bulletin:1
toggle_action_security_patch_synthetic:1
toggle_action_gms_force_stop:1 toggle_action_gms_clear_data:0
toggle_auto_hma:0
toggle_auto_target:1 toggle_keybox_info:1 toggle_keybox_auto_replace:1 toggle_autopif:0
"

_apply_toggle_defaults() {
  _atd_force="${1:-}"
  for _tk_pair in $SPECTER_TOGGLE_DEFAULTS; do
    [ -n "$_tk_pair" ] || continue
    _key="${_tk_pair%%:*}"
    _def="${_tk_pair#*:}"
    if [ -n "$_atd_force" ] || [ ! -f "$CONFIG_DIR/val/$_key.val" ]; then
      cfg_set "$_key" "$_def"
    fi
  done
  unset _tk_pair _key _def _atd_force
}

# -- Utilities --
ensure_dir() { mkdir -p "$1" 2>/dev/null; }

_escape_json() {
  # mksh parameter expansion avoids one sed process per JSON field; on-device
  # process spawn is far more expensive than the substitution itself.
  _ej_val=$1
  _ej_val=${_ej_val//\\/\\\\}
  _ej_val=${_ej_val//\"/\\\"}
  printf '%s' "$_ej_val"
  unset _ej_val
}

version_ge() {
  _v_a="$1" _v_b="$2"
  _v_saved_ifs="$IFS"; IFS='.'; set -- $_v_a; _v_a1=${1:-0} _v_a2=${2:-0} _v_a3=${3:-0}
  set -- $_v_b; _v_b1=${1:-0} _v_b2=${2:-0} _v_b3=${3:-0}
  IFS="$_v_saved_ifs"
  [ "$_v_a1" -gt "$_v_b1" ] && unset _v_a _v_b _v_saved_ifs _v_a1 _v_a2 _v_a3 _v_b1 _v_b2 _v_b3 && return 0
  [ "$_v_a1" -lt "$_v_b1" ] && unset _v_a _v_b _v_saved_ifs _v_a1 _v_a2 _v_a3 _v_b1 _v_b2 _v_b3 && return 1
  [ "$_v_a2" -gt "$_v_b2" ] && unset _v_a _v_b _v_saved_ifs _v_a1 _v_a2 _v_a3 _v_b1 _v_b2 _v_b3 && return 0
  [ "$_v_a2" -lt "$_v_b2" ] && unset _v_a _v_b _v_saved_ifs _v_a1 _v_a2 _v_a3 _v_b1 _v_b2 _v_b3 && return 1
  [ "$_v_a3" -ge "$_v_b3" ] && unset _v_a _v_b _v_saved_ifs _v_a1 _v_a2 _v_a3 _v_b1 _v_b2 _v_b3 && return 0
  unset _v_a _v_b _v_saved_ifs _v_a1 _v_a2 _v_a3 _v_b1 _v_b2 _v_b3
  return 1
}

run_device_info() {
  for _rdi_root in "$@"; do
    [ -n "$_rdi_root" ] || continue
    [ -f "$_rdi_root/webroot/common/device-info.sh" ] && sh "$_rdi_root/webroot/common/device-info.sh" && return 0
  done
  return 1
}
