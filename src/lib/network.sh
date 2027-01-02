# shellcheck shell=sh
# Surface a failed downloader's stderr instead of hiding it. Stderr is used so
# callers that capture stdout (catalog downloads) do not get diagnostics mixed
# into their payload.
_dl_show_error() {
    [ -s "$1" ] || return 0
    printf '[NET] %s failed: %s\n' "$2" "$(tr '\n' ' ' < "$1")" >&2
    : > "$1"
}

# Limit bytes written even when the server omits Content-Length. Shells use
# 512- or 1024-byte units, so check the exact byte count after the transfer.
_dl_transfer() (
    if [ -n "$_dl_limit" ]; then
        ulimit -f "$(( (_dl_limit + 511) / 512 ))" || exit 1
    fi
    "$@"
)

_dl_accept() {
    [ -s "$_dl_file" ] || return 1
    [ -z "$_dl_limit" ] && return 0
    _dl_size=$(_dl_stat "$_dl_file")
    if [ "$_dl_size" -le "$_dl_limit" ] 2>/dev/null; then
        return 0
    fi
    log_e "NET" "Response exceeds the $_dl_limit-byte limit"
    return 1
}

_dl_time_left() {
    _dl_seconds=30
    [ -n "$_dl_limit" ] && _dl_seconds=10
    [ -z "${KEYBOX_DOWNLOAD_DEADLINE:-}" ] && return 0
    _dl_remaining=$((KEYBOX_DOWNLOAD_DEADLINE - $(date +%s)))
    [ "$_dl_remaining" -gt 0 ] || return 1
    [ "$_dl_remaining" -ge "$_dl_seconds" ] || _dl_seconds=$_dl_remaining
}

# Optional fourth argument limits the response size in bytes.
download() (
    _dl_url="$1" _dl_output="${2:-}" _dl_sha256="${3:-}" _dl_limit="${4:-}"
    PATH="/data/adb/ap/bin:/data/adb/ksu/bin:/data/adb/magisk:/data/data/com.termux/files/usr/bin:$PATH"
    _dl_ua="Specter/1.0"
    _dl_tmp_dir="${SPECTER_DIR:-/data/adb/specter}/tmp"
    mkdir -p "$_dl_tmp_dir" 2>/dev/null && chmod 700 "$_dl_tmp_dir" 2>/dev/null || exit 1
    _dl_tmp=$(mktemp -d "$_dl_tmp_dir/.specter_dl.XXXXXX") || exit 1
    trap 'rm -rf "$_dl_tmp"' EXIT
    _dl_file="$_dl_tmp/body" _dl_err="$_dl_tmp/error"
    _dl_proto=""
    case "$_dl_url" in https://*) _dl_proto="=https" ;; esac

    log_d "NET" "Downloading $_dl_url"
    for _dl_try in 1 2 3; do
        _dl_time_left || break
        : > "$_dl_file"
        if command -v curl >/dev/null 2>&1; then
            if _dl_transfer curl --connect-timeout 10 --max-time "$_dl_seconds" -fLs ${_dl_proto:+--proto-redir} ${_dl_proto:+"$_dl_proto"} -o "$_dl_file" -A "$_dl_ua" -- "$_dl_url" 2>"$_dl_err" && _dl_accept; then
                break
            fi
            _dl_show_error "$_dl_err" "curl"
        fi

        : > "$_dl_file"
        _dl_time_left || break
        if _dl_transfer busybox timeout -s KILL "$_dl_seconds" busybox wget -T 10 -qO "$_dl_file" -U "$_dl_ua" -- "$_dl_url" 2>"$_dl_err" && _dl_accept; then
            break
        fi
        _dl_show_error "$_dl_err" "busybox wget"
        : > "$_dl_file"
        [ "$_dl_try" -eq 3 ] || sleep 1
    done

    if ! _dl_accept; then
        log_w "NET" "Download failed: $_dl_url"
        exit 1
    fi
    log_d "NET" "Downloaded ($(_dl_stat "$_dl_file")) bytes"
    if [ -n "$_dl_sha256" ]; then
        _dl_sum=$(sha256sum "$_dl_file" 2>/dev/null | cut -d' ' -f1)
        if [ "$_dl_sum" != "$_dl_sha256" ]; then
            log_e "NET" "SHA256 mismatch for $_dl_url"
            exit 1
        fi
        log_d "NET" "SHA256 verified"
    fi
    if [ -n "$_dl_output" ]; then
        cat "$_dl_file" > "$_dl_output"
    else
        cat "$_dl_file"
    fi
)

_dl_stat() { stat -c%s "$1" 2>/dev/null || wc -c < "$1" 2>/dev/null || echo "?"; }

check_network() {
    _cn_oldpath="$PATH"
    PATH="/data/adb/ap/bin:/data/adb/ksu/bin:/data/adb/magisk:/data/data/com.termux/files/usr/bin:$PATH"

    ping -c1 -W2 "1.1.1.1" >/dev/null 2>&1 && PATH="$_cn_oldpath" && unset _cn_oldpath && return 0

    if busybox timeout -s KILL 5 busybox wget -T 5 -qO /dev/null "https://clients3.google.com/generate_204" 2>/dev/null; then
        PATH="$_cn_oldpath"; unset _cn_oldpath; return 0
    fi
    if command -v curl >/dev/null 2>&1; then
        curl --connect-timeout 5 --max-time 5 -sI "https://clients3.google.com/generate_204" >/dev/null 2>&1 && PATH="$_cn_oldpath" && unset _cn_oldpath && return 0
    fi

    PATH="$_cn_oldpath"
    unset _cn_oldpath
    return 1
}
