#!/usr/bin/env bash
# Checks that TEESimulator canary accepts the config.json files Specter writes,
# using canary's own config loader and WebUI validator.
#
# Usage: check.sh <TEESimulator checkout>   (needs kotlinc, javac and node)
set -euo pipefail
UPSTREAM=$(cd "$1" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/../.." && pwd)
cd "$REPO_ROOT/tests"

. ./teesim_config.sh
LOADER="$cache/canary-loader.jar"
# Android's JSONObject.keys() is an Iterator<String>; the jar's is untyped.
sed 's/= ids\.next()$/= ids.next() as String/' \
  "$UPSTREAM/app/src/main/java/org/matrix/teesim/ConfigStore.kt" > "$cache/ConfigStore.kt"
kotlinc -nowarn -include-runtime -cp "$jar" -d "$LOADER" \
  "$HERE/Stubs.kt" "$HERE/Main.kt" "$cache/ConfigStore.kt"
NODE=$(command -v node)

. ./mock_env.sh
. ./helpers.sh
set +e
plan "TEESimulator canary accepts Specter's config.json"

canary_loader() {
  "$TEST_JAVA" -cp "$LOADER:$jar" org.matrix.teesim.MainKt "$TEESIM_DIR"
}

canary_webui() {
  "$NODE" --input-type=module -e '
    import { readFileSync } from "node:fs";
    const { validateConfig } = await import(process.argv[1]);
    const { ok, errors } = validateConfig(JSON.parse(readFileSync(process.argv[2], "utf8")));
    for (const e of errors) console.log(`${e.profile}: ${e.msg}`);
    process.exit(ok ? 0 : 1);
  ' "$UPSTREAM/module/webroot/js/domain/validate.js" "$TEESIM_CONFIG"
}

assert_accepted() {
  _write="$1"; shift
  "$@" >/dev/null || { fail "$_write: written"; return; }
  assert_eq "$_write: loader" "" "$(canary_loader 2>&1)"
  assert_eq "$_write: WebUI" "" "$(canary_webui 2>&1)"
}

commit_targets() {
  printf '%s\n' "$@" > "$TEST_ROOT/targets.txt"
  ksm_commit_targets "$TEST_ROOT/targets.txt"
}

bootstrap
source_libs
mk_module teesim "TEESimulator"
cp "$UPSTREAM/module/config.default.json" "$MODULES_BASE/teesim/"
mkdir -p "$TEESIM_DIR"
printf '<AndroidAttestation/>\n' > "$TEESIM_KEYBOX"
printf '%s\n' "com.google.android.gms 10100" "com.android.vending 10101" \
  "com.bank 10102" "com.shared 10102" > "$PACKAGES_LIST"
detect_keystore_manager

assert_accepted "targets written to a new config" \
  commit_targets com.google.android.gms com.android.vending com.bank com.shared

cp "$TEESIM_CONFIG" "$TEST_ROOT/valid.json"
printf '{"version":1,"profiles":{"default":{"keybox":"keybox.xml","mode":"other","apps":["com.bank"]}}}\n' > "$TEESIM_CONFIG"
assert_contains "loader rejects an unknown mode" "$(canary_loader 2>&1)" "mode"
assert_contains "WebUI rejects an unknown mode" "$(canary_webui 2>&1)" "mode"
cp "$TEST_ROOT/valid.json" "$TEESIM_CONFIG"

for _patch in today no harvested system_property YYYY-MM YYYY-MM-05 YYYY-MM-DD 2026-11 2026-11-05; do
  assert_accepted "patch level $_patch" ksm_set_security_patch "$_patch"
done

assert_accepted "generation mode" run_feature teesim_profiles.sh --edit default '{"mode":"generation"}'

printf 'com.bank\n' > "$TEST_ROOT/bank.txt"
assert_accepted "new profile" run_feature target.sh --set "$TEST_ROOT/bank.txt" bank

_hash=$(printf '%064d' 7)
for _edit in '{"autoIncludeNewApps":true}' \
  '{"patchLevel":{"system":"","vendor":"today","boot":"2026-11-05"}}' \
  '{"osVersion":"15"}' '{"osVersion":"harvested"}' '{"osVersion":""}' \
  "{\"verifiedBootHash\":\"$_hash\"}"; do
  assert_accepted "profile edit $_edit" run_feature teesim_profiles.sh --edit bank "$_edit"
done

assert_accepted "renamed profile" run_feature teesim_profiles.sh --rename bank money
assert_accepted "deleted profile" run_feature teesim_profiles.sh --delete money

cleanup
done_testing
