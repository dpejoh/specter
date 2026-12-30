# shellcheck shell=sh
# Enabled backends only: teesim → Tricky Store / Tricky Store OSS → OMK.
#
# Keystore manager contract (set by detect_keystore_manager):
#   KSM              backend id: teesim | trickystore | omk | none
#   KSM_NAME         display name from the module's module.prop
#   KSM_DIR          the backend's data directory
#   KSM_KEYBOX       keybox file
#   KSM_TARGETS      target/app list file
#   KSM_CONFIG       main config file: security patch level lives here; for
#                    toml also the trust fields, for json also the profiles
#   KSM_FORMAT       file format of targets/config: txt | ini | json | toml
#   KSM_PER_APP_MODES  1 when per-app !/? suffixes are meaningful (txt/ini)
#
# Feature scripts and the WebUI consume only this contract; nothing outside
# this file (plus the per-format helpers) knows backend-specific paths.

_ksm_auto_pick() {
  if module_enabled teesim >/dev/null; then
    printf '%s\n' teesim
  elif module_enabled tricky_store >/dev/null; then
    printf '%s\n' trickystore
  elif module_enabled "${OMK_MODULE##*/}" >/dev/null; then
    printf '%s\n' omk
  fi
}

ksm_enforce_singleton() {
  _kes_w=""
  case "$(cfg_get keystore_manager auto 2>/dev/null)" in
    teesim) module_enabled teesim >/dev/null && _kes_w=teesim ;;
    trickystore) module_enabled tricky_store >/dev/null && _kes_w=trickystore ;;
    omk) module_enabled "${OMK_MODULE##*/}" >/dev/null && _kes_w=omk ;;
  esac
  [ -n "$_kes_w" ] || _kes_w=$(_ksm_auto_pick)
  [ -n "$_kes_w" ] || { unset _kes_w; return 0; }

  if [ "$_kes_w" != teesim ] && module_enabled teesim >/dev/null; then
    module_disable teesim
    printf '%s\n' teesim
    log_i "KSM" "Disabled teesim (keystore conflict; using $_kes_w)"
  fi
  if [ "$_kes_w" != trickystore ] && module_enabled tricky_store >/dev/null; then
    module_disable tricky_store
    printf '%s\n' tricky_store
    log_i "KSM" "Disabled tricky_store (keystore conflict; using $_kes_w)"
  fi
  if [ "$_kes_w" != omk ] && module_enabled "${OMK_MODULE##*/}" >/dev/null; then
    module_disable "${OMK_MODULE##*/}"
    printf '%s\n' "${OMK_MODULE##*/}"
    log_i "KSM" "Disabled ${OMK_MODULE##*/} (keystore conflict; using $_kes_w)"
  fi
  unset _kes_w
}

detect_keystore_manager() {
  _dkm_override=$(cfg_get keystore_manager auto 2>/dev/null)
  case "$_dkm_override" in
    trickystore|teesim|omk) KSM=$_dkm_override ;;
    *)
      KSM=$(_ksm_auto_pick)
      [ -n "$KSM" ] || KSM=none
      ;;
  esac

  case "$KSM" in
    trickystore)
      KSM_NAME=$(_ts_prop)
      [ -n "$KSM_NAME" ] || KSM_NAME="Tricky Store"
      KSM_DIR="$TRICKY_DIR"
      KSM_KEYBOX="$TARGET_FILE"
      KSM_TARGETS="$TARGET_TXT"
      KSM_CONFIG="$SECURITY_PATCH_FILE"
      KSM_FORMAT="txt"
      # Some Tricky Store versions migrate legacy configuration to INI.
      # Select the backend from the configuration file present on disk.
      if [ -f "$TRICKY_CONFIG" ]; then
        KSM_TARGETS="$TRICKY_CONFIG"
        KSM_CONFIG="$TRICKY_CONFIG"
        KSM_FORMAT="ini"
      fi
      KSM_PER_APP_MODES=1
      ;;
    teesim)
      KSM_NAME=$(_teesim_prop)
      [ -n "$KSM_NAME" ] || KSM_NAME="TEESimulator"
      KSM_DIR="$TEESIM_DIR"
      KSM_KEYBOX="$TEESIM_KEYBOX"
      KSM_TARGETS="$TEESIM_CONFIG"
      KSM_CONFIG="$TEESIM_CONFIG"
      KSM_FORMAT="json"
      KSM_PER_APP_MODES=0
      ;;
    omk)
      KSM_NAME="OhMyKeymint"
      KSM_DIR="$OMK_DIR"
      KSM_KEYBOX="$OMK_KEYBOX"
      KSM_TARGETS="$OMK_INJECTOR"
      KSM_CONFIG="$OMK_CONFIG"
      KSM_FORMAT="toml"
      KSM_PER_APP_MODES=0
      ;;
    *)
      KSM_NAME=""
      KSM_DIR=""
      KSM_KEYBOX=""
      KSM_TARGETS=""
      KSM_CONFIG=""
      KSM_FORMAT=""
      KSM_PER_APP_MODES=0
      ;;
  esac

  export KSM KSM_NAME KSM_DIR KSM_KEYBOX KSM_TARGETS KSM_CONFIG KSM_FORMAT KSM_PER_APP_MODES
  unset _dkm_override
}

