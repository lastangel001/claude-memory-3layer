#!/usr/bin/env bash
# install.sh — claude-memory-3layer installer.
#
# Idempotent and upgrade-safe:
# - First install: lays out everything cleanly
# - Upgrade: backs up changed files with .bak-<timestamp>, NEVER overwrites
#   your IDENTITY.md (L0 user data) or projects/ tree (L1-fallback + L2)
# - Detects existing settings.json and auto-merges missing hooks via
#   bin/merge-settings.sh (backs up first, never clobbers other keys)
#
# Usage:
#   ./install.sh            # installs to ~/.claude (or $CLAUDE_HOME if set)
#   ./install.sh --dry-run  # show what would change, write nothing
#   ./install.sh --native-memory=off
#                           # also set "autoMemoryEnabled": false in settings.json
#                           # (Claude Code's built-in auto memory shares our
#                           # directory; see INSTALL.md → Native auto memory)

set -e

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
TS=$(date +%Y%m%d-%H%M%S)
SRC=$(cd "$(dirname "$0")" && pwd)
DRY_RUN=0
NATIVE_MEMORY="keep"
for _arg in "$@"; do
  case "$_arg" in
    --dry-run)           DRY_RUN=1 ;;
    --native-memory=off) NATIVE_MEMORY="off" ;;
    --native-memory=keep) NATIVE_MEMORY="keep" ;;
    *) printf 'Unknown argument: %s\n' "$_arg" >&2; exit 2 ;;
  esac
done

# Shared JSON validator (python3 → node → jq).
# shellcheck source=bin/lib/validate-json.sh
source "${SRC}/bin/lib/validate-json.sh"

# --- Helpers ---

say() { printf '%s\n' "$*"; }
# shellcheck disable=SC2294  # eval-as-string is the point: callers pass pre-quoted commands
do_or_dry() { if [[ $DRY_RUN -eq 1 ]]; then say "  [dry] $*"; else eval "$@"; fi; }

backup_and_install() {
  local src="$1" dst="$2"
  if [[ -f "$dst" ]]; then
    if cmp -s "$src" "$dst"; then
      say "  = $dst (unchanged)"
      return 0
    fi
    do_or_dry "cp '$dst' '$dst.bak-$TS'"
    say "  ~ $dst (backed up -> $dst.bak-$TS)"
  else
    say "  + $dst (new)"
  fi
  do_or_dry "mkdir -p '$(dirname "$dst")'"
  do_or_dry "cp '$src' '$dst'"
}

# --- Detect mode ---

mode="first-install"
[[ -f "$CLAUDE_HOME/CLAUDE.md" ]] && mode="upgrade"

say "=== claude-memory-3layer installer ==="
say "Source:      $SRC"
say "Destination: $CLAUDE_HOME"
say "Mode:        $mode"
[[ $DRY_RUN -eq 1 ]] && say "[DRY RUN — no changes will be written]"
say ""

# --- Layout ---

if [[ $DRY_RUN -eq 0 ]]; then
  mkdir -p "$CLAUDE_HOME/hooks" "$CLAUDE_HOME/memory" "$CLAUDE_HOME/commands" \
           "$CLAUDE_HOME/bin"   "$CLAUDE_HOME/bin/lib" \
           "$CLAUDE_HOME/debug" "$CLAUDE_HOME/logs"
fi

# --- Protocol + tooling (safe to overwrite, backup if differs) ---

