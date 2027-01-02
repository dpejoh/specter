plan "download transport security and HTTP errors"
bootstrap
source_libs
cat > "$BIN_DIR/busybox" <<'MOCK'
#!/bin/sh
printf 'busybox called\n' >> "$TEST_ROOT/transport.log"
exit 1
MOCK
cat > "$BIN_DIR/curl" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_ROOT/transport.log"
case "$*" in *--max-time*\ -fLs*--proto-redir*=https*) ;; *) exit 2 ;; esac
while [ "$#" -gt 0 ]; do
  if [ "$1" = -o ]; then shift; out=$1; fi
  shift
done
if [ "${MOCK_HTTP_ERROR:-0}" = 1 ]; then printf '404 error' > "$out"; exit 22; fi
if [ -n "${MOCK_BYTES:-}" ]; then
  head -c "$MOCK_BYTES" /dev/zero > "$out"
else
  printf 'verified content' > "$out"
fi
MOCK
printf '#!/bin/sh\nexit 0\n' > "$BIN_DIR/sleep"
chmod +x "$BIN_DIR/busybox" "$BIN_DIR/curl" "$BIN_DIR/sleep"
MOCK_HTTP_ERROR=0; export MOCK_HTTP_ERROR
download 'https://example.com/keybox' "$TEST_ROOT/result" ''
assert_eq "HTTPS: verified curl content" 'verified content' "$(cat "$TEST_ROOT/result")"
assert_not_contains "HTTPS: never uses busybox wget" "$(cat "$TEST_ROOT/transport.log")" 'busybox called'
assert_eq "HTTPS: temp files under SPECTER_DIR" "yes" "$([ -d "$SPECTER_DIR/tmp" ] && echo yes)"
MOCK_BYTES=10240; export MOCK_BYTES
download 'https://example.com/keybox' "$TEST_ROOT/limited" '' 10240
assert_exit_code "size limit: accepts exactly 10 KiB" 0 "$?"
MOCK_BYTES=10241
download 'https://example.com/keybox' "$TEST_ROOT/limited" '' 10240
assert_exit_code "size limit: rejects one extra byte" 1 "$?"
assert_eq "rejected response preserves existing output" 10240 "$(wc -c < "$TEST_ROOT/limited")"
unset MOCK_BYTES
KEYBOX_DOWNLOAD_DEADLINE=0 download 'https://example.com/keybox' "$TEST_ROOT/expired" '' 10240
assert_exit_code "expired renewal budget stops downloads" 1 "$?"
MOCK_HTTP_ERROR=1; export MOCK_HTTP_ERROR
download 'https://example.com/missing' "$TEST_ROOT/result" ''
assert_exit_code "HTTP error: reports failure" 1 "$?"
# Android images do not ship curl: BusyBox wget is the HTTPS fallback.
rm -f "$BIN_DIR/curl"
cat > "$BIN_DIR/busybox" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_ROOT/transport.log"
if [ "$1" = timeout ] && [ "$2" = -s ] && [ "$3" = KILL ]; then
  if [ "${MOCK_STALL:-0}" = 1 ]; then
    shift
    exec timeout "$@"
  fi
elif [ "$1" != wget ]; then
  exit 2
fi
while [ "$#" -gt 0 ]; do
  case "$1" in -O|-qO) shift; out=$1 ;; esac
  shift
done
if [ "${MOCK_STALL:-0}" = 1 ]; then
  printf 'partial response' > "$out"
  exec /bin/sleep 30
fi
printf 'busybox content' > "$out"
MOCK
chmod +x "$BIN_DIR/busybox"
download 'https://example.com/keybox' "$TEST_ROOT/result" ''
assert_eq "HTTPS without curl: busybox fallback content" 'busybox content' "$(cat "$TEST_ROOT/result")"
assert_contains "HTTPS without curl: wget has a wall-clock timeout" "$(tail -1 "$TEST_ROOT/transport.log")" 'timeout -s KILL'
assert_not_contains "HTTPS without curl: certificate validation not bypassed" "$(tail -1 "$TEST_ROOT/transport.log")" '--no-check-certificate'
start=$(date +%s)
MOCK_STALL=1 KEYBOX_DOWNLOAD_DEADLINE=$((start + 2)) \
  download 'https://example.com/slow-keybox' "$TEST_ROOT/result" '' 10240
assert_exit_code "stall: downloader reports failure" 1 "$?"
assert_eq "stall: respects the renewal deadline" yes "$([ "$(($(date +%s) - start))" -lt 6 ] && echo yes)"
assert_eq "stall: partial response preserves existing output" 'busybox content' "$(cat "$TEST_ROOT/result")"

for size in 10240 10241; do
  head -c "$size" /dev/zero | base64 | tr "$STD_ALPHABET" "$SHUFFLED_ALPHABET" > "$TEST_ROOT/encoded"
  decode_keybox_blob "$TEST_ROOT/encoded" "$TEST_ROOT/decoded"
  if [ "$size" -eq 10240 ]; then
    assert_eq "decoder: accepts exactly 10 KiB" "$size" "$(wc -c < "$TEST_ROOT/decoded")"
  else
    assert_eq "decoder: removes oversized output" no "$([ -e "$TEST_ROOT/decoded" ] && echo yes || echo no)"
  fi
done
done_testing
