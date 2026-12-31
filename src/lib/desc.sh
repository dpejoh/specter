# shellcheck shell=sh
# Module description, compute and apply rich status line.
# Provides refresh_module_description() for boot-time and on-demand use.

_module_prop_valid() {
  [ -s "$1" ] || return 1
  grep -q '^id=' "$1" 2>/dev/null || return 1
  grep -q '^name=' "$1" 2>/dev/null || return 1
  grep -q '^version=' "$1" 2>/dev/null || return 1
}

_lock_module_prop() {
  mkdir -p "$SPECTER_DIR/.lock" 2>/dev/null || return 1
  _lmp="$SPECTER_DIR/.lock/module_prop"
  _lmp_n=0
  while ! ln -s "$$" "$_lmp" 2>/dev/null; do
    _lmp_pid=$(readlink "$_lmp" 2>/dev/null || true)
    if [ -n "$_lmp_pid" ] && [ -d "/proc/$_lmp_pid" ]; then
      _lmp_n=$((_lmp_n + 1))
      if [ "$_lmp_n" -ge 10 ]; then
        log_w "DESC" "timed out waiting for module.prop lock (pid $_lmp_pid)"
        unset _lmp _lmp_n _lmp_pid
        return 1
      fi
      sleep 1
      continue
    fi
    rm -rf "$_lmp"
  done
  unset _lmp _lmp_n _lmp_pid
  return 0
}

_unlock_module_prop() {
  rm -rf "$SPECTER_DIR/.lock/module_prop" 2>/dev/null || true
}

_write_module_prop_description() {
  _wmp_desc="$1"
  _wmp_prop="$MODDIR/module.prop"
  _wmp_bak="$MODDIR/module.prop.bak"

  _lock_module_prop || {
    unset _wmp_desc _wmp_prop _wmp_bak
    return 1
  }

  _wmp_src=""
  if _module_prop_valid "$_wmp_prop"; then
    _wmp_src="$_wmp_prop"
  elif _module_prop_valid "$_wmp_bak"; then
    log_w "DESC" "module.prop missing or corrupt; restoring from module.prop.bak"
    _wmp_src="$_wmp_bak"
  else
    log_w "DESC" "module.prop and module.prop.bak are both missing or invalid; skipping write"
    _unlock_module_prop
    unset _wmp_desc _wmp_prop _wmp_bak _wmp_src
    return 1
  fi

  _wmp_tmp="$MODDIR/.module.prop.tmp.$$"
  _wmp_escaped=$(printf '%s\n' "$_wmp_desc" | sed 's|[#/&\]|\\&|g')
  if grep -q '^description=' "$_wmp_src" 2>/dev/null; then
    sed "s#^description=.*#description=$_wmp_escaped#" "$_wmp_src" > "$_wmp_tmp" 2>/dev/null || true
  else
    { sed '' "$_wmp_src"; printf 'description=%s\n' "$_wmp_desc"; } > "$_wmp_tmp" 2>/dev/null || true
  fi

  _wmp_rc=1
  if _module_prop_valid "$_wmp_tmp" && grep -q '^description=' "$_wmp_tmp" 2>/dev/null; then
    chmod 0644 "$_wmp_tmp" 2>/dev/null || true
    if mv -f "$_wmp_tmp" "$_wmp_prop" 2>/dev/null; then
      _wmp_rc=0
    fi
  fi
  rm -f "$_wmp_tmp" 2>/dev/null || true

  _unlock_module_prop
  unset _wmp_desc _wmp_prop _wmp_bak _wmp_src _wmp_tmp _wmp_escaped
  return "$_wmp_rc"
}