say "Protocol + tools:"
# PROTOCOL.md is the slim always-loaded core; fat reference sections live in
# templates/protocol/ and are read on demand (v6.16.0 token-budget split).
backup_and_install "$SRC/PROTOCOL.md"                  "$CLAUDE_HOME/CLAUDE.md"
backup_and_install "$SRC/hooks/session-start.sh"       "$CLAUDE_HOME/hooks/session-start.sh"
backup_and_install "$SRC/hooks/pre-compact.sh"         "$CLAUDE_HOME/hooks/pre-compact.sh"
backup_and_install "$SRC/hooks/post-tool-use.sh"       "$CLAUDE_HOME/hooks/post-tool-use.sh"
backup_and_install "$SRC/hooks/user-prompt-submit.sh"  "$CLAUDE_HOME/hooks/user-prompt-submit.sh"
backup_and_install "$SRC/hooks/pre-tool-use.sh"        "$CLAUDE_HOME/hooks/pre-tool-use.sh"
backup_and_install "$SRC/commands/recall.md"           "$CLAUDE_HOME/commands/recall.md"
backup_and_install "$SRC/commands/codemap.md"          "$CLAUDE_HOME/commands/codemap.md"
backup_and_install "$SRC/commands/memstat.md"          "$CLAUDE_HOME/commands/memstat.md"
backup_and_install "$SRC/commands/onboard-memory.md"   "$CLAUDE_HOME/commands/onboard-memory.md"
backup_and_install "$SRC/commands/migrate-legacy-memory.md" "$CLAUDE_HOME/commands/migrate-legacy-memory.md"
backup_and_install "$SRC/commands/session-end.md"      "$CLAUDE_HOME/commands/session-end.md"
backup_and_install "$SRC/commands/memory-eval.md"      "$CLAUDE_HOME/commands/memory-eval.md"
backup_and_install "$SRC/bin/codemap.sh"               "$CLAUDE_HOME/bin/codemap.sh"
backup_and_install "$SRC/bin/doctor.sh"                "$CLAUDE_HOME/bin/doctor.sh"
backup_and_install "$SRC/bin/memstat.sh"               "$CLAUDE_HOME/bin/memstat.sh"
backup_and_install "$SRC/bin/merge-settings.sh"        "$CLAUDE_HOME/bin/merge-settings.sh"
backup_and_install "$SRC/bin/onboard-report.sh"        "$CLAUDE_HOME/bin/onboard-report.sh"
backup_and_install "$SRC/bin/transcript-export.sh"     "$CLAUDE_HOME/bin/transcript-export.sh"
backup_and_install "$SRC/bin/compact-snapshot.sh"      "$CLAUDE_HOME/bin/compact-snapshot.sh"
backup_and_install "$SRC/bin/recall.sh"                "$CLAUDE_HOME/bin/recall.sh"
backup_and_install "$SRC/bin/memory-eval.sh"           "$CLAUDE_HOME/bin/memory-eval.sh"
backup_and_install "$SRC/bin/update.sh"                "$CLAUDE_HOME/bin/update.sh"
backup_and_install "$SRC/bin/vault-doctor.sh"          "$CLAUDE_HOME/bin/vault-doctor.sh"
backup_and_install "$SRC/bin/gen-index.sh"             "$CLAUDE_HOME/bin/gen-index.sh"
backup_and_install "$SRC/bin/uninstall.sh"             "$CLAUDE_HOME/bin/uninstall.sh"
backup_and_install "$SRC/bin/mcp-recall.mjs"           "$CLAUDE_HOME/bin/mcp-recall.mjs"
backup_and_install "$SRC/bin/user-lines.sh"            "$CLAUDE_HOME/bin/user-lines.sh"
backup_and_install "$SRC/bin/secret-scan.sh"           "$CLAUDE_HOME/bin/secret-scan.sh"
backup_and_install "$SRC/bin/rekey.sh"                 "$CLAUDE_HOME/bin/rekey.sh"
backup_and_install "$SRC/bin/lib/slug.sh"              "$CLAUDE_HOME/bin/lib/slug.sh"
backup_and_install "$SRC/bin/lib/diag.sh"              "$CLAUDE_HOME/bin/lib/diag.sh"
backup_and_install "$SRC/bin/lib/paths.sh"             "$CLAUDE_HOME/bin/lib/paths.sh"
backup_and_install "$SRC/bin/lib/validate-json.sh"     "$CLAUDE_HOME/bin/lib/validate-json.sh"
backup_and_install "$SRC/bin/lib/user-lines.sh"        "$CLAUDE_HOME/bin/lib/user-lines.sh"
backup_and_install "$SRC/bin/lib/repo-config.sh"       "$CLAUDE_HOME/bin/lib/repo-config.sh"
backup_and_install "$SRC/bin/lib/secret-patterns.sh"   "$CLAUDE_HOME/bin/lib/secret-patterns.sh"

# Templates (referenced by CLAUDE.md protocol + /onboard-memory)
if [[ $DRY_RUN -eq 0 ]]; then
  mkdir -p "$CLAUDE_HOME/templates/repo/.claude-docs" "$CLAUDE_HOME/templates/protocol" \
           "$CLAUDE_HOME/templates/agents"