ksm_available() {
  [ "$KSM" != "none" ] && [ -n "$KSM_DIR" ] && [ -d "$KSM_DIR" ] || return 1
  [ "$KSM_FORMAT" != "ini" ] || [ -f "$KSM_CONFIG" ]
}

# Explicit Tools for injector; keymint also auto-touches on trust field saves.
ksm_reload() {
  [ "$KSM" = "omk" ] || return 0
  mkdir -p "$OMK_RESTART_DIR" 2>/dev/null || true
  touch "$OMK_RESTART_DIR/restart.keymint" 2>/dev/null
}

ksm_reload_injector() {
  [ "$KSM" = "omk" ] || return 0
  mkdir -p "$OMK_RESTART_DIR" 2>/dev/null || true
  touch "$OMK_RESTART_DIR/restart.injector" 2>/dev/null
}

_ksm_inplace_from() {
  _kif_src="$1" _kif_dst="$2"
  [ -f "$_kif_dst" ] || { unset _kif_src _kif_dst; return 1; }
  cat "$_kif_src" > "$_kif_dst" || { unset _kif_src _kif_dst; return 1; }
  unset _kif_src _kif_dst
}

_ksm_filter_pkgs() {
  awk '
    {
      sub(/\r$/, "", $0)
      if ($0 == "") next
      base = $0
      sub(/[!?]$/, "", base)
      if (base !~ /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)*$/) next
      print
    }
  '
}

# One awk pass per file: parsing the target list line-by-line in shell spawns
# a subshell + grep per entry, which costs tens of seconds on Android.
ksm_read_targets() {
  case "$KSM_FORMAT" in
    ini)
      # _ini_read_targets already emits validated [target] entries.
      _ini_read_targets "$KSM_TARGETS" | awk '{ sub(/[!?]$/, ""); if ($0 != "") print }'
      ;;
    json)
      _teesim_read_apps "$KSM_TARGETS" | _ksm_filter_pkgs
      ;;
    toml)
      [ -f "$KSM_TARGETS" ] || return 0
      _toml_read_scoop "$KSM_TARGETS" | _ksm_filter_pkgs
      ;;
    *)
      [ -f "$KSM_TARGETS" ] || return 0
      awk '
        {
          sub(/\r$/, "", $0)
          if ($0 == "" || $0 ~ /^\[/) next
          base = $0
          sub(/[!?]$/, "", base)
          if (base !~ /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)*$/) next
          print base
        }
      ' "$KSM_TARGETS"
      ;;
  esac
}

ksm_read_targets_raw() {
  case "$KSM_FORMAT" in
    ini) _ini_read_targets "$KSM_TARGETS" ;;
    # UI-facing list: package names only — uid:/pkg@user tokens are the
    # TEESimulator WebUI's concern and are preserved on commit regardless.
    json) _teesim_read_apps "$KSM_TARGETS" default | _ksm_filter_pkgs ;;
    toml) ksm_read_targets ;;
    *)
      [ -f "$KSM_TARGETS" ] || return 0
      awk '
        {
          sub(/\r$/, "", $0)
          if ($0 == "") next
          if ($0 ~ /^\[/) { print; next }
          base = $0
          sub(/[!?]$/, "", base)
          if (base !~ /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)*$/) next
          print
        }
      ' "$KSM_TARGETS"
      ;;
  esac
}

