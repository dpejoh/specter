plan "pif preferred + imported device seam"

bootstrap
. "$REPO_ROOT/src/lib/constants.sh"
. "$REPO_ROOT/src/lib/pif_preferred.sh"

assert_eq "inject dest" "/data/adb/pif.prop" "$(pif_prop_dest 'Play Integrity Fix [INJECT]')"
assert_eq "fork dest" "/data/adb/modules/playintegrityfix/custom.pif.prop" "$(PIF_DIR=/data/adb/modules/playintegrityfix pif_prop_dest 'Play Integrity Fork')"

_tmp=$(mktemp -d)
printf '%s\n' 'FINGERPRINT=google/blazer/blazer:17/CP2A.1/1:user/release-keys' 'MODEL=Pixel 10 Pro' 'MANUFACTURER=Google' >"$_tmp/ok.prop"
printf '%s\n' 'MODEL=Pixel 10 Pro' >"$_tmp/no_fp.prop"
printf '%s\n' 'FINGERPRINT=google/blazer/blazer:17/CP2A.1/1:user/release-keys' >"$_tmp/no_model.prop"

pif_prop_valid "$_tmp/ok.prop"
assert_eq "valid prop" "0" "$?"

pif_prop_valid "$_tmp/no_fp.prop"
assert_eq "missing fingerprint" "1" "$?"

pif_prop_valid "$_tmp/no_model.prop"
assert_eq "missing model" "1" "$?"

assert_eq "read model" "Pixel 10 Pro" "$(pif_prop_get "$_tmp/ok.prop" MODEL)"

SPECTER_DIR="$_tmp"
mkdir -p "$SPECTER_DIR/pif_imported"
cp "$_tmp/ok.prop" "$SPECTER_DIR/pif_imported/abc.prop"

_choice=$(pif_choose_preferred "Pixel 6|oriole_beta
Pixel 10 Pro|imported:abc")
case "$_choice" in
  "Pixel 6|oriole_beta"|"Pixel 10 Pro|imported:abc") ok "choose picks from preferred pool" ;;
  *) fail "choose picks from preferred pool" "got [$_choice]" ;;
esac

pif_choose_preferred "Gone|imported:missing"
assert_eq "choose fails when imported file missing" "1" "$?"

_choice=$(pif_choose_preferred "Pixel 9 Pro|caiman_beta")
assert_eq "choose keeps canary preferred" "Pixel 9 Pro|caiman_beta" "$_choice"

assert_eq "mirror url product path" \
  "https://fastly.jsdelivr.net/gh/KOWX712/PlayIntegrityFix@bot/device_prop/caiman_beta.prop" \
  "$(pif_bot_mirror_urls 'bot/device_prop/caiman_beta.prop' | head -1)"

_out="$_tmp/data_adb_pif.prop"
pif_apply_imported "abc" "$_out"
assert_file_eq "apply writes prop as-is" "$_out" "$(cat "$_tmp/ok.prop")"

printf '%s\n' 'FINGERPRINT=old' 'MODEL=Old' 'spoofBuild=true' 'spoofProvider=false' >"$_tmp/existing.prop"
printf '%s\n' 'FINGERPRINT=google/blazer/blazer:17/CP2A.1/1:user/release-keys' 'MODEL=Pixel 10 Pro' >"$_tmp/dest.prop"
pif_merge_spoof_keys "$_tmp/existing.prop" "$_tmp/dest.prop"
grep -q '^spoofBuild=true$' "$_tmp/dest.prop"
assert_eq "merge keeps spoofBuild" "0" "$?"

rm -rf "$_tmp"

# pif_apply_preferred: migrate+imported success, Canary no-net → 2
bootstrap
source_libs
. "$REPO_ROOT/src/lib/pif_preferred.sh"
PIF_DIR="$TEST_ROOT/pif"
mkdir -p "$PIF_DIR" "$SPECTER_DIR/pif_imported"
printf '%s\n' 'FINGERPRINT=google/blazer/blazer:17/CP2A.1/1:user/release-keys' 'MODEL=Pixel 10 Pro' \
  >"$SPECTER_DIR/pif_imported/abc.prop"
set_cfg pif_preferred_product "imported:abc"
set_cfg pif_preferred_model "Pixel 10 Pro"
pif_apply_preferred "Play Integrity Fork"
assert_eq "apply preferred imported" "0" "$?"
assert_file_eq "apply preferred wrote dest" "$PIF_DIR/custom.pif.prop" "$(cat "$SPECTER_DIR/pif_imported/abc.prop")"
set_cfg pif_preferred_devices "Pixel 9 Pro|caiman_beta"
check_network() { return 1; }
pif_apply_preferred "Play Integrity Fork"
assert_eq "apply preferred needs network" "2" "$?"

