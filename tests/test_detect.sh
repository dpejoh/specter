plan "root detection prefers the manager that is actually running"
bootstrap
source_libs
unset KSU_VER KSU_VER_CODE APATCH APATCH_VER APATCH_VER_CODE MAGISK_VER MAGISK_VER_CODE

# KernelSU and APatch export their markers into every script they run. A
# stale /data/adb/ksu or /data/adb/ap directory must not override the manager
# that is actually installing/running us (Magisk exports MAGISK_VER too).
KSU_VER="1.0" MAGISK_VER="30.0" MAGISK_VER_CODE="30000"; export KSU_VER MAGISK_VER MAGISK_VER_CODE
detect_root_solution
assert_eq "KSU_VER: KernelSU wins over Magisk" "kernelsu" "$ROOT_SOL"
assert_eq "KSU_VER: KernelSU type" "KernelSU" "$ROOT_TYPE"
unset KSU_VER

KSU_VER_CODE="12345" MAGISK_VER="30.0"; export KSU_VER_CODE MAGISK_VER
detect_root_solution
assert_eq "KSU_VER_CODE: KernelSU wins over Magisk" "kernelsu" "$ROOT_SOL"
unset KSU_VER_CODE

APATCH="true" MAGISK_VER="30.0"; export APATCH MAGISK_VER
detect_root_solution
assert_eq "APATCH: APatch wins over Magisk" "apatch" "$ROOT_SOL"
assert_eq "APATCH: APatch type" "APatch" "$ROOT_TYPE"
unset APATCH

APATCH_VER="0.10.4" MAGISK_VER="30.0"; export APATCH_VER MAGISK_VER
detect_root_solution
assert_eq "APATCH_VER: APatch wins over Magisk" "apatch" "$ROOT_SOL"
unset APATCH_VER

MAGISK_VER="30.0"; export MAGISK_VER
detect_root_solution
assert_eq "MAGISK_VER: Magisk detected" "magisk" "$ROOT_SOL"
assert_eq "MAGISK_VER: Magisk type" "Magisk" "$ROOT_TYPE"
unset MAGISK_VER

MAGISK_VER_CODE="30000"; export MAGISK_VER_CODE
detect_root_solution
assert_eq "MAGISK_VER_CODE: Magisk detected" "magisk" "$ROOT_SOL"
unset MAGISK_VER_CODE

# No installer markers on the host: resetprop from the test PATH is the
# Magisk fallback, never a stale directory-based KernelSU guess.
detect_root_solution
assert_eq "fallback: Magisk via resetprop" "magisk" "$ROOT_SOL"

# --- _zygisk_variant ---
bootstrap
source_libs
assert_eq "zygisk: none when no modules present" "" "$(_zygisk_variant)"

# Consumer module with zygisk/*.so and "Zygisk" in name must not false-positive.
mkdir -p "$MODULES_BASE/zygisk_lsposed/zygisk"
printf 'name=Zygisk - LSPosed\n' > "$MODULES_BASE/zygisk_lsposed/module.prop"
: > "$MODULES_BASE/zygisk_lsposed/zygisk/arm64-v8a.so"
assert_eq "zygisk: ignores Zygisk consumer modules" "" "$(_zygisk_variant)"

mkdir -p "$MODULES_BASE/zygisksu/lib"
printf 'name=Zygisk Next\n' > "$MODULES_BASE/zygisksu/module.prop"
: > "$MODULES_BASE/zygisksu/lib/libzygisk.so"
assert_eq "zygisk: detects lib/libzygisk.so (32-bit layout)" "Zygisk Next" "$(_zygisk_variant)"

# Module queued for removal is ignored.
: > "$MODULES_BASE/zygisksu/remove"
assert_eq "zygisk: ignores module marked for removal" "" "$(_zygisk_variant)"
rm -rf "$MODULES_BASE/zygisksu"

mkdir -p "${MODULES_BASE}_update/rezygisk/bin"
printf 'name=ReZygisk\n' > "${MODULES_BASE}_update/rezygisk/module.prop"
: > "${MODULES_BASE}_update/rezygisk/bin/zygisk-ptrace64"
assert_eq "zygisk: detects staged modules_update bin/zygisk-ptrace64" "ReZygisk" "$(_zygisk_variant)"
rm -rf "${MODULES_BASE}_update/rezygisk"

mkdir -p "$MODULES_BASE/custom_fork/bin"
printf 'name=Custom Zygisk\n' > "$MODULES_BASE/custom_fork/module.prop"
: > "$MODULES_BASE/custom_fork/bin/zygiskd64"
assert_eq "zygisk: detects unknown fork via bin/zygiskd64" "Custom Zygisk" "$(_zygisk_variant)"
rm -rf "$MODULES_BASE/custom_fork"

mkdir -p "$MODULES_BASE/nyazygisk"
printf 'name=NyaZygisk\n' > "$MODULES_BASE/nyazygisk/module.prop"
assert_eq "zygisk: detects known provider id fallback (nyazygisk)" "NyaZygisk" "$(_zygisk_variant)"

done_testing