fi
backup_and_install "$SRC/templates/project.md.fallback.template" "$CLAUDE_HOME/templates/project.md.fallback.template"
backup_and_install "$SRC/templates/repo/CLAUDE.md"               "$CLAUDE_HOME/templates/repo/CLAUDE.md"
for _t in "$SRC/templates/repo/.claude-docs/"*.md; do
  [[ -f "$_t" ]] || continue  # unmatched glob (broken/partial archive) — skip, don't crash
  backup_and_install "$_t" "$CLAUDE_HOME/templates/repo/.claude-docs/$(basename "$_t")"
done
# Protocol reference docs (read on demand — pointed at by the slim core)
for _t in "$SRC/templates/protocol/"*.md; do
  [[ -f "$_t" ]] || continue
  backup_and_install "$_t" "$CLAUDE_HOME/templates/protocol/$(basename "$_t")"
done
# Opt-in subagent templates: installed as TEMPLATES only. Nothing lands in
# ~/.claude/agents/ — enabling one is a deliberate `cp` (see INSTALL.md).
for _t in "$SRC/templates/agents/"*.md; do
  [[ -f "$_t" ]] || continue
  backup_and_install "$_t" "$CLAUDE_HOME/templates/agents/$(basename "$_t")"
done

if [[ $DRY_RUN -eq 0 ]]; then
  chmod +x "$CLAUDE_HOME/hooks/"*.sh "$CLAUDE_HOME/bin/"*.sh \
            "$CLAUDE_HOME/bin/lib/"*.sh 2>/dev/null || true
fi

# --- Files earlier versions installed and this one no longer ships ---
# Only OUR file is touched: it must carry our heading. Kept as .bak-<ts>.
_obsolete="$CLAUDE_HOME/commands/memory.md"   # /memory collided with a Claude Code built-in (v6.21.0)
if [[ -f "$_obsolete" ]] && grep -q '^# /memory — Memory' "$_obsolete" 2>/dev/null; then
  do_or_dry "mv '$_obsolete' '$_obsolete.bak-$TS'"
  say "  - $_obsolete (obsolete: use /memstat — moved to $_obsolete.bak-$TS)"
fi
say ""

# --- IDENTITY.md (L0 — USER DATA, NEVER overwrite) ---

say "L0 identity:"
if [[ ! -f "$CLAUDE_HOME/memory/IDENTITY.md" ]]; then
  do_or_dry "cp '$SRC/memory/IDENTITY.md' '$CLAUDE_HOME/memory/IDENTITY.md'"
  say "  + $CLAUDE_HOME/memory/IDENTITY.md (template, please edit)"
  say "  ★ EDIT THIS FILE (hard cap 25 lines: who you are, OS, prefs, env creds)"
else
  do_or_dry "cp '$SRC/memory/IDENTITY.md' '$CLAUDE_HOME/memory/IDENTITY.template.md'"
  say "  = $CLAUDE_HOME/memory/IDENTITY.md (preserved — your data)"
  say "    reference template available at: $CLAUDE_HOME/memory/IDENTITY.template.md"
fi
say ""

# --- settings.json (NEVER auto-merge, just guide) ---

say "settings.json:"
if [[ ! -f "$CLAUDE_HOME/settings.json" ]]; then
  do_or_dry "cp '$SRC/settings.snippet.json' '$CLAUDE_HOME/settings.json'"
  say "  + $CLAUDE_HOME/settings.json (fresh, with hooks)"
