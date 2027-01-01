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

edit_profile() { run_feature teesim_profiles.sh --edit "$1" "$2"; }

assert_refused() {
  _refused="$1" _reason="$2"; shift 2
  _before=$(cat "$TEESIM_CONFIG")
  if _error=$("$@" 2>&1); then fail "$_refused: reports failure"; else assert_contains "$_refused: names the problem" "$_error" "$_reason"; fi
  assert_eq "$_refused: file unchanged" "$_before" "$(cat "$TEESIM_CONFIG")"
}

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]'
assert_refused "truncated file" "Unterminated object" edit_profile default '{"mode":"generation"}'

setup '{"version":2,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]}}}'
assert_refused "unknown version" "unsupported config version 2" edit_profile default '{"mode":"generation"}'

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]}}}'
assert_refused "invalid package name" "has invalid app com.a b" commit_targets "com.a b"
assert_refused "no apps left" "profile 'default' has no apps" commit_targets ""

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"],"future":{"list":[1,{"on":true}]}}}}'
edit_profile default '{"mode":"generation"}'
assert_contains "unknown nested field kept" "$(tr -d ' \n' < "$TEESIM_CONFIG")" '"future":{"list":[1,{"on":true}]}'

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]},"next":{"keybox":"next.pem","mode":"hybrid","osVersion":"latest","verifiedBootHash":"auto","patchLevel":{"boot":"newest"},"apps":["com.b","uid:app","com.c@work"]}}}'
_out=$(commit_targets com.a com.new)
assert_eq "apps added beside values of a newer TEESimulator" "com.a com.new" "$(_teesim_read_apps "$TEESIM_CONFIG" default | tr '\n' ' ' | sed 's/ $//')"
assert_contains "unknown value logged" "$_out" "profile 'next' has invalid mode hybrid"
edit_profile next '{"osVersion":"15"}' >/dev/null
_config=$(tr -d ' \n' < "$TEESIM_CONFIG")
assert_contains "profile with unknown values edited" "$_config" '"osVersion":"15"'
assert_contains "unknown mode kept" "$_config" '"mode":"hybrid"'
assert_contains "unknown app entries kept" "$_config" '"com.b","uid:app","com.c@work"'
run_feature teesim_profiles.sh --rename next later >/dev/null
assert_contains "profile with unknown values renamed" "$(cat "$TEESIM_CONFIG")" '"later"'
assert_refused "new unknown mode" "has invalid mode other" edit_profile default '{"mode":"other"}'

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":[{"package":"com.a"}]}}}'
assert_refused "unknown apps entry type" "unsupported apps entry" commit_targets com.b

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","apps":["com.a"]},"work":{"keybox":"keybox.xml","apps":["com.work","uid:10050"]}}}'
printf '%s\n' "com.a 10001 0" "com.shared 10050 0" > "$PACKAGES_LIST"
_out=$(commit_targets com.a com.work com.shared com.b)
assert_contains "app of another profile reported" "$_out" "skipped com.work"
assert_contains "shared uid of another profile reported" "$_out" "skipped com.shared"
assert_eq "only free apps added" "com.a com.b" "$(_teesim_read_apps "$TEESIM_CONFIG" default | tr '\n' ' ' | sed 's/ $//')"

setup '{"version":1,"profiles":{"default backup":{"keybox":"keybox.xml","mode":"generation","apps":["com.b"]},"default":{"keybox":"keybox.xml","mode":"patch","apps":["com.a"]}}}'
assert_eq "profile name with a space is not default" "com.a" "$(_teesim_read_apps "$TEESIM_CONFIG" default)"

setup '{"version":1,"profiles":{"default":{"keybox":"pixel.xml","apps":["com.a"]}}}'
run_feature security_patch.sh --set YYYY-MM-05 >/dev/null
assert_contains "template written, system without the day" "$(tr -d ' \n' < "$TEESIM_CONFIG")" '"patchLevel":{"system":"YYYY-MM","vendor":"YYYY-MM-05","boot":"YYYY-MM-05"}'
assert_refused "unknown patch value" "invalid patch level latest" run_feature security_patch.sh --set latest
assert_refused "impossible month" "invalid patch level 2026-13-05" run_feature security_patch.sh --set 2026-13-05
printf 'ro.build.version.security_patch=2026-10-05\n' > "$TEST_ROOT/build.prop"
first_boot() { SPECTER_FIRST_BOOT=1 SPECTER_SYSTEM_BUILD_PROP="$TEST_ROOT/build.prop" run_feature security_patch.sh >/dev/null; }
first_boot
assert_eq "first boot keeps a template" "YYYY-MM-05" "$(ksm_get_security_patch)"
edit_profile default '{"patchLevel":{"boot":""}}' >/dev/null
first_boot
assert_eq "first boot fills in a missing patch level" "2026-10-05" "$(ksm_get_security_patch)"