# Test blacklist filtering
_sample_pool="Pixel 6|oriole_beta
Pixel 8|shiba_beta
Pixel 9a|tegu_beta"

_filtered=$(pif_filter_blacklist "$_sample_pool" "")
assert_eq "filter empty blacklist keeps all" "$_sample_pool" "$_filtered"

_filtered=$(pif_filter_blacklist "$_sample_pool" "tegu_beta")
assert_eq "filter blacklist removes matching product" "Pixel 6|oriole_beta
Pixel 8|shiba_beta" "$_filtered"

_filtered=$(pif_filter_blacklist "$_sample_pool" "Pixel 9a|tegu_beta
Pixel 6|oriole_beta")
assert_eq "filter multi blacklist leaves single item" "Pixel 8|shiba_beta" "$_filtered"

# Test pif_apply_preferred with blacklist when preferred_devices is unset
set_cfg pif_preferred_devices ""
set_cfg pif_preferred_product ""
set_cfg pif_preferred_model ""
set_cfg pif_blacklist ""
pif_apply_preferred "Play Integrity Fork"
assert_eq "apply preferred random beta path needs network" "2" "$?"
pif_apply_preferred "Play Integrity Fix [INJECT]"
assert_eq "inject random beta path needs network" "2" "$?"

# When blacklist is set, pif_apply_preferred activates random canary selection
set_cfg pif_blacklist "oriole_beta"
check_network() { return 1; }
pif_apply_preferred "Play Integrity Fork"
assert_eq "apply preferred with blacklist activates random canary (needs net)" "2" "$?"

# WORKAROUND: expired Canary -> Android 18 Beta prop
bootstrap
source_libs
. "$REPO_ROOT/src/lib/pif_preferred.sh"
PIF_DIR="$TEST_ROOT/pif"
mkdir -p "$PIF_DIR"
cat > "$PIF_DIR/migrate.sh" <<'MIG'
#!/bin/sh
[ "$1" = "-i" ] && _in="$2" || _in=pif.prop
cp "$_in" custom.pif.prop
echo 'spoofProvider=1' >> custom.pif.prop
MIG
_beta="$TEST_ROOT/beta.prop"
pif_apply_beta_prop "Pixel 9 Pro XL" "komodo_beta" "$_beta" "Play Integrity Fork"
assert_eq "beta workaround" "0" "$?"
assert_eq "beta fingerprint" "google/komodo_beta/komodo:DEV/DP21.261120.006/17058340:user/release-keys" "$(pif_prop_get "$_beta" FINGERPRINT)"
assert_eq "beta strong spoofProvider" "0" "$(pif_prop_get "$_beta" spoofProvider)"
assert_eq "beta workaround comment" "# WORKAROUND: Pixel Canary ZP11.261016.008 expired; Android 18 Beta DP21.261120.006." "$(head -1 "$_beta")"
_beta6="$TEST_ROOT/beta6.prop"
pif_apply_beta_prop "Pixel 6a" "bluejay_beta" "$_beta6" "Play Integrity Fork"
assert_eq "pixel 6 maps to pixel 7" "Pixel 7" "$(pif_prop_get "$_beta6" MODEL)"
_inject="$TEST_ROOT/inject.prop"
pif_apply_beta_prop "Pixel 9 Pro XL" "komodo_beta" "$_inject" "Play Integrity Fix [INJECT]"
assert_eq "inject beta workaround" "0" "$?"
assert_eq "inject beta fingerprint" "google/komodo_beta/komodo:DEV/DP21.261120.006/17058340:user/release-keys" "$(pif_prop_get "$_inject" FINGERPRINT)"
assert_eq "inject strong spoofProvider" "false" "$(pif_prop_get "$_inject" spoofProvider)"
printf '%s\n' 'name=Play Integrity Fork' > "$PIF_DIR/module.prop"
set_cfg pif_preferred_devices "Pixel 9 Pro XL|komodo_beta"
check_network() { return 0; }
pif_apply_preferred "Play Integrity Fork"
assert_eq "fork beta applied" "google/komodo_beta/komodo:DEV/DP21.261120.006/17058340:user/release-keys" "$(pif_prop_get "$PIF_DIR/custom.pif.prop" FINGERPRINT)"

done_testing


