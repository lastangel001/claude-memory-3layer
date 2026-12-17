#!/usr/bin/env bash
# doctor.sh — post-install health check for claude-memory-3layer.
#
# Usage:
#   bash ~/.claude/bin/doctor.sh          # check current install
#   CLAUDE_HOME=/custom/path bash doctor  # check custom install location
#
# Exits 0 if all critical checks pass; 1 if any critical check fails.

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"

# Shared JSON validator (python3 → node → jq).
# shellcheck source=lib/validate-json.sh
source "${CLAUDE_HOME}/bin/lib/validate-json.sh"

pass=0
fail=0
warn=0

ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; ((pass++)); }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*"; ((fail++)); }
warn() { printf '  \033[33m?\033[0m %s\n' "$*"; ((warn++)); }

say()  { printf '%s\n' "$*"; }

say ""
say "=== claude-memory-3layer doctor ==="
say "CLAUDE_HOME: $CLAUDE_HOME"
say ""

# ─────────────────────────────────────────────
# 0. Installed version + source
# ─────────────────────────────────────────────
say "Version:"
vf="$CLAUDE_HOME/.memory-version"
sf="$CLAUDE_HOME/.memory-source"
if [[ -f "$vf" ]]; then
  ok "Installed: $(tr -d '\r\n' < "$vf")"
else
  warn ".memory-version not found — run install.sh to register"
fi
if [[ -f "$sf" ]]; then
  _src_path=$(tr -d '\r\n' < "$sf")
  if [[ -d "$_src_path" ]]; then
    ok "Source: $_src_path"
  else
    warn "Source path missing: $_src_path (repo moved? re-clone and reinstall)"
  fi
else
  warn ".memory-source not found — run install.sh to register (update.sh won't work)"
fi
say ""

# ─────────────────────────────────────────────
# 1. Hook files
# ─────────────────────────────────────────────
say "Hook files:"
for h in session-start.sh pre-compact.sh post-tool-use.sh user-prompt-submit.sh pre-tool-use.sh; do
  f="$CLAUDE_HOME/hooks/$h"
  if [[ ! -f "$f" ]]; then
    fail "$f — NOT FOUND (run install.sh)"
  elif [[ ! -x "$f" ]]; then
    fail "$f — not executable (run: chmod +x $f)"
  elif ! bash -n "$f" 2>/dev/null; then
    fail "$f — syntax error (run: bash -n $f)"
  else
    ok "$f"
  fi
done
say ""

# ─────────────────────────────────────────────
# 2. settings.json — hooks registered
# ─────────────────────────────────────────────
say "settings.json:"
sf="$CLAUDE_HOME/settings.json"
if [[ ! -f "$sf" ]]; then
  fail "$sf — NOT FOUND (run install.sh)"
else
  # Validate JSON (shared lib feeds contents via stdin — Windows-native
  # node/python can't resolve MSYS '/c/...' path args, false "invalid JSON").
  _validate_json_file "$sf"; json_rc=$?
  if [[ $json_rc -eq 0 ]]; then
    ok "$sf valid JSON"
  elif [[ $json_rc -eq 1 ]]; then
    fail "$sf invalid JSON — Claude Code will ignore all hooks"
  else
    warn "$sf JSON not validated (python3/node/jq not found)"
  fi

  # Check each hook is registered
  for hook in SessionStart PreCompact PostToolUse UserPromptSubmit PreToolUse; do
    if grep -q "\"$hook\"" "$sf" 2>/dev/null; then
      ok "$hook registered"
    else
      fail "$hook NOT in settings.json (merge from settings.snippet.json)"
    fi
  done

  # Duplicate hook registration — the same command wired more than once for
  # one event (repeated installs/merges) doubles token cost + execution every
  # session, invisibly. Needs a JSON parser to walk the structure.
  dup_report=""
  if _cmd_runs python3; then
    dup_report=$(python3 - "$sf" <<'PYEOF' 2>/dev/null || true
import sys, json
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
for event, groups in (d.get("hooks") or {}).items():
    seen = {}
    for grp in groups:
        for h in grp.get("hooks", []):
            c = h.get("command", "")
            if c:
                seen[c] = seen.get(c, 0) + 1
    for c, n in seen.items():
        if n > 1:
            print(f"{event}: {c} (x{n})")
PYEOF
)
  elif _cmd_runs node; then
    dup_report=$(node - "$sf" <<'JSEOF' 2>/dev/null || true
const fs = require('fs');
let d; try { d = JSON.parse(fs.readFileSync(process.argv[2], 'utf8')); } catch(e) { process.exit(0); }
for (const [event, groups] of Object.entries(d.hooks || {})) {
  const seen = {};
  for (const grp of groups) for (const h of (grp.hooks || [])) {
    const c = h.command || ''; if (c) seen[c] = (seen[c] || 0) + 1;
  }
  for (const [c, n] of Object.entries(seen)) if (n > 1) console.log(`${event}: ${c} (x${n})`);
}
JSEOF
)
  fi
  if [[ -n "$dup_report" ]]; then
    warn "Duplicate hook registrations (double token cost + execution per event):"
    while IFS= read -r _d; do [[ -n "$_d" ]] && warn "  $_d"; done <<< "$dup_report"
  else
    ok "No duplicate hook registrations"
  fi