else
  # Detect by OUR hook command, not by event name — the user may have other
  # tools' hooks registered on the same events (false "all hooks present").
  missing_hooks=()
  grep -q 'hooks/session-start.sh' "$CLAUDE_HOME/settings.json" 2>/dev/null || missing_hooks+=("SessionStart")
  grep -q 'hooks/pre-compact.sh'   "$CLAUDE_HOME/settings.json" 2>/dev/null || missing_hooks+=("PreCompact")
  grep -q 'hooks/post-tool-use.sh' "$CLAUDE_HOME/settings.json" 2>/dev/null || missing_hooks+=("PostToolUse")
  grep -q 'hooks/user-prompt-submit.sh' "$CLAUDE_HOME/settings.json" 2>/dev/null || missing_hooks+=("UserPromptSubmit")
  grep -q 'hooks/pre-tool-use.sh'  "$CLAUDE_HOME/settings.json" 2>/dev/null || missing_hooks+=("PreToolUse")
  if [[ ${#missing_hooks[@]} -gt 0 ]]; then
    say "  ⚠ $CLAUDE_HOME/settings.json missing: ${missing_hooks[*]}"
    say "    Auto-merging hooks..."
  fi
  # Always run the merge, even when all five hooks are registered: it also
  # syncs OUR hook entries with the snippet (matcher / async changes between
  # versions). It is idempotent — rc 10 means "already up to date", and then
  # nothing is written and no backup is made.
  _merge_rc=0
  if [[ $DRY_RUN -eq 1 ]]; then
    do_or_dry "bash '$SRC/bin/merge-settings.sh' --source '$SRC/settings.snippet.json' --target '$CLAUDE_HOME/settings.json'"
  else
    bash "$SRC/bin/merge-settings.sh" \
      --source "$SRC/settings.snippet.json" \
      --target "$CLAUDE_HOME/settings.json" || _merge_rc=$?
  fi
  if [[ $_merge_rc -ne 0 && $_merge_rc -ne 10 ]]; then
    say "  ✗ Auto-merge failed. Fix manually:"
    say "    Merge 'hooks' block from $SRC/settings.snippet.json into $CLAUDE_HOME/settings.json"
  fi
fi
say ""

# --- Native auto memory (opt-in switch) ---
# Claude Code's own auto memory lives in the SAME directory
# (~/.claude/projects/<slug>/memory/), loads its MEMORY.md index into every
# session and puts its own instructions next to this protocol's. Turning it
# off is the user's call — it also disables subagent `memory:` frontmatter.
say "Native auto memory:"
_native_off=0
grep -qE '"autoMemoryEnabled"[[:space:]]*:[[:space:]]*false' "$CLAUDE_HOME/settings.json" 2>/dev/null && _native_off=1
[[ "${CLAUDE_CODE_DISABLE_AUTO_MEMORY:-}" == "1" ]] && _native_off=1
if [[ $_native_off -eq 1 ]]; then
  say "  = already off"
elif [[ "$NATIVE_MEMORY" == "off" ]]; then
  if [[ $DRY_RUN -eq 1 ]]; then
    say "  [dry] set \"autoMemoryEnabled\": false in $CLAUDE_HOME/settings.json"
  else
    _nm_out=""; _nm_rc=0
    case "$(_json_parser || true)" in
      python3) _nm_out=$(python3 -c 'import json,sys; d=json.load(sys.stdin); d["autoMemoryEnabled"]=False; print(json.dumps(d, indent=2))' < "$CLAUDE_HOME/settings.json") || _nm_rc=$? ;;
      node)    _nm_out=$(node -e 'let s="";process.stdin.on("data",d=>s+=d);process.stdin.on("end",()=>{const d=JSON.parse(s);d.autoMemoryEnabled=false;console.log(JSON.stringify(d,null,2))})' < "$CLAUDE_HOME/settings.json") || _nm_rc=$? ;;
      jq)      _nm_out=$(jq '.autoMemoryEnabled = false' "$CLAUDE_HOME/settings.json") || _nm_rc=$? ;;
      *)       _nm_rc=1 ;;
    esac
    _nm_vrc=0
    printf '%s' "$_nm_out" | _validate_json_stream || _nm_vrc=$?
    if [[ $_nm_rc -eq 0 && -n "$_nm_out" && $_nm_vrc -ne 1 ]]; then
      cp "$CLAUDE_HOME/settings.json" "$CLAUDE_HOME/settings.json.bak-$TS-native"
      printf '%s\n' "$_nm_out" > "$CLAUDE_HOME/settings.json"
      say "  ✓ \"autoMemoryEnabled\": false written (backup: settings.json.bak-$TS-native)"
      say "    Takes effect in new sessions. Undo: remove the key, or set it to true."
    else
      say "  ✗ could not update settings.json — add  \"autoMemoryEnabled\": false  by hand"
    fi
  fi
else
  say "  ? ON — it shares projects/<slug>/memory/ with this protocol and loads its own"
  say "    instructions beside it. To turn it off: ./install.sh --native-memory=off"
  say "    (side effect: subagent 'memory:' frontmatter stops working). See INSTALL.md."
