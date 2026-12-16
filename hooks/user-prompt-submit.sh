#!/usr/bin/env bash
# UserPromptSubmit hook — tells a session that has written nothing.
#
# A session that reaches its third request with no write to SESSION.md is told
# so, once. Why: compaction gives no warning, and the PreCompact snapshot keeps
# the last user turns — not the decisions. A long session that never wrote
# leaves only the summary. Commits cannot be the signal (the session that lost
# the most made none); the turn count can.
#
# Output: JSON with hookSpecificOutput.additionalContext on the one prompt that
# crosses the threshold; nothing on every other prompt. The hook never blocks a
# prompt and never fails one: any error exits 0 silently.
#
# State (per session, removed after 7 days by session-start.sh):
#   $CLAUDE_HOME/debug/turns/<session-id>         "<count> <done>"
#   $CLAUDE_HOME/debug/turns/<session-id>.start   empty; its mtime marks the
#       session's first prompt. "Has written" = SESSION.md is newer than it.
#       post-tool-use.sh moves the marker forward after its own append to
#       SESSION.md, so an auto-captured line does not count as a write.
#
# Cost discipline: this runs on every prompt. Pure bash — no interpreter, no
# subprocess on the common path. Once the session has written, or has been
# told, the hook exits on its second line of work.
#
# CLAUDE_MEMORY_NUDGE_TURNS: the request number that triggers it (default 3);
# 0 turns the hook off.

set -euo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"

_threshold="${CLAUDE_MEMORY_NUDGE_TURNS:-3}"
[[ "$_threshold" =~ ^[0-9]+$ ]] || _threshold=3
[[ "$_threshold" -eq 0 ]] && exit 0

_in=""
if [[ ! -t 0 ]]; then
  IFS= read -r -d '' -t 3 _in || true
fi
[[ -n "$_in" ]] || exit 0

_hook_error() {
  echo "[$(date -Iseconds)] UserPromptSubmit ERROR rc=$1 line=$2" \
    >> "$CLAUDE_HOME/debug/hook-trace.log" 2>/dev/null || :
  declare -F _diag >/dev/null 2>&1 && _diag UserPromptSubmit failed "line=$2 rc=$1"
  exit 0
}
trap '_hook_error $? "${BASH_LINENO[0]}"' ERR

[[ -f "${CLAUDE_HOME}/bin/lib/slug.sh" ]] || exit 0
# shellcheck source=../bin/lib/slug.sh
source "${CLAUDE_HOME}/bin/lib/slug.sh"

_sid=$(_session_id_from_json "$_in")
[[ -n "$_sid" ]] || exit 0

_dir="$CLAUDE_HOME/debug/turns"
_state="$_dir/$_sid"
_start="$_dir/$_sid.start"

_count=0; _done=0
if [[ -f "$_state" ]]; then
  read -r _count _done < "$_state" || true
  [[ "$_count" =~ ^[0-9]+$ ]] || _count=0
  # Already told, or already writing: nothing left to do for this session.
  [[ "$_done" == "1" ]] && exit 0
fi

if [[ ! -f "$_start" ]]; then
  mkdir -p "$_dir" 2>/dev/null || exit 0
  : > "$_start" 2>/dev/null || exit 0
fi
_count=$((_count + 1))

_resolve_project "$_in"
# shellcheck disable=SC2154  # project_dir set by sourced _resolve_project
_session_file="${project_dir}/memory/SESSION.md"

if [[ -f "$_session_file" && "$_session_file" -nt "$_start" ]]; then
  printf '%s 1\n' "$_count" > "$_state" 2>/dev/null || true
  exit 0
fi
if [[ "$_count" -lt "$_threshold" ]]; then
  printf '%s 0\n' "$_count" > "$_state" 2>/dev/null || true
  exit 0
fi
printf '%s 1\n' "$_count" > "$_state" 2>/dev/null || true

_path=$(_native_path "$_session_file")
_path="${_path//\\/\\\\}"
_path="${_path//\"/\\\"}"
_path="${_path//[$'\001'-$'\037']/}"
# shellcheck source=../bin/lib/diag.sh
[[ -f "${CLAUDE_HOME}/bin/lib/diag.sh" ]] && source "${CLAUDE_HOME}/bin/lib/diag.sh"
declare -F _diag >/dev/null 2>&1 && _diag UserPromptSubmit ok "nudged turn=${_count} sid=${_sid:0:8}"

printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"MEMORY CHECK (said once): this is request %s of this session and nothing has been written to SESSION.md since it began. Compaction gives no warning, and the pre-compaction snapshot keeps the last user turns, not your decisions. If this is substantive work, write SESSION.md now — goal, state, decisions with their reasons — at %s. If it is a short question-and-answer session, ignore this."}}\n' \
  "$_count" "$_path"
exit 0
