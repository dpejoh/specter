# shellcheck shell=sh
plan "desc.sh — atomic module.prop description updates & recovery"

_make_prop() {
  cat > "$1" <<'EOF'
id=specter
name=Specter
version=v2.0.0-test
versionCode=20021
author=dpejoh
description=Original description
updateJson=https://raw.githubusercontent.com/dpejoh/specter/main/update.json
EOF
}

# 1. Normal update preserves all metadata and escapes special sed characters.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
_make_prop "$MODDIR/module.prop"
_make_prop "$MODDIR/module.prop.bak"

_write_module_prop_description '🔑 A/B & C#1 | 66 apps | 🛡️ 2026-12-05'
assert_exit_code "normal update exits 0" 0 $?
assert_contains "normal: keeps id" "$(cat "$MODDIR/module.prop")" "id=specter"
assert_contains "normal: keeps name" "$(cat "$MODDIR/module.prop")" "name=Specter"
assert_contains "normal: keeps version" "$(cat "$MODDIR/module.prop")" "version=v2.0.0-test"
assert_contains "normal: keeps author" "$(cat "$MODDIR/module.prop")" "author=dpejoh"
assert_contains "normal: updates description with special chars" "$(cat "$MODDIR/module.prop")" "description=🔑 A/B & C#1 | 66 apps | 🛡️ 2026-12-05"
assert_file_not_exists "normal: lock released" "$SPECTER_DIR/.lock/module_prop"

# 2. Zero-byte module.prop is automatically restored from module.prop.bak.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
: > "$MODDIR/module.prop"
_make_prop "$MODDIR/module.prop.bak"

_write_module_prop_description "🔑 Restored · ✅ | 66 apps | 🛡️ 2026-12-05"
assert_exit_code "zero-byte recovery exits 0" 0 $?
assert_contains "zero-byte: id restored" "$(cat "$MODDIR/module.prop")" "id=specter"
assert_contains "zero-byte: name restored" "$(cat "$MODDIR/module.prop")" "name=Specter"
assert_contains "zero-byte: version restored" "$(cat "$MODDIR/module.prop")" "version=v2.0.0-test"
assert_contains "zero-byte: description updated" "$(cat "$MODDIR/module.prop")" "description=🔑 Restored · ✅ | 66 apps | 🛡️ 2026-12-05"

# 3. Missing or corrupt module.prop (missing required keys) restores from backup.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
printf 'description=only desc\n' > "$MODDIR/module.prop"
_make_prop "$MODDIR/module.prop.bak"

_write_module_prop_description "🔑 Healed · ✅"
assert_exit_code "corrupt recovery exits 0" 0 $?
assert_contains "corrupt: id restored" "$(cat "$MODDIR/module.prop")" "id=specter"
assert_contains "corrupt: description updated" "$(cat "$MODDIR/module.prop")" "description=🔑 Healed · ✅"

# 4. Missing description= line is appended cleanly.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
printf 'id=specter\nname=Specter\nversion=v2.0.0-test\nauthor=dpejoh\n' > "$MODDIR/module.prop"

_write_module_prop_description "🔑 Appended · ✅"
assert_exit_code "missing description line exits 0" 0 $?
assert_contains "append: keeps id" "$(cat "$MODDIR/module.prop")" "id=specter"
assert_contains "append: adds description" "$(cat "$MODDIR/module.prop")" "description=🔑 Appended · ✅"

# 5. When both module.prop and module.prop.bak are missing/invalid, do not clobber.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
printf 'partial\n' > "$MODDIR/module.prop"

_write_module_prop_description "🔑 Should not write"
assert_exit_code "no valid source returns 1" 1 $?
assert_file_eq "no valid source: leaves existing file untouched" "$MODDIR/module.prop" "partial"
assert_file_not_exists "no valid source: lock released" "$SPECTER_DIR/.lock/module_prop"

# 6. Stale lock (dead PID) is recovered automatically.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
_make_prop "$MODDIR/module.prop"
mkdir -p "$SPECTER_DIR/.lock"
ln -s "999999" "$SPECTER_DIR/.lock/module_prop"

_write_module_prop_description "🔑 Stale lock recovered"
assert_exit_code "stale lock recovery exits 0" 0 $?
assert_contains "stale lock: description updated" "$(cat "$MODDIR/module.prop")" "description=🔑 Stale lock recovered"

# 7. Concurrent writers never truncate or corrupt module.prop.
bootstrap; source_libs
. "$REPO_ROOT/src/lib/desc.sh"
_make_prop "$MODDIR/module.prop"
_make_prop "$MODDIR/module.prop.bak"

for _i in 1 2 3 4 5; do
  ( _write_module_prop_description "🔑 Worker $_i · ✅" ) &
done
wait
assert_contains "concurrent: id intact" "$(cat "$MODDIR/module.prop")" "id=specter"
assert_contains "concurrent: name intact" "$(cat "$MODDIR/module.prop")" "name=Specter"
assert_contains "concurrent: version intact" "$(cat "$MODDIR/module.prop")" "version=v2.0.0-test"
assert_contains "concurrent: description intact" "$(cat "$MODDIR/module.prop")" "description=🔑 Worker "
assert_file_not_exists "concurrent: no stale lock" "$SPECTER_DIR/.lock/module_prop"

done_testing