ksm_lock_targets() {
  mkdir -p "$SPECTER_DIR/.lock" || return 1
  _klt="$SPECTER_DIR/.lock/targets"
  _klt_n=0
  while ! ln -s "$$" "$_klt" 2>/dev/null; do
    _klt_pid=$(readlink "$_klt" 2>/dev/null || true)
    if [ -n "$_klt_pid" ] && [ -d "/proc/$_klt_pid" ]; then
      _klt_cmd=""
      # shellcheck disable=SC2002
      [ -f "/proc/$_klt_pid/cmdline" ] &&
        _klt_cmd=$(cat "/proc/$_klt_pid/cmdline" 2>/dev/null | tr '\0' ' ' || echo "")
      case "$_klt_cmd" in
        *target.sh*) ;;
        *)
          rm -rf "$_klt"
          continue
          ;;
      esac
      _klt_n=$((_klt_n + 1))
      [ "$_klt_n" -ge 15 ] && {
        log_w "KSM" "timed out waiting for target lock (pid $_klt_pid)"
        unset _klt _klt_n _klt_pid _klt_cmd
        return 1
      }
      sleep 1
      continue
    fi
    rm -rf "$_klt"
  done
  unset _klt _klt_n _klt_pid _klt_cmd
}

ksm_commit_targets() {
  _kct_src="$1"
  case "$KSM_FORMAT" in
    ini)
      _ini_write_targets "$KSM_TARGETS" "$_kct_src" || {
        unset _kct_src
        return 1
      }
      ;;
    json)
      _teesim_commit_apps "$KSM_TARGETS" "$_kct_src" || {
        unset _kct_src
        return 1
      }
      ;;
    toml)
      _kct_tmp="${KSM_TARGETS}.pkgs.$$"
      awk '
        {
          sub(/\r$/, "", $0)
          if ($0 == "" || $0 ~ /^\[/) next
          sub(/[!?]$/, "", $0)
          if ($0 != "") print
        }
      ' "$_kct_src" > "$_kct_tmp"
      _toml_write_scoop "$KSM_TARGETS" < "$_kct_tmp" || {
        rm -f "$_kct_tmp"
        unset _kct_tmp _kct_src
        return 1
      }
      rm -f "$_kct_tmp"
      unset _kct_tmp
      ;;
    *)
      rm -f "${KSM_TARGETS}.bak"
      [ -f "$KSM_TARGETS" ] && cp "$KSM_TARGETS" "${KSM_TARGETS}.bak"
      mv -f "$_kct_src" "$KSM_TARGETS"
      ;;
  esac
  unset _kct_src
}

# Commit a desired flat package list (one per line, optional !/? suffix) while
# preserving configuration the flat list cannot express:
#  - txt: [name.xml] keybox scoping sections and their member packages
#  - json: non-default TEESimulator profiles (only the default profile's apps
#    are managed; ksm_read_targets_raw already returns default-only)
#  - toml: no sections, same as ksm_commit_targets
ksm_commit_targets_merge() {
  _kcm_src="$1"
  case "$KSM_FORMAT" in
    ini) _ini_write_targets "$KSM_TARGETS" "$_kcm_src" || { unset _kcm_src; return 1; } ;;
    txt)
      if [ -f "$KSM_TARGETS" ]; then
        _ksm_txt_merge "$_kcm_src" || { unset _kcm_src; return 1; }
      else
        ksm_commit_targets "$_kcm_src" || { unset _kcm_src; return 1; }
      fi
      ;;
    json) _teesim_commit_apps "$KSM_TARGETS" "$_kcm_src" || { unset _kcm_src; return 1; } ;;
    toml) ksm_commit_targets "$_kcm_src" || { unset _kcm_src; return 1; } ;;
  esac
  unset _kcm_src
}

