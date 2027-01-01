# shellcheck shell=sh
# JingMatrix TEESimulator's config.json. Specter edits only the "default"
# profile. Writes go through TeesimConfig in classes.dex. Reads use awk, since
# they are frequent and app_process is slow to start.
#
# _teesim_to_ir prints one record per line:
#   P <id>      start of a profile
#   M <mode>    patch | generation
#   K <file>    keybox
#   B <value>   patchLevel.boot
#   A <entry>   one entry of apps: a package, pkg@user or uid:N

_teesim_to_ir() {
  _tti_file="$1"
  [ -f "$_tti_file" ] || { unset _tti_file; return 1; }
  awk '
    BEGIN {
      while ((getline line < ARGV[1]) > 0) raw = raw line "\n"
      close(ARGV[1])
      ARGV[1] = ""
      n = split_json(raw, tok)
      i = 1
      while (i <= n) {
        if (tok[i] == "\"profiles\"" && tok[i+1] == ":") {
          i += 2
          if (tok[i] != "{") { i++; continue }
          i++
          while (i <= n && tok[i] != "}") {
            if (tok[i] ~ /^"/) {
              id = unquote(tok[i]); i++
              if (tok[i] == ":") i++
              if (tok[i] != "{") continue
              print "P " id
              i = parse_profile(++i, tok, n)
              if (tok[i] == ",") i++
              continue
            }
            i++
          }
          break
        }
        i++
      }
    }

    function unquote(s) {
      gsub(/^"/, "", s); gsub(/"$/, "", s)
      gsub(/\\"/, "\"", s); gsub(/\\\\/, "\\", s)
      return s
    }

    function parse_profile(i, tok, n,   key, val) {
      while (i <= n && tok[i] != "}") {
        if (tok[i] !~ /^"/) { i++; continue }
        key = unquote(tok[i]); i++
        if (tok[i] == ":") i++
        if (key == "apps" && tok[i] == "[") {
          i++
          while (i <= n && tok[i] != "]") {
            if (tok[i] ~ /^"/) print "A " unquote(tok[i])
            i++
          }
          if (tok[i] == "]") i++
        } else if (key == "patchLevel" && tok[i] == "{") {
          i++
          while (i <= n && tok[i] != "}") {
            if (tok[i] ~ /^"/) {
              val = unquote(tok[i]); i++
              if (tok[i] == ":") i++
              if (tok[i] ~ /^"/) {
                if (val == "boot") print "B " unquote(tok[i])
                i++
              }
            } else i++
          }
          if (tok[i] == "}") i++
        } else if (tok[i] ~ /^"/) {
          val = unquote(tok[i]); i++
          if (key == "mode") print "M " val
          else if (key == "keybox") print "K " val
        } else if (tok[i] == "{" || tok[i] == "[") {
          i = skip_value(i, tok, n)
        } else i++
        if (tok[i] == ",") i++
      }
      if (tok[i] == "}") i++
      return i
    }

    function skip_value(i, tok, n,   depth, t) {
      t = tok[i]
      if (t == "{") {
        depth = 1; i++
        while (i <= n && depth > 0) {
          if (tok[i] == "{") depth++
          else if (tok[i] == "}") depth--
          i++
        }
        return i
      }
      if (t == "[") {
        depth = 1; i++
        while (i <= n && depth > 0) {
          if (tok[i] == "[") depth++
          else if (tok[i] == "]") depth--
          i++
        }
        return i
      }
      return i + 1
    }

    function split_json(s, out,   i, c, n, q, esc, buf) {
      n = 0; i = 1; buf = ""
      while (i <= length(s)) {
        c = substr(s, i, 1)
        if (c ~ /[ \t\r\n]/) { i++; continue }
        if (c == "\"" ) {
          q = "\""; esc = 0; i++
          while (i <= length(s)) {
            c = substr(s, i, 1)
            q = q c
            if (esc) esc = 0
            else if (c == "\\") esc = 1
            else if (c == "\"") { i++; break }
            i++
          }
          out[++n] = q
          continue
        }
        if (c ~ /[][{}:,]/) { out[++n] = c; i++; continue }
        buf = ""
        while (i <= length(s)) {
          c = substr(s, i, 1)
          if (c ~ /[][ \t\r\n{}:,]/) break
          buf = buf c; i++
        }
        if (buf != "") out[++n] = buf
      }
      return n
    }
  ' "$_tti_file"
  unset _tti_file
}

# $2 = optional profile id; when set, only that profile's apps are returned.
_teesim_read_apps() {
  _tra_file="$1" _tra_profile="${2:-}"
  [ -f "$_tra_file" ] && [ -s "$_tra_file" ] || { unset _tra_file _tra_profile; return 0; }
  if [ -n "$_tra_profile" ]; then
    _teesim_to_ir "$_tra_file" | awk -v prof="$_tra_profile" '
      /^P / { cur = substr($0, 3) }
      cur == prof && /^A / { print substr($0, 3) }
    ' | sort -u
  else
    _teesim_to_ir "$_tra_file" | awk '/^A / { print substr($0, 3) }' | sort -u
  fi
  unset _tra_file _tra_profile
}

_teesim_get_boot_patch() {
  _tgp_file="$1"
  [ -f "$_tgp_file" ] && [ -s "$_tgp_file" ] || return 1
  _tgp_val=$(_teesim_to_ir "$_tgp_file" | awk '
    /^P / { cur = substr($0, 3) }
    cur == "default" && /^B / { print substr($0, 3); exit }
  ') || _tgp_val=""
  case "$_tgp_val" in
    ""|*[!A-Za-z0-9_-]*) unset _tgp_file _tgp_val; return 1 ;;
  esac
  printf '%s\n' "$_tgp_val"
  unset _tgp_file _tgp_val
}

_teesim_keybox_path() {
  _tkp_name=$(_teesim_to_ir "$TEESIM_CONFIG" | awk '
    /^P / { cur = substr($0, 3) }
    cur == "default" && /^K / { print substr($0, 3); exit }
  ') || _tkp_name=""
  case "$_tkp_name" in
    *[!A-Za-z0-9._-]*) printf '%s\n' "$TEESIM_KEYBOX" ;;
    *.xml) printf '%s\n' "$TEESIM_DIR/$_tkp_name" ;;
    *) printf '%s\n' "$TEESIM_KEYBOX" ;;
  esac
  unset _tkp_name
}