fi
say ""

# ─────────────────────────────────────────────
# 2b. Installed hooks — CRLF + dynamic self-test
# ─────────────────────────────────────────────
say "Installed hooks runtime:"
# CRLF check — install.sh copies working-tree files verbatim; a CRLF-contaminated
# Windows checkout installs CRLF hooks. A stray \r either kills strict bash or
# mangles output silently (hooks swallow errors by design).
_crlf_found=0
for h in "$CLAUDE_HOME/hooks/"*.sh "$CLAUDE_HOME/bin/"*.sh "$CLAUDE_HOME/bin/lib/"*.sh; do
  [[ -f "$h" ]] || continue
  if grep -q $'\r' "$h" 2>/dev/null; then
    fail "$(basename "$h") has CRLF line endings — run: dos2unix '$h' (or re-checkout with LF)"
    _crlf_found=1
  fi
done
[[ $_crlf_found -eq 0 ]] && ok "No CRLF line endings in installed scripts"

# Dynamic self-test — run the INSTALLED session-start.sh in a throwaway
# CLAUDE_HOME/cwd and assert exit 0 + valid JSON output. bats covers the repo
# copy; this catches a broken runtime copy (bad merge, partial install, CRLF).
ss="$CLAUDE_HOME/hooks/session-start.sh"
if [[ -x "$ss" ]]; then
  _tmp_home=$(mktemp -d 2>/dev/null || echo "")
  _tmp_cwd=$(mktemp -d 2>/dev/null || echo "")
  if [[ -n "$_tmp_home" && -n "$_tmp_cwd" ]]; then
    mkdir -p "$_tmp_home/bin/lib" "$_tmp_home/debug" "$_tmp_home/logs" "$_tmp_home/projects"
    cp "$CLAUDE_HOME/bin/lib/"*.sh "$_tmp_home/bin/lib/" 2>/dev/null || true
    _out=$( cd "$_tmp_cwd" && CLAUDE_HOME="$_tmp_home" bash "$ss" 2>/dev/null </dev/null ); _rc=$?
    if [[ $_rc -eq 0 ]] && printf '%s' "$_out" | _validate_json_stream; then
      ok "session-start.sh runs clean (exit 0, valid JSON)"
    else
      fail "session-start.sh self-test FAILED (rc=$_rc or invalid JSON) — runtime copy broken, reinstall"
    fi
    rm -rf "$_tmp_home" "$_tmp_cwd"
  else
    warn "session-start.sh self-test skipped (mktemp unavailable)"
  fi
else
  warn "session-start.sh not executable — self-test skipped"
fi

# post-tool-use.sh self-test — feed a canned event on stdin, assert exit 0.
ptu="$CLAUDE_HOME/hooks/post-tool-use.sh"
if [[ -x "$ptu" ]]; then
  _tmp_home2=$(mktemp -d 2>/dev/null || echo "")
  if [[ -n "$_tmp_home2" ]]; then
    mkdir -p "$_tmp_home2/bin/lib" "$_tmp_home2/debug"
    cp "$CLAUDE_HOME/bin/lib/"*.sh "$_tmp_home2/bin/lib/" 2>/dev/null || true
    printf '{"tool_name":"Read","tool_input":{"file_path":"/x"}}' \
      | CLAUDE_HOME="$_tmp_home2" bash "$ptu" >/dev/null 2>&1; _rc2=$?
    if [[ $_rc2 -eq 0 ]]; then
      ok "post-tool-use.sh runs clean (exit 0 on canned event)"
    else
      fail "post-tool-use.sh self-test FAILED (rc=$_rc2) — runtime copy broken, reinstall"
    fi
    rm -rf "$_tmp_home2"
  fi