ksm_get_security_patch() {
  case "$KSM_FORMAT" in
    ini) _ini_get_boot_patch "$KSM_CONFIG" ;;
    json)
      _teesim_get_boot_patch "$KSM_CONFIG"
      ;;
    toml)
      [ -f "$KSM_CONFIG" ] || return 1
      grep -E '^[ ]*security_patch[ ]*=' "$KSM_CONFIG" 2>/dev/null | head -1 |
        sed 's/.*=[ ]*"\([^"]*\)".*/\1/'
      ;;
    *)
      [ -f "$KSM_CONFIG" ] || return 1
      _kgsp=$(awk '
        /^[[:space:]]*\[/ { exit }
        /^[[:space:]]*boot=/ { sub(/^[[:space:]]*boot=/,""); sub(/[[:space:]]*$/,""); if ($0 != "") { print; exit } }
      ' "$KSM_CONFIG") || _kgsp=""
      if [ -z "$_kgsp" ]; then
        _kgsp=$(awk '
          /^[[:space:]]*\[/ { exit }
          /^[[:space:]]*all=/ { sub(/^[[:space:]]*all=/,""); sub(/[[:space:]]*$/,""); if ($0 != "") { print; exit } }
        ' "$KSM_CONFIG") || _kgsp=""
      fi
      [ -n "$_kgsp" ] || { unset _kgsp; return 1; }
      printf '%s\n' "$_kgsp"
      unset _kgsp
      ;;
  esac
}

# Keep the device's real vendor patch when it is within 12 months of the
# target patch; fall back to the target patch on older vendor partitions
# because Android 13+ Strong Integrity rejects patch levels >= 1 year old.
_ksm_resolve_vendor_patch() {
  _krv_target="$1"
  case "$_krv_target" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *)
      printf '%s\n' "$_krv_target"
      unset _krv_target
      return 0
      ;;
  esac
  _krv_vendor=$(getprop ro.vendor.build.security_patch 2>/dev/null || echo "")
  if [ -z "$_krv_vendor" ] && [ -f /vendor/build.prop ]; then
    _krv_vendor=$(sed -n 's/^ro.vendor.build.security_patch=//p' /vendor/build.prop 2>/dev/null |
      head -1 | tr -d '[:space:]') || _krv_vendor=""
  fi
  case "$_krv_vendor" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9])
      _krv_ty=${_krv_target%%-*}
      _krv_tm=${_krv_target#*-}
      _krv_tm=${_krv_tm%%-*}
      _krv_vy=${_krv_vendor%%-*}
      _krv_vm=${_krv_vendor#*-}
      _krv_vm=${_krv_vm%%-*}
      _krv_age=$(( (_krv_ty - _krv_vy) * 12 + (${_krv_tm#0} - ${_krv_vm#0}) ))
      [ "$_krv_age" -ge 12 ] && _krv_vendor="$_krv_target"
      ;;
    *) _krv_vendor="$_krv_target" ;;
  esac
  printf '%s\n' "$_krv_vendor"
  unset _krv_target _krv_vendor _krv_ty _krv_tm _krv_vy _krv_vm _krv_age
}

_ksm_write_txt_patch() {
  _kwtp_file="$1" _kwtp_date="$2" _kwtp_vendor="$3"
  _kwtp_yyyymm=$(printf '%s' "$_kwtp_date" | cut -d'-' -f1-2 | tr -d '-')
  _kwtp_tmp="${_kwtp_file}.new.$$"
  {
    printf 'system=%s\nboot=%s\nvendor=%s\n' "$_kwtp_yyyymm" "$_kwtp_date" "$_kwtp_vendor"
    if [ -f "$_kwtp_file" ]; then
      # Keep per-package [pkg] sections and their contents untouched.
      awk '/^[[:space:]]*\[/ { emit = 1 } emit { print }' "$_kwtp_file"
    fi
  } > "$_kwtp_tmp"
  if [ -f "$_kwtp_file" ]; then
    _ksm_inplace_from "$_kwtp_tmp" "$_kwtp_file" || {
      rm -f "$_kwtp_tmp"
      unset _kwtp_file _kwtp_date _kwtp_vendor _kwtp_yyyymm _kwtp_tmp
      return 1
    }
    rm -f "$_kwtp_tmp"
  else
    mv -f "$_kwtp_tmp" "$_kwtp_file" || {
      rm -f "$_kwtp_tmp"
      unset _kwtp_file _kwtp_date _kwtp_vendor _kwtp_yyyymm _kwtp_tmp
      return 1
    }
  fi
  unset _kwtp_file _kwtp_date _kwtp_vendor _kwtp_yyyymm _kwtp_tmp
}

ksm_set_security_patch() {
  _ksp_date="$1"
  case "$KSM_FORMAT" in
    ini)
      _ini_set_patch "$KSM_CONFIG" "$_ksp_date" || {
        unset _ksp_date
        return 1
      }
      # Some backends (e.g. TEESimulator-RS) keep a security_patch.txt alongside
      # config.ini and still honour it; sync it when present so stale entries
      # cannot override config.ini.
      if [ -n "${SECURITY_PATCH_FILE:-}" ] && [ -f "$SECURITY_PATCH_FILE" ]; then
        _ksp_vendor=$(_ksm_resolve_vendor_patch "$_ksp_date")
        _ksm_write_txt_patch "$SECURITY_PATCH_FILE" "$_ksp_date" "$_ksp_vendor" || {
          unset _ksp_date _ksp_vendor
          return 1
        }
        unset _ksp_vendor
      fi
      ;;
    json)
      _teesim_set_patch "$KSM_CONFIG" "$_ksp_date" || {
        unset _ksp_date
        return 1
      }
      ;;
    toml)
      _ksm_wait_file "$KSM_CONFIG" 10 || {
        log_w "KSM" "OMK config.toml not available yet, skip security patch"
        unset _ksp_date
        return 1
      }
      _toml_set_trust_key "$KSM_CONFIG" "security_patch" "\"$_ksp_date\"" || {
        unset _ksp_date
        return 1
      }
      ;;
    *)
      _ksp_vendor=$(_ksm_resolve_vendor_patch "$_ksp_date")
      _ksm_write_txt_patch "$KSM_CONFIG" "$_ksp_date" "$_ksp_vendor" || {
        unset _ksp_date _ksp_vendor
        return 1
      }
      unset _ksp_vendor
      ;;
  esac
  unset _ksp_date
}

ksm_get_mode() {
  case "$KSM_FORMAT" in
    json) _teesim_get_mode "$KSM_TARGETS" ;;
    *) printf '' ;;
  esac
}