refresh_module_description() {
  ksm_enforce_singleton >/dev/null

  detect_keystore_manager
  _problems=""

  if [ "$KSM" = "none" ]; then
    _problems="🚨 No keystore manager"
  fi

  _cf=""
  while IFS='|' read -r _id _name _type _features _scripts; do
    case "$_id" in ''|\#*) continue ;; esac
    [ "$_type" = "aggressive" ] || continue
    _conflict_detect "$_id" || continue
    _cf="${_cf}${_cf:+, }$_id"
  done < "$CONFIG_DIR/conflicts.txt"
  [ -n "$_cf" ] && _problems="${_problems}${_problems:+ | }🚨 Conflict: $_cf"

  if [ -n "$_problems" ]; then
    _new_desc="$_problems"
  else
    _kb_info=$(head -c 512 "$MODDIR/webroot/json/keybox_info.json" 2>/dev/null || echo "")
    _kb_src=$(echo "$_kb_info" | grep -o '"source": *"[^"]*"' | cut -d'"' -f4) || true
    _kb_ver=$(echo "$_kb_info" | grep -o '"text": *"[^"]*"' | cut -d'"' -f4) || true
    _kb_aosp=$(echo "$_kb_info" | grep -o '"aosp": *true') || true
    _kb_rev=$(echo "$_kb_info" | grep -o '"revoked": *true') || true
    _kb_soft=$(echo "$_kb_info" | grep -o '"softbanned": *true') || true
    _kb_exp=$(echo "$_kb_info" | grep -o '"expired": *true') || true
    _kb_validity=unknown
    [ -f "$KSM_KEYBOX" ] && _kb_validity=$(keybox_cert_validity "$KSM_KEYBOX")

    [ -z "$_kb_src" ] && _kb_src=$(cfg_get 'keybox_provider' '')
    [ -z "$_kb_src" ] && [ "$(cfg_get 'keybox_private' 'false')" = "true" ] && _kb_src="Private"

    _apps=$(ksm_read_targets 2>/dev/null | sort -u | wc -l)
    _patch=$(ksm_get_security_patch 2>/dev/null) || _patch=""
    if [ "$KSM_FORMAT" = "json" ] && [ "${_apps:-0}" -eq 0 ]; then
      unset _problems _cf _new_desc _escaped _kb_info _kb_src _kb_ver _kb_aosp _kb_rev _kb_soft _kb_exp _apps _patch _title _ksud
      return 0
    fi
    [ -z "$_patch" ] && _patch="-"

    if [ -f "$KSM_KEYBOX" ]; then
      if [ -n "$_kb_ver" ] && [ -n "$_kb_src" ] && [ "$_kb_src" != "Private" ]; then
        _title="$_kb_ver by $_kb_src"
      else
        _title="$_kb_src${_kb_ver:+ $_kb_ver}"
      fi
      if [ -n "$_kb_rev" ]; then
        _new_desc="🔑 $_title · ❌ | $_apps apps | 🛡️ $_patch"
      elif [ -n "$_kb_aosp" ]; then
        _new_desc="🔑 $_title · ❌ AOSP | $_apps apps | 🛡️ $_patch"
      elif [ "$_kb_validity" = "not_yet_valid" ]; then
        _new_desc="🔑 $_title · ❌ not yet valid | $_apps apps | 🛡️ $_patch"
      elif [ -n "$_kb_exp" ] || [ "$_kb_validity" = "expired" ]; then
        _new_desc="🔑 $_title · ❌ expired | $_apps apps | 🛡️ $_patch"
      elif [ -n "$_kb_soft" ]; then
        _new_desc="🔑 $_title · ⚠️ | $_apps apps | 🛡️ $_patch"
      elif [ "$_kb_validity" != "valid" ]; then
        _new_desc="🔑 $_title · ⚠️ unknown | $_apps apps | 🛡️ $_patch"
      else
        _new_desc="🔑 $_title · ✅ | $_apps apps | 🛡️ $_patch"
      fi
    else
      _new_desc="❌ No keybox | $_apps apps | 🛡️ $_patch"
    fi
  fi

  log_d "DESC" "New description: $_new_desc"
  cfg_set "override.description" "$_new_desc"

  _write_module_prop_description "$_new_desc" || true

  for _ksud in /data/adb/ksu/bin/ksud /data/adb/ap/bin/ksud; do
    [ -x "$_ksud" ] || continue
    "$_ksud" module config set override.description "$_new_desc" 2>/dev/null || true
  done

  unset _problems _cf _new_desc _kb_info _kb_src _kb_ver _kb_aosp _kb_rev _kb_soft _kb_exp _kb_validity _apps _patch _title _ksud _wmp_rc
}