fi

# pre-tool-use.sh self-test — the write guard must let a clean write through
# and refuse one that carries a secret. The sample is assembled at run time so
# this file never holds a key-shaped string.
ptg="$CLAUDE_HOME/hooks/pre-tool-use.sh"
if [[ -x "$ptg" ]]; then
  _tmp_home3=$(mktemp -d 2>/dev/null || echo "")
  if [[ -n "$_tmp_home3" ]]; then
    mkdir -p "$_tmp_home3/bin/lib" "$_tmp_home3/debug"
    cp "$CLAUDE_HOME/bin/lib/"*.sh "$_tmp_home3/bin/lib/" 2>/dev/null || true
    _g_clean=$(printf '{"tool_name":"Write","tool_input":{"file_path":"/x/memory/SESSION.md","content":"# Goal"}}' \
      | CLAUDE_HOME="$_tmp_home3" CLAUDE_MEMORY_GUARD=on bash "$ptg" 2>/dev/null); _rc3=$?
    _g_sample="gh""p_$(printf 'a%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36)"
    _g_deny=$(printf '{"tool_name":"Write","tool_input":{"file_path":"/x/memory/SESSION.md","content":"%s"}}' "$_g_sample" \
      | CLAUDE_HOME="$_tmp_home3" CLAUDE_MEMORY_GUARD=on bash "$ptg" 2>/dev/null); _rc4=$?
    if [[ $_rc3 -eq 0 && -z "$_g_clean" && $_rc4 -eq 0 && "$_g_deny" == *'"permissionDecision":"deny"'* ]]; then
      ok "pre-tool-use.sh guard works (clean write passes, a token-shaped value is refused)"
    else
      fail "pre-tool-use.sh self-test FAILED (clean rc=$_rc3, deny rc=$_rc4) — secrets can reach memory files; reinstall"
    fi
    rm -rf "$_tmp_home3"
  fi
fi
case "${CLAUDE_MEMORY_GUARD:-on}" in off|OFF|0) warn "CLAUDE_MEMORY_GUARD=off — the secret write guard is disabled in this environment" ;; esac
say ""

# ─────────────────────────────────────────────
# 3. Core memory files
# ─────────────────────────────────────────────
say "Memory files:"
id="$CLAUDE_HOME/memory/IDENTITY.md"
if [[ ! -f "$id" ]]; then
  fail "IDENTITY.md NOT FOUND — create at $id (≤25 lines)"
elif grep -q "<your name\|<fill" "$id" 2>/dev/null; then
  warn "IDENTITY.md still has placeholder text — edit it"
else
  ok "IDENTITY.md present"
fi
say ""

# ─────────────────────────────────────────────
# 4. Current project SESSION.md (optional)
# ─────────────────────────────────────────────
say "Current project:"
# shellcheck source=lib/slug.sh
source "${CLAUDE_HOME}/bin/lib/slug.sh"
_resolve_project
# shellcheck disable=SC2154  # project_dir set by sourced _resolve_project
session_file="${project_dir}/memory/SESSION.md"
# A disable directive covers only the NEXT command, so the `if` needs its own.
# shellcheck disable=SC2154  # slug_source set by sourced _resolve_project
if [[ "$slug_source" == "legacy" ]]; then
  warn "Memory for this project lives under the pre-v6.19.0 slug directory: $project_dir"
fi
if [[ ! -f "$session_file" ]]; then
  warn "No SESSION.md for current project (normal for new projects)"
else
  # Check last_updated present
  if grep -q 'last_updated:' "$session_file" 2>/dev/null; then
    lu=$(grep -oE 'last_updated:[[:space:]]*[0-9T:.Z+-]+' "$session_file" | head -n1 | sed 's/last_updated:[[:space:]]*//')
    ok "SESSION.md present, last_updated: $lu"
  else
    warn "SESSION.md missing last_updated — staleness check won't fire"
  fi
  # Check cwd field (leading whitespace allowed — Claude Code's memory
  # indexer may re-nest frontmatter under `metadata:`, see gotchas.md)
  if grep -qE '^[[:space:]]*cwd:' "$session_file" 2>/dev/null; then
    sc=$(sed -n 's/^[[:space:]]*cwd:[[:space:]]*//p' "$session_file" | head -n1 | tr -d '\r')
    ok "SESSION.md has cwd: $sc"
  else
    warn "SESSION.md missing cwd: field — CWD mismatch detection won't fire"
  fi
fi
say ""

