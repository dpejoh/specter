plan "TEESimulator config.json edits"

setup() {
  bootstrap
  source_libs
  mk_module teesim "TEESimulator"
  mkdir -p "$TEESIM_DIR"
  printf '<AndroidAttestation/>\n' > "$TEESIM_KEYBOX"
  printf '%s\n' "$1" > "$TEESIM_CONFIG"
  detect_keystore_manager
}

commit_targets() {
  printf '%s\n' "$@" > "$TEST_ROOT/targets.txt"
  ksm_commit_targets "$TEST_ROOT/targets.txt" 2>&1
}

assert_refused() {
  _label="$1"; shift
  _before=$(cat "$TEESIM_CONFIG")
  if "$@" >/dev/null 2>&1; then fail "$_label: reports failure"; else ok "$_label: reports failure"; fi
  assert_eq "$_label: file unchanged" "$_before" "$(cat "$TEESIM_CONFIG")"
}

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]'
assert_refused "truncated file" ksm_set_mode generation

setup '{"version":2,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]}}}'
assert_refused "unknown version" ksm_set_mode generation

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]}}}'
assert_refused "invalid package name" commit_targets "com.a b"
assert_refused "no apps left" commit_targets ""

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"],"future":{"list":[1,{"on":true}]}}}}'
ksm_set_mode generation
assert_contains "unknown nested field kept" "$(tr -d ' \n' < "$TEESIM_CONFIG")" '"future":{"list":[1,{"on":true}]}'

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]},"work":{"keybox":"keybox.xml","apps":["com.work","uid:10050"]}}}'
printf '%s\n' "com.a 10001 0" "com.shared 10050 0" > "$PACKAGES_LIST"
_out=$(commit_targets com.a com.work com.shared com.b)
assert_contains "app of another profile reported" "$_out" "skipped com.work"
assert_contains "shared uid of another profile reported" "$_out" "skipped com.shared"
assert_eq "only free apps added" "com.a com.b" "$(_teesim_read_apps "$TEESIM_CONFIG" default | tr '\n' ' ' | sed 's/ $//')"

setup '{"version":1,"profiles":{"default backup":{"keybox":"keybox.xml","mode":"generation","apps":["com.b"]},"default":{"keybox":"keybox.xml","mode":"patch","apps":["com.a"]}}}'
assert_eq "profile name with a space is not default" "patch" "$(ksm_get_mode)"

setup '{"version":1,"profiles":{"default":{"keybox":"pixel.xml","apps":["com.a"]}}}'
run_feature security_patch.sh --set YYYY-MM-05 >/dev/null
assert_contains "template written, system without the day" "$(tr -d ' \n' < "$TEESIM_CONFIG")" '"patchLevel":{"system":"YYYY-MM","vendor":"YYYY-MM-05","boot":"YYYY-MM-05"}'
assert_refused "unknown patch value" run_feature security_patch.sh --set latest
assert_refused "impossible month" run_feature security_patch.sh --set 2026-13-05
SPECTER_FIRST_BOOT=1 run_feature security_patch.sh >/dev/null
assert_eq "first boot keeps a template" "YYYY-MM-05" "$(ksm_get_security_patch)"

printf '<AndroidAttestation>new</AndroidAttestation>\n' > "$TEST_ROOT/new.xml"
ksm_install_keybox "$TEST_ROOT/new.xml" copy
assert_contains "keybox written to the profile's file" "$(cat "$TEESIM_DIR/pixel.xml")" "new"
assert_contains "profile keeps its keybox name" "$(cat "$TEESIM_CONFIG")" '"keybox": "pixel.xml"'
setup '{"version":1,"profiles":{"default":{"keybox":"../pixel.xml","apps":["com.a"]}}}'
assert_eq "keybox outside the directory ignored" "$TEESIM_KEYBOX" "$KSM_KEYBOX"

cleanup
done_testing
