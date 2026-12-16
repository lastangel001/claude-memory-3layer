#!/usr/bin/env bash
# bin/user-lines.sh — are the lines the user asked to keep still there?
#
#   user-lines.sh [check] [file...]     report marked lines that are gone or changed
#   user-lines.sh --accept <file...>    the user agreed: stop reporting them
#
# A line saved on the user's explicit request ends in `[user YYYY-MM-DD]`.
# Without files the check covers IDENTITY.md and every project.md under
# $CLAUDE_HOME/projects. `--accept` needs the files named: agreeing to a change
# is a decision about one file, not about all of memory.
#
# The SessionStart hook runs the same check for the two files it loads, and
# `vault-doctor.sh` runs it for all of them. See bin/lib/user-lines.sh for how
# the sidecar works.
#
# Exit: 0 nothing missing · 1 at least one marked line is gone or changed · 2 usage.

set -uo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/user-lines.sh
source "$_here/lib/user-lines.sh"

accept=""; files=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    check)     shift ;;
    --accept)  accept="accept"; shift ;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --)        shift; while [[ $# -gt 0 ]]; do files+=("$1"); shift; done ;;
    -*)        printf 'user-lines: unknown option %s\n' "$1" >&2; exit 2 ;;
    *)         files+=("$1"); shift ;;
  esac
done

if [[ ${#files[@]} -eq 0 ]]; then
  if [[ -n "$accept" ]]; then
    echo "user-lines: --accept needs the file(s) named" >&2
    exit 2
  fi
  [[ -f "$CLAUDE_HOME/memory/IDENTITY.md" || -f "$CLAUDE_HOME/memory/.IDENTITY.md.user-lines" ]] \
    && files+=("$CLAUDE_HOME/memory/IDENTITY.md")
  shopt -s nullglob dotglob
  for _f in "$CLAUDE_HOME"/projects/*/memory/project.md "$CLAUDE_HOME"/projects/*/memory/.project.md.user-lines; do
    [[ "$_f" == */.project.md.user-lines ]] && _f="${_f%/.project.md.user-lines}/project.md"
    _seen=0
    for _g in ${files[@]+"${files[@]}"}; do [[ "$_g" == "$_f" ]] && _seen=1; done
    [[ $_seen -eq 0 ]] && files+=("$_f")
  done
  shopt -u nullglob dotglob
fi

rc=0; total=0
_ul_count=0; _ul_missing=""   # set by _user_lines_check on every call
for _f in ${files[@]+"${files[@]}"}; do
  _user_lines_check "$_f" "$accept"
  total=$((total + _ul_count))
  if [[ -n "$_ul_missing" ]]; then
    rc=1
    _n=$(printf '%s\n' "$_ul_missing" | grep -c . || true)
    printf '%s: %s marked line(s) gone or changed:\n' "$_f" "$_n"
    printf '%s\n' "$_ul_missing" | sed 's/^/    /'
  elif [[ -n "$accept" ]]; then
    printf '%s: accepted (%s marked line(s) now)\n' "$_f" "$_ul_count"
  fi
done
if [[ $rc -eq 0 && -z "$accept" ]]; then
  printf 'user-lines: %s marked line(s) in %s file(s), none missing\n' "$total" "${#files[@]}"
fi
if [[ $rc -ne 0 ]]; then
  printf '\nPut the lines back, or - when the user agreed to the change - run:\n  bash %s --accept <file>\n' "$0"
fi
exit $rc
