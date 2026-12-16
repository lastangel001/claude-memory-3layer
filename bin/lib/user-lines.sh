#!/usr/bin/env bash
# bin/lib/user-lines.sh — sourced library: lines the user asked to keep.
#
# Usage: source "${CLAUDE_HOME}/bin/lib/user-lines.sh"
#   _user_lines_check <file> [accept]
#
# A line saved on the user's explicit request ends in `[user YYYY-MM-DD]`. The
# protocol forbids removing, rewording or archiving such a line without the
# user's permission. Nothing checked that until v6.25.0: a later rewrite, a
# prune or a /session-end could drop the line and nobody would know.
#
# The check keeps a sidecar next to the file — `<dir>/.<name>.user-lines` — that
# holds every marked line seen so far, verbatim. Verbatim and not a checksum:
# the report has to show WHAT is gone so it can be put back, and the sidecar
# lives in the same directory as the text it copies.
#
# After _user_lines_check returns:
#   $_ul_missing — marked lines that were there at an earlier check and are
#                  gone or changed now (newline-separated; empty when none)
#   $_ul_count   — marked lines in the file now
# A newly marked line is added to the sidecar. A missing line stays in it — and
# is reported on every check — until the file has it again or the check is run
# with `accept` (the user agreed to the change).
#
# Trailing whitespace and CR are ignored; everything else on the line counts.

_USER_LINE_RE='\[user [0-9]{4}-[0-9]{2}-[0-9]{2}\][[:space:]]*$'

_user_lines_sidecar() {
  local f="$1" dir name
  name="${f##*/}"
  dir="${f%/*}"
  [[ "$dir" == "$f" ]] && dir="."
  printf '%s/.%s.user-lines' "$dir" "$name"
}

# shellcheck disable=SC2034  # _ul_missing / _ul_count are read by the caller
_user_lines_check() {
  local f="$1" accept="${2:-}" side cur="" old="" line new
  _ul_missing=""; _ul_count=0
  side=$(_user_lines_sidecar "$f")
  [[ -f "$f" || -f "$side" ]] || return 0
  if [[ -f "$f" ]]; then
    cur=$(tr -d '\r' < "$f" 2>/dev/null | grep -E -- "$_USER_LINE_RE" | sed 's/[[:space:]]*$//' || true)
  fi
  [[ -f "$side" ]] && old=$(tr -d '\r' < "$side" 2>/dev/null || true)
  [[ -n "$cur" || -n "$old" ]] || return 0

  if [[ -n "$cur" ]]; then
    while IFS= read -r line; do [[ -n "$line" ]] && _ul_count=$((_ul_count + 1)); done <<< "$cur"
  fi
  if [[ -n "$old" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      case $'\n'"$cur"$'\n' in
        *$'\n'"$line"$'\n'*) ;;
        *) _ul_missing="${_ul_missing}${_ul_missing:+$'\n'}${line}" ;;
      esac
    done <<< "$old"
  fi

  if [[ "$accept" == "accept" ]]; then
    new="$cur"
    _ul_missing=""
  else
    new="${cur}${cur:+${_ul_missing:+$'\n'}}${_ul_missing}"
  fi
  if [[ "$new" != "$old" ]]; then
    if [[ -n "$new" ]]; then
      printf '%s\n' "$new" > "$side" 2>/dev/null || true
    else
      rm -f "$side" 2>/dev/null || true
    fi
  fi
  return 0
}
