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
    if [[ -n "$fp" ]]; then
      case "$fp" in
        */SESSION.md|SESSION.md) private_ok=1 ;;
        */IDENTITY.md|*/project.md|*/compact-snapshot.md|*/memory/*.md) ;;
        */.claude-docs/*|.claude-docs/*|*/CLAUDE.md|CLAUDE.md|*/AGENTS.md|AGENTS.md) ;;
        *) exit 0 ;;
      esac
    elif [[ "$input" != *'"file_path"'* ]]; then
      exit 0
    fi
    # A path it could not read (an escape it does not take) is not "no memory
    # file": gate 1 already saw a memory name in the event, so the text is
    # scanned, with no <private> allowance and no marked-line check.
    ;;
  *)
    what="a command that names a memory file"
    [[ "$input" == *SESSION.md* ]] && private_ok=1
    ;;
esac

# JSON string escapes -> text, enough for a line-based scan of the raw event.
_unescape() { awk '{ gsub(/\\n/, "\n"); gsub(/\\"/, "\""); gsub(/\\\//, "/"); print }'; }

# The "command" field of a Bash / PowerShell event, unescaped and lowercased,
# into $cmd. The description and other fields are prose and stay out.
_shell_cmd() {
  local cmd_re='"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
  [[ "$input" =~ $cmd_re ]] || return 1
  cmd=$(printf '%s\n' "${BASH_REMATCH[1]}" | _unescape)
  cmd="${cmd,,}"
}

# --- A command that only reads memory files passes unscanned — v6.30.0 ------
# Gate 1 fires on a memory file named anywhere in the event, so `wc -l
# SESSION.md; echo <token> > /tmp/x` used to be refused for a value that never
# reaches memory. The command is cut into parts at | ; & and line ends; every
# part that names a memory file must start with a known reader and hold no
# ">" (2>/dev/null and 2>&1 aside) and no command substitution. A heredoc,
# a process substitution, a backtick or an interpreter anywhere in the command
# means the parts are not plain commands, so the whole call is scanned. So is
# anything else — an unknown command, `cd` into a memory folder, `sed -i`,
# a `git` subcommand outside the list: unknown means scan.
_reads_only() {
  local cmd seg w sub
  _shell_cmd || return 1
  # Output thrown away is not a write: 2>/dev/null, >$null, 2>&1.
  cmd=$(printf '%s\n' "$cmd" | sed -E 's#[0-9]*>>?[[:space:]]*(/dev/null|\$null)([[:space:]]|$)# #g; s#[0-9]*>&[0-9-]# #g')
  case "$cmd" in *'<<'*|*'<('*|*'>('*|*'`'*) return 1 ;; esac
  local interp_re='(^|[^a-z0-9_.-])(python[0-9.]*|py|node|deno|perl|ruby|php|pwsh|powershell|bash|sh|zsh|cmd|invoke-expression|iex)([^a-z0-9_-]|$)'
  [[ "$cmd" =~ $interp_re ]] && return 1
  local mem_re='session\.md|identity\.md|project\.md|compact-snapshot\.md|[/\\]memory[/\\]|\.claude-docs|claude\.md|agents\.md'
  local sed_i_re='(^|[[:space:]])(-[a-z]*i[^[:space:]]*|--in-place[^[:space:]]*)([[:space:]]|$)'
  local sed_w_re="(^|[;/[:space:]'\"])w[[:space:]]"
  local assign_re='^[a-z_][a-z0-9_]*=\$\((.*)$'
  while IFS= read -r seg; do
    [[ "$seg" =~ $mem_re ]] || continue
    [[ "$seg" == *'>'* ]] && return 1
    seg="${seg#"${seg%%[![:space:]({!]*}"}"
    [[ "$seg" =~ $assign_re ]] && seg="${BASH_REMATCH[1]}"
    [[ "$seg" == *'$('* ]] && return 1
    seg="${seg#"${seg%%[![:space:]({!]*}"}"
    w="${seg%%[[:space:]]*}"
    case "$w" in
      cat|head|tail|wc|grep|egrep|fgrep|rg|ls|stat|diff|file|test|'['|'[['|less|more|cut|echo|printf|realpath|dirname|basename|readlink|md5sum|sha256sum) ;;
      git)
        sub="${seg#git}"; sub="${sub#"${sub%%[![:space:]]*}"}"; sub="${sub%%[[:space:]]*}"
        case "$sub" in
          status|diff|log|show|blame|ls-files|grep|add|commit|restore|checkout) ;;
          *) return 1 ;;
        esac ;;
      sed|awk) [[ "$seg" =~ $sed_i_re || "$seg" =~ $sed_w_re ]] && return 1 ;;
      get-content|gc|type|select-string|sls|test-path|get-item|gi|get-childitem|gci|dir|measure-object|resolve-path|get-filehash) ;;
      *) return 1 ;;
    esac
  done < <(printf '%s\n' "$cmd" | tr '|;&' '\n\n\n')
  return 0
}
case "$tool_name" in Bash|PowerShell) _reads_only && exit 0 ;; esac