printf '<AndroidAttestation>new</AndroidAttestation>\n' > "$TEST_ROOT/new.xml"
ksm_install_keybox "$TEST_ROOT/new.xml" copy
assert_contains "keybox written to the profile's file" "$(cat "$TEESIM_DIR/pixel.xml")" "new"
assert_contains "profile keeps its keybox name" "$(cat "$TEESIM_CONFIG")" '"keybox": "pixel.xml"'
setup '{"version":1,"profiles":{"default":{"keybox":"../pixel.xml","apps":["com.a"]}}}'
assert_eq "keybox outside the directory ignored" "$TEESIM_KEYBOX" "$KSM_KEYBOX"

setup '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","mode":"patch","patchLevel":{"boot":"no"},"applyProperties":true,"brand":"google","apps":["com.a","com.b","com.c"]}}}'
set_profile_apps() {
  _profile="$1"; shift
  printf '%s\n' "$@" > "$TEST_ROOT/staged.txt"
  run_feature target.sh --set "$TEST_ROOT/staged.txt" "$_profile"
}
set_profile_apps bank com.b com.new >/dev/null
assert_eq "assigned apps" "com.b com.new" "$(run_feature target.sh --list-raw bank | tr '\n' ' ' | sed 's/ $//')"
assert_eq "apps left the default" "com.a com.c" "$(_teesim_read_apps "$TEESIM_CONFIG" default | tr '\n' ' ' | sed 's/ $//')"
assert_contains "new profile copies the default" "$(_teesim_to_ir "$TEESIM_CONFIG" | tr '\n' ' ')" "P bank K keybox.xml B no"
assert_eq "one profile applies properties" "1" "$(grep -c applyProperties "$TEESIM_CONFIG")"
assert_refused "assigning every default app" "profile 'default' has no apps" set_profile_apps bank com.a com.b com.c
assert_refused "invalid profile name" "invalid profile name my bank" set_profile_apps "my bank" com.a

edit_profile bank '{"mode":"generation","osVersion":"15","patchLevel":{"system":"2026-11","vendor":"","boot":"today"}}' >/dev/null
assert_contains "edit changes the named profile" "$(tr -d ' \n' < "$TEESIM_CONFIG")" '"osVersion":"15","patchLevel":{"system":"2026-11","vendor":"","boot":"today"}'
edit_profile bank '{"patchLevel":{"vendor":"2026-12-05"}}' >/dev/null
assert_contains "edit keeps the other patch levels" "$(tr -d ' \n' < "$TEESIM_CONFIG")" '"patchLevel":{"system":"2026-11","vendor":"2026-12-05","boot":"today"}'
assert_eq "edit leaves the default's patch level" "no" "$(ksm_get_security_patch)"
assert_refused "missing keybox" "needs gone.xml" edit_profile bank '{"keybox":"gone.xml"}'
assert_refused "keybox outside the directory" "invalid keybox name ../keybox.xml" edit_profile bank '{"keybox":"../keybox.xml"}'
assert_refused "invalid OS version" "profile 'bank' has an invalid OS version fifteen" edit_profile bank '{"osVersion":"fifteen"}'
assert_refused "invalid patch level" "invalid patch level latest" edit_profile bank '{"patchLevel":{"boot":"latest"}}'
assert_refused "zero boot hash" "invalid verifiedBootHash" edit_profile bank "{\"verifiedBootHash\":\"$(printf '%064d' 0)\"}"
assert_refused "unknown profile" "profile 'other' does not exist" edit_profile other '{"mode":"patch"}'

printf 'com.a\n' > "$SPECTER_DIR/auto_known_packages.txt"
install_app() {
  printf '#!/bin/sh\nprintf "package:%%s\\n" com.a com.b com.c com.new com.first %s\n' "${1:-}" > "$BIN_DIR/pm"
  run_feature auto_target.sh >/dev/null 2>&1
}
install_app
assert_contains "new app added to the default" "$(ksm_read_targets_raw)" "com.first"
edit_profile bank '{"autoIncludeNewApps":true}' >/dev/null
install_app com.installed
assert_not_contains "new app left to the auto-include profile" "$(ksm_read_targets_raw)" "com.installed"
assert_refused "second auto-include profile" "which another profile also sets" edit_profile default '{"autoIncludeNewApps":true}'

run_feature teesim_profiles.sh --rename bank money >/dev/null
assert_eq "rename keeps the apps" "com.b com.new" "$(_teesim_read_apps "$TEESIM_CONFIG" money | tr '\n' ' ' | sed 's/ $//')"
assert_eq "old name gone" "" "$(_teesim_read_apps "$TEESIM_CONFIG" bank)"
assert_refused "rename to an existing profile" "profile 'default' already exists" run_feature teesim_profiles.sh --rename money default
assert_refused "rename the default" "cannot be renamed or deleted" run_feature teesim_profiles.sh --rename default main
assert_refused "delete the default" "cannot be renamed or deleted" run_feature teesim_profiles.sh --delete default
run_feature teesim_profiles.sh --delete money >/dev/null
assert_eq "deleted" "P default" "$(_teesim_to_ir "$TEESIM_CONFIG" | grep '^P')"

rm -f "$TEESIM_CONFIG"
printf '{"seed":1}\n' > "$MODULES_BASE/teesim/config.default.json"
assert_eq "no config yet: the seed is shown" '{"seed":1}' "$(run_feature teesim_profiles.sh --get)"

cleanup
done_testing