# ─────────────────────────────────────────────
# 4b. Split memory directories
# ─────────────────────────────────────────────
# Claude Code names a project directory by replacing every non-alphanumeric
# character of the cwd with "-". A memory directory created under any other
# name (older slug formula, or a slug the model derived by hand) is a twin:
# hooks read one directory, the model wrote the other. Report only — merging
# two SESSION.md files is a human call.
say "Memory directories:"
_twins=0
shopt -s nullglob
for _d in "$CLAUDE_HOME/projects"/*/; do
  _d="${_d%/}"
  _n="${_d##*/}"
  [[ -d "$_d/memory" ]] || continue
  # A directory holding transcripts was created by Claude Code — canonical.
  _jsonl=("$_d"/*.jsonl)
  [[ ${#_jsonl[@]} -gt 0 ]] && continue
  _canon="${_n//[^a-zA-Z0-9]/-}"
  _twin=""
  if [[ "$_canon" != "$_n" && -d "$CLAUDE_HOME/projects/$_canon" ]]; then
    _twin="$_canon"
  elif [[ -d "$CLAUDE_HOME/projects/-$_n" ]]; then
    _twin="-$_n"          # unix: old formula stripped the leading dash
  fi
  # No twin, but the name is not one Claude Code would ever produce: the
  # project's real directory does not exist yet, and when it does, this
  # memory will not be found there.
  if [[ -z "$_twin" && "$_canon" != "$_n" ]]; then
    _twins=$((_twins + 1))
    warn "Non-canonical memory directory: '$_n' — rename it to '$_canon' (Claude Code replaces every non-alphanumeric character with '-')"
    continue
  fi
  if [[ -n "$_twin" ]]; then
    _twins=$((_twins + 1))
    if [[ -f "$CLAUDE_HOME/projects/$_twin/memory/SESSION.md" && -f "$_d/memory/SESSION.md" ]]; then
      warn "Split memory: '$_n' and '$_twin' BOTH hold SESSION.md — compare and merge by hand into '$_twin'"
    else
      warn "Split memory: '$_n' is a twin of '$_twin' — move its memory/ files into '$_twin/memory/'"
    fi
  fi
done
shopt -u nullglob
[[ $_twins -eq 0 ]] && ok "No split memory directories"
say ""

# ─────────────────────────────────────────────
# 4c. Hook outcomes (last 7 days)
# ─────────────────────────────────────────────
# hook-diag.jsonl is written by bin/lib/diag.sh. Hooks fail open, so a feature
# that silently degrades on every run shows up only here.
say "Hook outcomes (last 7 days):"
_diag_file="$CLAUDE_HOME/debug/hook-diag.jsonl"
if [[ ! -f "$_diag_file" ]]; then
  ok "No hook outcomes recorded yet"
else
  _cut=$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
    || date -u -v-7d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "")
  # Fixed line shape: {"ts":"…","hook":"…","outcome":"…","note":"…"} → split on '"'.
  _summary=$(awk -F'"' -v cut="$_cut" '
    $4 >= cut { n[$8 " " $12]++; if ($12 == "degraded" || $12 == "failed") note[$8 " " $12 " " $16]++ }
    END {
      for (k in n) printf "S %s %d\n", k, n[k]
      for (k in note) printf "N %s (x%d)\n", k, note[k]
    }' "$_diag_file" 2>/dev/null | sort)
  _bad=0
  while IFS= read -r _l; do
    [[ -z "$_l" ]] && continue
    case "$_l" in
      "S "*" ok "*|"S "*" empty "*) ok "${_l#S }" ;;
      "S "*)        warn "${_l#S }"; _bad=1 ;;
      "N "*)        warn "  ${_l#N }" ;;
    esac
  done <<< "$_summary"
  [[ -z "$_summary" ]] && ok "No hook outcomes in the last 7 days"
  [[ $_bad -eq 1 ]] && warn "degraded/failed outcomes above: a hook feature fell back silently — see ~/.claude/debug/hook-trace.log"
fi
say ""

# ─────────────────────────────────────────────
# 4c'. Compactions and their hand-backs (last 7 days)
# ─────────────────────────────────────────────
# A compaction starts with PreCompact (snapshot written). State is handed back
# by SessionStart: at once (`source=compact`) after a manual or in-session
# compaction, or on the next `resume` when Claude Code compacted the session
# while it was idle. Both hooks journal the session id (sid=…); pairing them
# turns "does the hand-back happen?" from a guess into a count.
say "Compactions (last 7 days):"
if [[ ! -f "$_diag_file" ]]; then
  ok "No compactions recorded"
else
  _pair=$(awk -F'"' -v cut="${_cut:-}" '
    function sid_of(note,   m) { if (match(note, /sid=[A-Za-z0-9_-]+/)) return substr(note, RSTART + 4, RLENGTH - 4); return "" }
    $4 >= cut && $8 == "PreCompact" { s = sid_of($16); if (s != "") { started++; pend[s]++ } }
    $4 >= cut && $8 == "SessionStart" && $16 ~ /inject=/ {
      s = sid_of($16)
      # One hand-back covers every compaction of that session still pending:
      # the state file is current and the snapshot is the latest one.
      if (s != "" && pend[s] > 0) { if ($16 ~ /source=compact/) atonce += pend[s]; else onresume += pend[s]; pend[s] = 0 }
    }
    END { for (s in pend) waiting += pend[s]; printf "%d %d %d %d", started, atonce, onresume, waiting }
  ' "$_diag_file" 2>/dev/null)
  read -r _c_started _c_atonce _c_resume _c_waiting <<< "${_pair:-0 0 0 0}"
  if [[ "${_c_started:-0}" -eq 0 ]]; then
    ok "No compactions recorded"
  else
    ok "${_c_started} started — ${_c_atonce:-0} handed back at once (source=compact), ${_c_resume:-0} picked up on resume, ${_c_waiting:-0} not handed back yet"
    if [[ "${_c_waiting:-0}" -gt 0 ]]; then
      ok "  (not yet = compacted while idle and not used since; such a session gets its state on its next resume, and the standing 'read SESSION.md first' instruction either way)"
    fi
  fi
fi
say ""

# ─────────────────────────────────────────────
# 4d. Index refresh completion
# ─────────────────────────────────────────────
# SessionStart writes .qmd-last-refresh when it KICKS a background refresh and
# .qmd-last-refresh-done when the refresh FINISHES. A kick-off with no later
# completion is how "the background block never runs" looks from outside
# (that went unnoticed for months before v6.21.0).
say "Index refresh:"
_kick=$(cat "$CLAUDE_HOME/.qmd-last-refresh" 2>/dev/null || echo "")
_done=$(cat "$CLAUDE_HOME/.qmd-last-refresh-done" 2>/dev/null || echo "")
[[ "$_kick" =~ ^[0-9]+$ ]] || _kick=0
[[ "$_done" =~ ^[0-9]+$ ]] || _done=0
if [[ $_kick -eq 0 ]]; then
  ok "No refresh kicked yet (runs on a session start, at most every 6h)"
elif [[ $_done -eq 0 ]]; then
  warn "A background refresh was kicked but none has ever completed — see ~/.claude/logs/qmd-refresh.log; run: bash ~/.claude/bin/memstat.sh --refresh"
elif [[ $((_kick - _done)) -gt 3600 ]]; then
  warn "Last completed refresh is older than the last kick-off by $(( (_kick - _done) / 3600 ))h — the background refresh is not finishing"
else
  ok "Background refresh completes (last: $(( ($(date +%s) - _done) / 3600 ))h ago)"
fi
say ""

# ─────────────────────────────────────────────
# 4d-2. Transcript export completion
# ─────────────────────────────────────────────
# The same pair, per project: SessionStart writes memory/raw/transcripts/
# .last-export when it KICKS the export, transcript-export.sh writes
# .last-export-done when it reaches its end. A kick-off older than the installed
# script says nothing — that version of the script may have written no stamp —
# and one from the last few minutes may still be running.
say "Transcript export:"
_tx_script="$CLAUDE_HOME/bin/transcript-export.sh"
_tx_now=$(date +%s)
_tx_seen=0; _tx_bad=0
for _tx_m in "$CLAUDE_HOME/projects"/*/memory/raw/transcripts/.last-export; do
  [[ -f "$_tx_m" ]] || continue
  [[ "$_tx_m" -nt "$_tx_script" ]] || continue
  _tx_k=$(cat "$_tx_m" 2>/dev/null || echo "")
  _tx_d=$(cat "${_tx_m}-done" 2>/dev/null || echo "")
  [[ "$_tx_k" =~ ^[0-9]+$ ]] || continue
  [[ "$_tx_d" =~ ^[0-9]+$ ]] || _tx_d=0
  _tx_seen=$((_tx_seen + 1))
  if [[ $_tx_d -lt $_tx_k && $((_tx_now - _tx_k)) -gt 600 ]]; then
    _tx_bad=$((_tx_bad + 1))
    _tx_p="${_tx_m%/memory/raw/transcripts/.last-export}"; _tx_p="${_tx_p##*/}"
    warn "$_tx_p: transcript export was kicked off $(( (_tx_now - _tx_k) / 60 ))m ago and did not finish — see ~/.claude/logs/qmd-refresh.log and debug/hook-trace.log (no working python3/node?); run: bash ~/.claude/bin/transcript-export.sh $_tx_p"
  fi
done
if [[ $_tx_seen -eq 0 ]]; then
  ok "No export kicked since this version was installed (runs on a session start, at most every 15 min per project)"
elif [[ $_tx_bad -eq 0 ]]; then
  ok "Export completes ($_tx_seen project(s) kicked since install)"
fi
say ""

# ─────────────────────────────────────────────
# 4e. Native auto memory
# ─────────────────────────────────────────────
say "Native auto memory (Claude Code built-in):"
if grep -qE '"autoMemoryEnabled"[[:space:]]*:[[:space:]]*false' "$CLAUDE_HOME/settings.json" 2>/dev/null \
   || [[ "${CLAUDE_CODE_DISABLE_AUTO_MEMORY:-}" == "1" ]]; then
  ok "off — this protocol is the only memory system"
else
  warn "ON — it writes MEMORY.md into the same projects/<slug>/memory/ directory and its instructions load beside the protocol. To turn it off: install.sh --native-memory=off (see INSTALL.md)"
fi
say ""

# ─────────────────────────────────────────────
# 5. PATH sanity (Windows spaces-in-username)
# ─────────────────────────────────────────────
say "PATH sanity:"
_space_entries=$(printf '%s\n' "$PATH" | tr ':' '\n' | grep ' ' || true)
if [[ -n "$_space_entries" ]]; then
  warn "PATH entries with embedded spaces detected — may cause tool lookup failures on some shells:"
  while IFS= read -r _e; do warn "  '$_e'"; done <<< "$_space_entries"
  warn "  Usually caused by Windows username with spaces; hooks use _add_path() to normalize."
else
  ok "No spaces in PATH entries"
fi
say ""

# ─────────────────────────────────────────────
# 6. Optional retrieval tools
# ─────────────────────────────────────────────
say "Optional tools (needed for /recall and /codemap):"
command -v qmd   >/dev/null 2>&1 && ok "qmd on PATH"   || warn "qmd not found — /recall unavailable (see INSTALL.md)"
command -v ctags >/dev/null 2>&1 && ok "ctags on PATH" || warn "ctags not found — /codemap unavailable"
command -v rg    >/dev/null 2>&1 && ok "rg on PATH"    || warn "rg (ripgrep) not found — /codemap callers/callees unavailable"
say ""

# ─────────────────────────────────────────────
# 7. JSON parsers for PostToolUse hook
# ─────────────────────────────────────────────
say "JSON parsers (PostToolUse hook — python3 > node > jq > grep):"
# _cmd_runs (from validate-json.sh) probes that the interpreter actually EXECUTES,
# not just that it is on PATH — a Windows Store python3 stub passes `command -v`
# but exits 49 when run, so a presence-only check would report a parser that can't
# parse. Flag that stub explicitly so the cause is obvious.
if command -v python3 >/dev/null 2>&1 && ! _cmd_runs python3; then
  warn "python3 on PATH but does NOT run (Windows Store alias stub?) — skipped; disable it in Settings > Apps > App execution aliases, or install real Python"
fi
_cmd_runs python3 && ok "python3 works"
_cmd_runs node    && ok "node works"
_cmd_runs jq      && ok "jq works"
_parser_pick=$(_json_parser || true)
if [[ -n "$_parser_pick" ]]; then
  ok "PostToolUse will use: $_parser_pick (robust JSON parsing)"
else
  fail "No working JSON parser (python3/node/jq) — grep fallback only; auto-capture may silently lose events on multi-line or escaped-quote JSON. Install any one."
fi
say ""

# ─────────────────────────────────────────────
# Summary
# ─────────────────────────────────────────────
say "─────────────────────────────────"
printf 'Pass: \033[32m%d\033[0m  Fail: \033[31m%d\033[0m  Warn: \033[33m%d\033[0m\n' "$pass" "$fail" "$warn"
say ""

if [[ $fail -gt 0 ]]; then
  say "Critical issues found. Run install.sh to fix, or resolve manually."
  exit 1
else
  say "All critical checks passed."
  exit 0
fi