_teesim_get_mode() {
  _tgm_file="$1"
  [ -f "$_tgm_file" ] && [ -s "$_tgm_file" ] || { printf 'patch\n'; return 0; }
  _tgm_val=$(_teesim_to_ir "$_tgm_file" | awk '
    /^P / { cur = substr($0, 3) }
    cur == "default" && /^M / { print substr($0, 3); exit }
  ') || _tgm_val=""
  case "$_tgm_val" in
    patch|generation) printf '%s\n' "$_tgm_val" ;;
    *) printf 'patch\n' ;;
  esac
  unset _tgm_file _tgm_val
}

_teesim_edit() {
  _te_cfg="$1"; shift
  if _te_out=$(CLASSPATH="${SPECTER_DEX:-$MODDIR/../deps/classes.dex}" \
    app_process / com.dpejoh.specter.TeesimConfig "$_te_cfg" \
    "$MODULES_BASE/teesim/config.default.json" \
    "${PACKAGES_LIST:-/data/system/packages.list}" "$@"); then
    [ -z "$_te_out" ] || log_w "TEESIM" "$_te_out"
    unset _te_cfg _te_out
  else
    log_e "TEESIM" "config.json left unchanged: $_te_out"
    unset _te_cfg _te_out
    return 1
  fi
}

_teesim_commit_apps() { _teesim_edit "$1" set-apps "$2"; }
_teesim_set_patch() { _teesim_edit "$1" set-patch "$2"; }
_teesim_set_mode() { _teesim_edit "$1" set-mode "$2"; }
_teesim_set_keybox() { _teesim_edit "$1" set-keybox "$2"; }