# --- Lines the user asked to keep ([user YYYY-MM-DD]) — v6.28.0 ---------------
# A call that would drop one is answered with permissionDecision "ask": the
# user sees what goes and decides. The sidecar check (bin/lib/user-lines.sh)
# still reports after the fact what got through.
#   Write            — every marked line of the current file must be in `content`
#   Edit / MultiEdit — the edits are applied to the current file (replace_all
#                      honoured) and every marked line must survive; needs
#                      python3 or node, else the call passes as before
#   Bash / PowerShell — an overwrite of project.md or IDENTITY.md asks, whether
#                      or not the file holds marked lines (the path cannot be
#                      resolved from the command text); an append passes
# shellcheck source=../bin/lib/user-lines.sh
[[ -f "${CLAUDE_HOME}/bin/lib/user-lines.sh" ]] && source "${CLAUDE_HOME}/bin/lib/user-lines.sh"
[[ -n "${_USER_LINE_RE:-}" ]] || _USER_LINE_RE='\[user [0-9]{4}-[0-9]{2}-[0-9]{2}\][[:space:]]*$'

# Text -> JSON string body. The pattern and the replacement are quoted: an
# unquoted backslash from a variable is not taken literally there (bash 5.2).
_json_esc() {
  local s="$1" bs='\' q='"' tab=$'\t' nl=$'\n' esc_nl='\n'
  s=${s//"$bs"/"$bs$bs"}
  s=${s//"$q"/"$bs$q"}
  s=${s//"$tab"/ }
  s=${s//"$nl"/"$esc_nl"}
  printf '%s' "$s"
}

_ask() {  # $1 = reason (plain text), $2 = journal note
  declare -F _diag >/dev/null 2>&1 && _diag PreToolUse ok "asked tool=${tool_name} $2"
  echo "[$(date -Iseconds)] PreToolUse asked ${tool_name}: $2" >> "$CLAUDE_HOME/debug/hook-trace.log" 2>/dev/null || true
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$(_json_esc "$1")"
}

# The text the file would hold after this Write / Edit / MultiEdit, prefixed
# with \x01; nothing when it cannot be told (no parser, an edit that would not
# apply). The event and the file go to the interpreter on stdin, split by NUL:
# no path is passed to a Windows-native program.
_text_after() {
  local fp="$1" parser
  if ! declare -F _json_parser >/dev/null 2>&1; then
    # shellcheck source=../bin/lib/validate-json.sh
    [[ -f "${CLAUDE_HOME}/bin/lib/validate-json.sh" ]] && source "${CLAUDE_HOME}/bin/lib/validate-json.sh"
  fi
  declare -F _json_parser >/dev/null 2>&1 || return 0
  parser=$(_json_parser || true)
  case "$parser" in
    python3)
      { printf '%s' "$input"; printf '\0'; cat "$fp"; } | GUARD_TOOL="$tool_name" python3 -c '
import json, os, sys
raw = sys.stdin.buffer.read()
ev, _, cur = raw.partition(b"\0")
try:
    t = json.loads(ev.decode("utf-8")).get("tool_input", {}) or {}
    cur = cur.decode("utf-8", "replace").replace("\r", "")
    tool = os.environ.get("GUARD_TOOL", "")
    if tool == "Write":
        out = t.get("content")
        if not isinstance(out, str):
            sys.exit(0)
    else:
        out = cur
        for e in ([t] if tool == "Edit" else (t.get("edits") or [])):
            e = e or {}
            old = (e.get("old_string") or "").replace("\r", "")
            new = (e.get("new_string") or "").replace("\r", "")
            if not old or old not in out:
                sys.exit(0)
            out = out.replace(old, new) if e.get("replace_all") else out.replace(old, new, 1)
    sys.stdout.buffer.write(b"\x01" + out.encode("utf-8"))
except Exception:
    pass
' 2>/dev/null || true ;;
    node)
      { printf '%s' "$input"; printf '\0'; cat "$fp"; } | GUARD_TOOL="$tool_name" node -e '
const chunks = [];
process.stdin.on("data", (d) => chunks.push(d));
process.stdin.on("end", () => {
  try {
    const buf = Buffer.concat(chunks);
    const i = buf.indexOf(0);
    if (i < 0) return;
    const t = JSON.parse(buf.subarray(0, i).toString("utf8")).tool_input || {};
    const cur = buf.subarray(i + 1).toString("utf8").replace(/\r/g, "");
    const tool = process.env.GUARD_TOOL || "";
    let out;
    if (tool === "Write") {
      if (typeof t.content !== "string") return;
      out = t.content;
    } else {
      out = cur;
      for (let e of tool === "Edit" ? [t] : t.edits || []) {
        e = e || {};
        const old = (e.old_string || "").replace(/\r/g, "");
        const nw = (e.new_string || "").replace(/\r/g, "");
        const at = out.indexOf(old);
        if (!old || at < 0) return;
        out = e.replace_all ? out.split(old).join(nw) : out.slice(0, at) + nw + out.slice(at + old.length);
      }
    }
    process.stdout.write("\x01" + out);
  } catch (e) {}
});
' 2>/dev/null || true ;;
    jq)
      # Write only: applying an Edit needs literal replacement, jq has regexes.
      [[ "$tool_name" == "Write" ]] || return 0
      printf '%s' "$input" | jq -r '"\u0001" + (.tool_input.content // "")' 2>/dev/null || true ;;
  esac
}

_user_lines_guard() {
  local marked after line lost="" n=0 shown="" k=0
  case "$tool_name" in
    Write|Edit|MultiEdit)
      [[ -n "${fp:-}" && -f "$fp" ]] || return 0
      marked=$(tr -d '\r' < "$fp" 2>/dev/null | grep -E -- "$_USER_LINE_RE" | sed 's/[[:space:]]*$//' || true)
      [[ -n "$marked" ]] || return 0
      after=$(_text_after "$fp")
      [[ "$after" == $'\x01'* ]] || return 0
      after=$(printf '%s\n' "${after#$'\x01'}" | tr -d '\r' | sed 's/[[:space:]]*$//')
      while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        case $'\n'"$after"$'\n' in
          *$'\n'"$line"$'\n'*) ;;
          *) n=$((n + 1)); lost="${lost}${lost:+$'\n'}${line}" ;;
        esac
      done <<< "$marked"
      [[ $n -gt 0 ]] || return 0
      while IFS= read -r line; do
        k=$((k + 1))
        if [[ $k -gt 3 ]]; then shown="${shown}"$'\n'"  (and $((n - 3)) more)"; break; fi
        shown="${shown}"$'\n'"  ${line}"
      done <<< "$lost"
      _ask "MEMORY GUARD: this ${tool_name} removes or changes ${n} line(s) the user asked to keep (they end in [user YYYY-MM-DD]) in ${fp}:${shown}"$'\n'"Allow only if the user agreed to this change; then run: bash ~/.claude/bin/user-lines.sh --accept ${fp}  (otherwise every session start reports the line as missing). To keep the line, deny and redo the edit without touching it." \
        "user-lines=${n}"
      ;;
    Bash|PowerShell)
      local cmd seg hit=""
      _shell_cmd || return 0
      local name_re='(^|[/\\"'"'"'[:space:]=:])(project|identity)\.md(["'"'"'[:space:]]|$)'
      local redir_re='(^|[^>])>[[:space:]]*[^[:space:]<>]*(project|identity)\.md(["'"'"'[:space:]]|$)'
      local sed_i_re='(^|[[:space:](])sed[[:space:]](.*[[:space:]])?(-[a-z]*i[^[:space:]]*|--in-place[^[:space:]]*)([[:space:]]|$)'
      local tee_re='(^|[[:space:](])tee([[:space:]]|$)'
      local tee_a_re='[[:space:]](-[a-z]*a[a-z]*|--append)([[:space:]]|$)'
      local set_re='(^|[[:space:](])set-content([[:space:]]|$)'
      local out_re='(^|[[:space:](])out-file([[:space:]]|$)'
      while IFS= read -r seg; do
        [[ "$seg" =~ $name_re ]] || continue
        if [[ "$seg" =~ $redir_re ]]; then hit="a > redirect"; break; fi
        if [[ "$seg" =~ $sed_i_re ]]; then hit="sed -i"; break; fi
        if [[ "$seg" =~ $tee_re && ! "$seg" =~ $tee_a_re ]]; then hit="tee without -a"; break; fi
        if [[ "$seg" =~ $set_re ]]; then hit="Set-Content"; break; fi
        if [[ "$seg" =~ $out_re && "$seg" != *-append* ]]; then hit="Out-File without -Append"; break; fi
      done < <(printf '%s\n' "$cmd" | tr '|;&' '\n\n\n')
      [[ -n "$hit" ]] || return 0
      _ask "MEMORY GUARD: this command overwrites project.md or IDENTITY.md (${hit}). Such a file may hold lines the user asked to keep (they end in [user YYYY-MM-DD]); an overwrite drops every one the new text does not carry. Prefer an append (>>, tee -a, Add-Content, Out-File -Append) or an Edit. Allow only if the user agreed; if a marked line went, run afterwards: bash ~/.claude/bin/user-lines.sh --accept <file>." \
        "overwrite"
      ;;
  esac
  return 0
}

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
if [[ -z "$findings" ]]; then
  _user_lines_guard
  exit 0
fi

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
