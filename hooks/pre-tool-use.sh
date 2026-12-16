#!/usr/bin/env bash
# PreToolUse hook — refuses to write a secret into a memory file.
#
# `<private>` and `.claude-private` work when the author marks the secret. This
# stops the one nobody marked: a key pasted into SESSION.md, a token in a
# gotcha, a password in project.md. Memory files are plain text that /recall
# searches, and repo docs get committed.
#
# Covered: Write, Edit, MultiEdit whose target is a memory file, and Bash /
# PowerShell commands that name one. Memory files: SESSION.md, IDENTITY.md,
# project.md, compact-snapshot.md, anything under a memory/ directory,
# .claude-docs/, CLAUDE.md, AGENTS.md.
#
# Output: on a finding, JSON with permissionDecision "deny" and a reason that
# names the KIND of secret (never the value) and what to write instead.
# Otherwise nothing — the call goes on through the normal permission flow.
#
# Cost discipline: this runs before every Write / Edit / Bash / PowerShell
# call, synchronously. Two pure-bash gates (a memory file named in the event;
# the tool) exit before anything is spawned. The scan itself is grep + bash.
#
# Fail-closed where it matters, fail-open where it must:
#   - Edit / MultiEdit need a JSON parser to scan only the NEW text (the old
#     text may hold the very secret being removed). With no working python3,
#     node or jq the whole event is scanned instead — an edit that removes a
#     secret may then be refused; the reason says how to proceed.
#   - The hook's own failure (ERR trap) lets the call through and is journaled:
#     a broken guard must not stop work.
#
# Not flagged: a line carrying `secret-scan:allow`; in SESSION.md, a value
# inside <private>…</private> (session-start.sh strips those).
# CLAUDE_MEMORY_GUARD=off turns the hook off.

set -euo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"

case "${CLAUDE_MEMORY_GUARD:-on}" in off|OFF|0) exit 0 ;; esac

input=""
if [[ ! -t 0 ]]; then
  IFS= read -r -d '' -t 3 input || true
fi
[[ -n "$input" ]] || exit 0

# --- Gate 1: a memory file is named somewhere in the event (pure bash) ---
# A Windows path arrives JSON-escaped: C:\\Users\\u\\memory\\x.md.
case "$input" in
  *SESSION.md*|*IDENTITY.md*|*project.md*|*compact-snapshot.md*|*/memory/*|*'\\memory\\'*|*.claude-docs*|*CLAUDE.md*|*AGENTS.md*) ;;
  *) exit 0 ;;
esac

# --- Gate 2: tool name (pure bash) ---
_tn_re='"tool_name"[[:space:]]*:[[:space:]]*"([A-Za-z_]+)"'
tool_name=""
[[ "$input" =~ $_tn_re ]] && tool_name="${BASH_REMATCH[1]}"
case "$tool_name" in
  Write|Edit|MultiEdit|Bash|PowerShell) ;;
  *) exit 0 ;;
esac

# shellcheck source=../bin/lib/diag.sh
[[ -f "${CLAUDE_HOME}/bin/lib/diag.sh" ]] && source "${CLAUDE_HOME}/bin/lib/diag.sh"

_hook_error() {
  echo "[$(date -Iseconds)] PreToolUse ERROR rc=$1 line=$2" \
    >> "$CLAUDE_HOME/debug/hook-trace.log" 2>/dev/null || :
  declare -F _diag >/dev/null 2>&1 && _diag PreToolUse failed "line=$2 rc=$1"
  exit 0
}
trap '_hook_error $? "${BASH_LINENO[0]}"' ERR

[[ -f "${CLAUDE_HOME}/bin/lib/secret-patterns.sh" && -f "${CLAUDE_HOME}/bin/lib/slug.sh" ]] || exit 0
# shellcheck source=../bin/lib/slug.sh
source "${CLAUDE_HOME}/bin/lib/slug.sh"
# shellcheck source=../bin/lib/secret-patterns.sh
source "${CLAUDE_HOME}/bin/lib/secret-patterns.sh"

private_ok=0
what="the text for a memory file"
case "$tool_name" in
  Write|Edit|MultiEdit)
    fp=$(_json_path_field "$input" file_path)
    case "$fp" in
      */SESSION.md|SESSION.md) private_ok=1 ;;
      */IDENTITY.md|*/project.md|*/compact-snapshot.md|*/memory/*.md) ;;
      */.claude-docs/*|.claude-docs/*|*/CLAUDE.md|CLAUDE.md|*/AGENTS.md|AGENTS.md) ;;
      *) exit 0 ;;
    esac
    ;;
  *)
    what="a command that names a memory file"
    [[ "$input" == *SESSION.md* ]] && private_ok=1
    ;;
