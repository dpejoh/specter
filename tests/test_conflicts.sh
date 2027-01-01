plan "conflicts — TEESimulator WebUI feature claims"

bootstrap
source_libs
mk_module teesim "TEESimulator"
mkdir -p "$TEESIM_DIR"
printf '{}\n' > "$MODULES_BASE/teesim/config.default.json"
cat > "$CONFIG_DIR/conflicts.txt" << 'EOF'
teesim|TEESimulator WebUI|passive|security_patch,teesim_profiles|
EOF

set_cfg "toggle_action_security_patch" "1"

set_cfg "conflict_teesim" "priority_module"
_feature_should_run security_patch && _fsr1=run || _fsr1=skip
assert_eq "claimed: security_patch skipped" "skip" "$_fsr1"
_feature_should_run target && _fsr2=run || _fsr2=skip
assert_eq "unclaimed: target still runs" "run" "$_fsr2"
_feature_should_run keybox && _fsr2b=run || _fsr2b=skip
assert_eq "unclaimed: keybox still runs" "run" "$_fsr2b"

set_cfg "conflict_teesim" "priority_specter"
_feature_should_run security_patch && _fsr3=run || _fsr3=skip
assert_eq "specter priority: security_patch runs" "run" "$_fsr3"

assert_contains "status: teesim listed" "$(conflict_status_json)" '"key":"teesim"'
assert_contains "status: module priority" "$(conflict_status_json)" '"prioritySpecter":true'

# teesim_profiles gate
printf '<AndroidAttestation/>\n' > "$TEESIM_KEYBOX"
printf '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]}}}\n' > "$TEESIM_CONFIG"
set_cfg "conflict_teesim" "priority_module"
run_feature teesim_profiles.sh --edit default '{}' >/dev/null 2>&1
assert_exit_code "profiles: write refused when claimed" 1 "$?"
run_feature teesim_profiles.sh --get >/dev/null 2>&1
assert_exit_code "profiles: readable when claimed" 0 "$?"

set_cfg "conflict_teesim" "priority_specter"
run_feature teesim_profiles.sh --edit default '{}' >/dev/null 2>&1
assert_exit_code "profiles: write allowed when specter priority" 0 "$?"

# modules that will not run after the next boot claim nothing
set_cfg "conflict_teesim" "priority_module"
for _marker in disable remove; do
  touch "$MODULES_BASE/teesim/$_marker"
  _feature_should_run security_patch && _run=run || _run=skip
  assert_eq "$_marker marker: security_patch runs" "run" "$_run"
  assert_eq "$_marker marker: not listed" "[]" "$(conflict_status_json)"
  rm "$MODULES_BASE/teesim/$_marker"
done
touch "$MODULES_BASE/teesim/disable"
resolve_conflicts
assert_eq "disabled: saved choice kept" "priority_module" "$(cfg_get conflict_teesim "")"
rm "$MODULES_BASE/teesim/disable"

# default priority
for _case in magisk:priority_specter kernelsu:priority_module; do
  ROOT_SOL="${_case%%:*}"
  rm -f "$CONFIG_DIR/val/conflict_teesim.val"
  assert_contains "$ROOT_SOL: status default" "$(conflict_status_json)" \
    "\"prioritySpecter\":$([ "${_case#*:}" = priority_specter ] && echo true || echo false)"
  resolve_conflicts
  assert_eq "$ROOT_SOL: stored default" "${_case#*:}" "$(cfg_get conflict_teesim "")"
done

done_testing