ksm_set_mode() {
  case "$KSM_FORMAT" in
    json) _teesim_set_mode "$KSM_TARGETS" "$1" ;;
    *) return 1 ;;
  esac
}

ksm_get_trust_field() {
  _kgt_key="$1"
  case "$KSM_FORMAT" in
    toml) _toml_get_trust_key "$KSM_CONFIG" "$_kgt_key" ;;
    *) printf '' ;;
  esac
  unset _kgt_key
}

ksm_set_trust_field() {
  _kst_key="$1" _kst_val="$2"
  case "$KSM_FORMAT" in
    toml)
      _ksm_wait_file "$KSM_CONFIG" 10 || {
        log_w "KSM" "OMK config.toml not available yet, skip trust field"
        unset _kst_key _kst_val
        return 1
      }
      case "$_kst_key" in
        os_version)
          case "$_kst_val" in auto) _kst_val='"auto"' ;; esac
          _toml_set_trust_key "$KSM_CONFIG" "os_version" "$_kst_val" || {
            unset _kst_key _kst_val
            return 1
          }
          ;;
        vb_key|vb_hash)
          _toml_set_trust_key "$KSM_CONFIG" "$_kst_key" "\"$_kst_val\"" || {
            unset _kst_key _kst_val
            return 1
          }
          ;;
        *)
          unset _kst_key _kst_val
          return 1
          ;;
      esac
      ksm_reload
      ;;
    *) unset _kst_key _kst_val; return 1 ;;
  esac
  unset _kst_key _kst_val
}

# MODE "copy" keeps SRC; default "move" consumes it.
ksm_install_keybox() {
  _kik_src="$1" _kik_mode="${2:-move}"
  case "$KSM" in
    omk)
      _ksm_inplace_from "$_kik_src" "$KSM_KEYBOX" || {
        unset _kik_src _kik_mode
        return 1
      }
      [ "$_kik_mode" = "copy" ] || rm -f "$_kik_src"
      ;;
    teesim)
      mkdir -p "$TEESIM_DIR" 2>/dev/null
      if [ "$_kik_mode" = "copy" ]; then
        cp "$_kik_src" "$KSM_KEYBOX" || { unset _kik_src _kik_mode; return 1; }
      else
        mv "$_kik_src" "$KSM_KEYBOX" || { unset _kik_src _kik_mode; return 1; }
      fi
      _teesim_ensure_keybox_field "$TEESIM_CONFIG" || {
        unset _kik_src _kik_mode
        return 1
      }
      ;;
    *)
      mkdir -p "$(dirname "$KSM_KEYBOX")" 2>/dev/null
      if [ "$_kik_mode" = "copy" ]; then
        cp "$_kik_src" "$KSM_KEYBOX" || { unset _kik_src _kik_mode; return 1; }
      else
        mv "$_kik_src" "$KSM_KEYBOX" || { unset _kik_src _kik_mode; return 1; }
      fi
      ;;
  esac
  unset _kik_src _kik_mode
}