esac

# JSON string escapes -> text, enough for a line-based scan of the raw event.
_unescape() { awk '{ gsub(/\\n/, "\n"); gsub(/\\"/, "\""); gsub(/\\\//, "/"); print }'; }

findings=""
parsed=0
if [[ "$tool_name" == "Edit" || "$tool_name" == "MultiEdit" ]]; then
  # shellcheck source=../bin/lib/validate-json.sh
  source "${CLAUDE_HOME}/bin/lib/validate-json.sh"
  new_text=""
  case "$(_json_parser || true)" in
    python3)
      new_text=$(printf '%s' "$input" | python3 -c '
import sys, json
try:
    t = json.load(sys.stdin).get("tool_input", {}) or {}
    parts = [t.get("new_string") or ""]
    parts += [(e or {}).get("new_string") or "" for e in (t.get("edits") or [])]
    sys.stdout.write("\x01" + "\n".join(parts))
except Exception:
    pass
' 2>/dev/null || true) ;;
    node)
      new_text=$(printf '%s' "$input" | node -e '
let s = "";
process.stdin.on("data", (d) => (s += d));
process.stdin.on("end", () => {
  try {
    const t = JSON.parse(s).tool_input || {};
    const parts = [t.new_string || ""];
    for (const e of t.edits || []) parts.push((e && e.new_string) || "");
    process.stdout.write("\x01" + parts.join("\n"));
  } catch (e) {}
});
' 2>/dev/null || true) ;;
    jq)
      new_text=$(printf '%s' "$input" | jq -r '"\u0001" + ([.tool_input.new_string // ""] + [(.tool_input.edits // [])[] | (.new_string // "")] | join("\n"))' 2>/dev/null || true) ;;
  esac
  if [[ "$new_text" == $'\x01'* ]]; then
    parsed=1
    findings=$(printf '%s' "${new_text#$'\x01'}" | _secret_scan_stream new "$private_ok" || true)
  fi
fi
if [[ $parsed -eq 0 ]]; then
  findings=$(printf '%s' "$input" | _unescape | _secret_scan_stream new "$private_ok" || true)
fi
[[ -n "$findings" ]] || exit 0

# Kinds only — distinct, in order of appearance. Never the value.
kinds=""
while IFS= read -r _f; do
  _k="${_f##*: }"
  [[ -n "$_k" ]] || continue
  case ", ${kinds}, " in *", ${_k}, "*) ;; *) kinds="${kinds}${kinds:+, }${_k}" ;; esac
done <<< "$findings"
kinds="${kinds//[^a-z, -]/}"

_extra=""
if [[ $parsed -eq 0 && ( "$tool_name" == "Edit" || "$tool_name" == "MultiEdit" ) ]]; then
  _extra=" No JSON parser is available here, so the text being replaced was scanned too: if this edit REMOVES the secret, make it with a Write of the whole corrected file."
fi
declare -F _diag >/dev/null 2>&1 && _diag PreToolUse ok "denied tool=${tool_name} kinds=${kinds//, /+}"
echo "[$(date -Iseconds)] PreToolUse denied ${tool_name}: ${kinds}" >> "$CLAUDE_HOME/debug/hook-trace.log" 2>/dev/null || true

printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"MEMORY GUARD: refused. %s holds what looks like a secret (%s). Memory files are plain text that /recall searches, and repo docs get committed. Write the name of the environment variable, or the path of the file that holds the value, instead. A value needed only in this session goes inside <private>...</private> in SESSION.md. If this is a false positive, end that line with secret-scan:allow.%s Nothing was written."}}\n' \
  "${what^}" "$kinds" "$_extra"
exit 0