fi
say ""

# --- L1-fallback + L2 (NEVER touch) ---

say "L1-fallback + L2 sessions:"
say "  = $CLAUDE_HOME/projects/ (untouched — your project + session memory)"
say ""

# --- Version tracking ---

say "Version tracking:"
_ver=$(grep -m1 '^## v' "$SRC/CHANGELOG.md" 2>/dev/null | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -n1)
if [[ -n "$_ver" ]]; then
  do_or_dry "printf '%s\n' '$_ver' > '$CLAUDE_HOME/.memory-version'"
  say "  + .memory-version = $_ver"
fi
do_or_dry "printf '%s\n' '$SRC' > '$CLAUDE_HOME/.memory-source'"
say "  + .memory-source  = $SRC"
say ""

# --- Backup summary ---

backups=$(find "$CLAUDE_HOME" -name "*.bak-$TS" 2>/dev/null | sort)
if [[ -n "$backups" ]]; then
  say "Backups created (timestamp $TS):"
  while IFS= read -r b; do say "  - $b"; done <<< "$backups"
  say ""
fi

# --- Next steps ---

# --- Pre-flight validation ---

if [[ $DRY_RUN -eq 0 ]]; then
  say "Validation:"

  # 1. settings.json is valid JSON (shared lib feeds contents via stdin —
  # Windows-native node/python can't resolve MSYS '/c/...' path args).
  _vrc=0
  _validate_json_file "$CLAUDE_HOME/settings.json" || _vrc=$?
  if [[ $_vrc -eq 0 ]]; then
    say "  ✓ settings.json valid JSON"
  elif [[ $_vrc -eq 1 ]]; then
    say "  ✗ settings.json invalid JSON — fix before starting Claude Code"
  else
    say "  ? settings.json not validated (python3/node/jq not found)"
  fi

  # 2. Hook syntax check
  for h in session-start.sh pre-compact.sh post-tool-use.sh user-prompt-submit.sh pre-tool-use.sh; do
    hf="$CLAUDE_HOME/hooks/$h"
    if [[ -f "$hf" ]]; then
      if bash -n "$hf" 2>/dev/null; then
        say "  ✓ hooks/$h syntax OK"
      else
        say "  ✗ hooks/$h syntax error — run: bash -n $hf"
      fi
    fi
  done

  # 3. Hook files executable
  for h in "$CLAUDE_HOME/hooks/"*.sh; do
    [[ -f "$h" && ! -x "$h" ]] && say "  ✗ $(basename "$h") not executable — run: chmod +x $h"
  done

  say "  Run 'bash ~/.claude/bin/doctor.sh' anytime for a full health check."
  say ""
fi

say "=== Done ($mode) ==="
say ""
say "Next steps:"
if [[ ! -f "$CLAUDE_HOME/memory/IDENTITY.md" ]] || \
   grep -q "<your name" "$CLAUDE_HOME/memory/IDENTITY.md" 2>/dev/null; then
  say "  - Edit $CLAUDE_HOME/memory/IDENTITY.md (≤25 lines)"
fi
# MCP hint: opt-in by design (tool defs cost context in every session), but
# remind when not yet registered. User-scope MCP config lives in ~/.claude.json
# (fixed location, independent of CLAUDE_HOME).
if ! grep -q '"memory-recall"' "$HOME/.claude.json" 2>/dev/null; then
  # Windows-native `node` can't resolve an MSYS '/c/...' path arg (reads it as
  # C:\c\...) — hand it a real Windows path when running under Git Bash/MSYS.
  _mjs_path="$CLAUDE_HOME/bin/mcp-recall.mjs"
  if command -v cygpath >/dev/null 2>&1; then _mjs_path=$(cygpath -w "$_mjs_path"); fi
  say "  - Optional: memory search for subagents/headless (one-time, this machine):"
  say "      claude mcp add --scope user memory-recall -- node $_mjs_path"
fi
say "  - Optional: install retrieval tools (qmd, ctags, ripgrep) — see INSTALL.md"
say "  - Start a new Claude Code session — hooks fire automatically"
say ""
say "To rollback to backed-up versions:"
say "  for f in $CLAUDE_HOME/**/*.bak-$TS; do mv \"\$f\" \"\${f%.bak-$TS}\"; done"
