#!/usr/bin/env bash
# vault-doctor.sh — memory CONTENT health check (complements doctor.sh, which
# checks the INSTALL). Deterministic, no LLM. Two scopes:
#
#   A. Account memory ($CLAUDE_HOME): IDENTITY.md size, SESSION.md oversize,
#      stale sessions (>N days), transcript-export retention; project.md — a
#      Brief over its cap, a large file with no Brief, notes still keyed by
#      path in a repository that has a remote; `[user YYYY-MM-DD]` lines that
#      are gone or changed; secrets in memory files (kind only, never the value).
#   B. Current repo .claude-docs/ (if cwd is a repo with one): missing
#      frontmatter, broken relative md links (incl. the doc index in the repo's
#      CLAUDE.md), docs orphaned from index.md, stale `src:` citations, and an
#      over-weight CLAUDE.md.
#
# Citations. A fact about specific code may carry, under its heading:
#     src: path/to/file[#symbol] [@ <commit>]      (several: comma-separated)
#   Checked here, as warnings (a stale fact is flagged, never deleted):
#     - the file no longer exists
#     - the symbol text is no longer in the file
#     - the file changed in VAULT_CITE_COMMITS (default 5) or more commits since
#       the cited one — re-verify, then move the citation forward
#   `src:` lines inside fenced code blocks are examples and are skipped.
#
# Usage:
#   bash ~/.claude/bin/vault-doctor.sh              # report only
#   bash ~/.claude/bin/vault-doctor.sh --fix        # also wipe stale SESSION.md (its goal and
#                                                   # next step go to project.md ## Timeline
#                                                   # first), remove transcript exports past
#                                                   # their window
#   bash ~/.claude/bin/vault-doctor.sh --stale-days 60
#
# Exit: 0 if no failures, 1 if any hard failure (broken link).

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
STALE_DAYS="${VAULT_STALE_DAYS:-30}"
IDENTITY_MAX_LINES=25
SESSION_MAX_BYTES=8192
BRIEF_MAX_CHARS=3000                                    # what session-start.sh will inline
PROJECT_NOBRIEF_MAX_BYTES=8192                          # above this a project.md should have a Brief
_vd_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/slug.sh
[[ -f "$_vd_here/lib/slug.sh" ]] && source "$_vd_here/lib/slug.sh"
TRANSCRIPT_MAX_BYTES="${TRANSCRIPT_MAX_BYTES:-300000}"   # per file, the same default as transcript-export.sh
TRANSCRIPT_KEEP_DAYS="${TRANSCRIPT_KEEP_DAYS:-30}"       # the same default as transcript-export.sh
CITE_MAX_COMMITS="${VAULT_CITE_COMMITS:-5}"
L1A_MAX_LINES="${VAULT_L1A_MAX_LINES:-200}"            # Claude Code's own guidance for a CLAUDE.md
FIX=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix)        FIX=1; shift ;;
    --stale-days) STALE_DAYS="$2"; shift 2 ;;
    -h|--help)    grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'Unknown arg: %s\n' "$1" >&2; exit 1 ;;
  esac
done

pass=0; fail=0; warn=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; ((pass++)); }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*"; ((fail++)); }
warn() { printf '  \033[33m?\033[0m %s\n' "$*"; ((warn++)); }
say()  { printf '%s\n' "$*"; }

# Portable "epoch of last modification" and "now".
_now=$(date +%s)
_stale_cutoff=$(( _now - STALE_DAYS * 86400 ))

# Read a frontmatter scalar tolerating indexer nesting under `metadata:`
# (leading whitespace allowed — same rule the hooks use).
_fm_get() { sed -n "s/^[[:space:]]*$2:[[:space:]]*//p" "$1" 2>/dev/null | head -n1 | tr -d '\r'; }

say ""
say "=== claude-memory-3layer vault-doctor (content health) ==="
say "CLAUDE_HOME: $CLAUDE_HOME   stale threshold: ${STALE_DAYS}d   fix: $([[ $FIX -eq 1 ]] && echo on || echo off)"
say ""

# ─────────────────────────────────────────────
# A1. IDENTITY.md (L0) — hard cap 25 lines
# ─────────────────────────────────────────────
say "L0 identity:"
id="$CLAUDE_HOME/memory/IDENTITY.md"
if [[ -f "$id" ]]; then
  n=$(grep -c '' "$id" 2>/dev/null || echo 0)
  if [[ "$n" -le "$IDENTITY_MAX_LINES" ]]; then
    ok "IDENTITY.md $n lines (cap $IDENTITY_MAX_LINES)"
  else
    warn "IDENTITY.md $n lines — over ${IDENTITY_MAX_LINES}-line cap; trim to keep L0 lean (loads every session)"
  fi
else
  warn "IDENTITY.md not found"
fi
say ""

# ─────────────────────────────────────────────
# A2. SESSION.md — oversize + stale
# ─────────────────────────────────────────────
say "Session files ($CLAUDE_HOME/projects/*/memory/SESSION.md):"
_any_session=0
# Can this machine have the path at all? "/..." always; "C:/..." or "C:\..."
# only under Git Bash / MSYS / Cygwin — on another system it is a path from
# somewhere else, and "not found" would say nothing about the project.
_vd_windows=0
case "$(uname -s 2>/dev/null || echo unknown)" in MINGW*|MSYS*|CYGWIN*) _vd_windows=1 ;; esac
_checkable_path() {
  [[ "$1" == /* ]] && return 0
  [[ $_vd_windows -eq 1 && "$1" =~ ^[A-Za-z]:[/\\] ]] && return 0
  return 1
}

# The text of a SESSION.md section: lines after `# <name>` up to the next
# `# ` heading, fenced blocks included as text. CR stripped.
_session_section() {
  tr -d '\r' < "$1" 2>/dev/null | awk -v want="# $2" '
    $0 == want || index($0, want " ") == 1 { on = 1; next }
    on && /^# / { exit }
    on { print }'
}

# The project.md a stale session's Timeline line goes to: the one the hooks
# would pick for its cwd (remote key first), else the file next to SESSION.md.
# Run in a subshell: the resolver sets globals the later checks use.
_stale_project_file() {  # $1 = memory dir of the session, $2 = its cwd
  local _pf=""
  if declare -F _resolve_project_file >/dev/null 2>&1 && _checkable_path "$2" && [[ -d "$2" ]]; then
    # shellcheck disable=SC2034  # project_dir is read by _resolve_project_file
    _pf=$( project_dir="$(dirname "$1")"; _resolve_project_file "$2" >/dev/null 2>&1; printf '%s' "${project_file:-}" )
  fi
  [[ -n "$_pf" ]] || _pf="$1/project.md"
  printf '%s' "$_pf"
}

# Append one bullet line to the Timeline section of project.md $1, creating the
# file or the section when missing. The line goes after the section's last
# non-blank line (a `# Timeline` or `## Timeline` heading, up to the next
# heading of the same or a higher level; fenced blocks do not count).
_timeline_append() {  # $1 = project.md, $2 = the line (with "- ")
  local _f="$1" _line="$2" _name _tmp
  if [[ ! -f "$_f" ]]; then
    mkdir -p "$(dirname "$_f")" || return 1
    _name=$(basename "$(dirname "$(dirname "$_f")")")
    printf '# Project: %s\n\n## Timeline\n\n%s\n' "$_name" "$_line" > "$_f" || return 1
    return 0
  fi
  _tmp="$_f.tmp-$$"
  tr -d '\r' < "$_f" | awk -v add="$_line" '
    { buf[++n] = $0 }
    END {
      fence = 0; on = 0; end = 0; head = 0
      for (i = 1; i <= n; i++) {
        s = buf[i]
        if (s ~ /^```/) fence = !fence
        if (!on && !fence && s ~ /^##? Timeline/) { on = 1; split(s, w, " "); lvl = length(w[1]); head = i; end = i; continue }
        if (on && !fence && s ~ /^##? /) { split(s, w, " "); if (length(w[1]) <= lvl) break }
        if (on && s !~ /^[[:space:]]*$/) end = i
      }
      if (!head) {
        for (i = 1; i <= n; i++) print buf[i]
        if (n > 0 && buf[n] !~ /^[[:space:]]*$/) print ""
        print "## Timeline"; print ""; print add
        exit
      }
      for (i = 1; i <= n; i++) {
        print buf[i]
        if (i == end) { if (end == head) print ""; print add }
      }
    }' > "$_tmp" && mv "$_tmp" "$_f" || { rm -f "$_tmp"; return 1; }
}
shopt -s nullglob
for sf in "$CLAUDE_HOME/projects"/*/memory/SESSION.md; do
  _any_session=1
  proj=$(basename "$(dirname "$(dirname "$sf")")")
  bytes=$(wc -c < "$sf" 2>/dev/null | tr -d ' ')
  [[ -z "$bytes" ]] && bytes=0
  if [[ "$bytes" -gt "$SESSION_MAX_BYTES" ]]; then
    warn "$proj: SESSION.md ${bytes}B > ${SESSION_MAX_BYTES}B — prune (re-read on every compact)"
  fi
  # A session whose project folder is not there is loaded by nobody: no working
  # directory resolves to this memory any more (a removed worktree, a deleted
  # or moved project). Closed or not — the whole directory is what is orphaned.
  # Reported only: what to keep from it is the user's call.
  s_cwd=$(_fm_get "$sf" cwd)
  if _checkable_path "$s_cwd" && [[ ! -d "$s_cwd" ]]; then
    warn "$proj: project folder not found ($s_cwd) — if it was removed or moved, no session loads this memory any more; keep what is worth keeping, then remove the directory by hand"
  fi
  lu=$(_fm_get "$sf" last_updated)
  lu_epoch=0
  if [[ -n "$lu" ]]; then
    lu_epoch=$(date -d "$lu" +%s 2>/dev/null \
      || date -j -f "%Y-%m-%dT%H:%M:%SZ" "$lu" +%s 2>/dev/null || echo 0)
  fi
  # A closed session (`status: done`, wiped to template by /session-end or a
  # previous --fix) is old by design — not stale, nothing left to wipe.
  [[ "$(_fm_get "$sf" status)" == "done" ]] && continue
  if [[ "$lu_epoch" -gt 0 && "$lu_epoch" -lt "$_stale_cutoff" ]]; then
    age_days=$(( (_now - lu_epoch) / 86400 ))
    if [[ $FIX -eq 1 ]]; then
      cwd=$(_fm_get "$sf" cwd); [[ -z "$cwd" ]] && cwd="(unknown)"
      # The dated work log keeps what the wipe drops: the last goal and the
      # step that was planned next (`/recall --timeline` never reads a .bak).
      _tl_goal=$(_session_section "$sf" Goal | sed -n '/[^[:space:]]/{s/^[[:space:]]*[-*][[:space:]]*//;s/[[:space:]]*$//;p;q;}')
      [[ -n "$_tl_goal" ]] || _tl_goal="(no goal recorded)"
      _tl_next=$(_session_section "$sf" State | sed -n 's/^[[:space:]]*[-*][[:space:]]*[Nn]ext:[[:space:]]*//p' | head -n1 | sed 's/[[:space:]]*$//')
      if [[ "$lu" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2}) ]]; then _tl_date="${BASH_REMATCH[1]}"; else _tl_date=$(date +%Y-%m-%d); fi
      _tl_line="- ${_tl_date}: ${_tl_goal}${_tl_next:+ — next: ${_tl_next}} (closed stale ${age_days}d)"
      _tl_file=$(_stale_project_file "$(dirname "$sf")" "$cwd")
      if ! _timeline_append "$_tl_file" "$_tl_line"; then
        warn "$proj: could not write the Timeline line to $_tl_file — SESSION.md left as it is"
        continue
      fi
      cp "$sf" "$sf.bak-$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
      {
        printf -- '---\nlast_updated: %s\ncwd: %s\nstatus: done\ntags: [memory/l2, session]\n---\n\n' \
          "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$cwd"
        printf '# Goal\n(none — wiped by vault-doctor: stale %dd)\n' "$age_days"
      } > "$sf"
      ok "$proj: wiped stale SESSION.md (${age_days}d old, backup kept); Timeline in $_tl_file: ${_tl_line#- }"
    else
      warn "$proj: SESSION.md stale ${age_days}d (>${STALE_DAYS}d) — run --fix to wipe to template"
    fi
  fi
done
[[ $_any_session -eq 0 ]] && ok "No SESSION.md files yet"
say ""

# ─────────────────────────────────────────────
# A3. Transcript-export retention
# ─────────────────────────────────────────────
# The cap is per FILE (transcript-export.sh truncates each export to it) and
# the window is per file too (exports past it are deleted when that project is
# next exported). Until v6.25.2 this compared a project's whole directory with
# the per-file cap, so every project with a few long sessions was "over".
say "Transcript export retention:"
_tx_total=0
_tx_dirs=0
# Room for the frontmatter header and the truncation line around the body,
# and for exports written before v6.25.2 by python on Windows: CRLF line ends
# were added after the cut, a percent or two on top of the cap.
_tx_file_max=$((TRANSCRIPT_MAX_BYTES + TRANSCRIPT_MAX_BYTES / 20 + 2048))
for txdir in "$CLAUDE_HOME/projects"/*/memory/raw/transcripts; do
  [[ -d "$txdir" ]] || continue
  _tx_dirs=$((_tx_dirs + 1))
  proj=$(basename "$(dirname "$(dirname "$(dirname "$txdir")")")")
  sz=$(find "$txdir" -type f -name '*.md' -exec cat {} + 2>/dev/null | wc -c | tr -d ' ')
  [[ -z "$sz" ]] && sz=0
  _tx_total=$((_tx_total + sz))
  _tx_big=$(find "$txdir" -type f -name '*.md' -size "+${_tx_file_max}c" 2>/dev/null | wc -l | tr -d ' ')
  if [[ "${_tx_big:-0}" -gt 0 ]]; then
    warn "$proj: $_tx_big transcript export(s) over the ${TRANSCRIPT_MAX_BYTES}B per-file cap — written with another TRANSCRIPT_MAX_BYTES, or not by transcript-export.sh"
  fi
  _tx_old=$(find "$txdir" -type f -name '*.md' -mtime "+$TRANSCRIPT_KEEP_DAYS" 2>/dev/null | wc -l | tr -d ' ')
  if [[ "${_tx_old:-0}" -gt 0 ]]; then
    if [[ $FIX -eq 1 ]]; then
      find "$txdir" -type f -name '*.md' -mtime "+$TRANSCRIPT_KEEP_DAYS" -delete 2>/dev/null || true
      ok "$proj: removed $_tx_old transcript export(s) past the ${TRANSCRIPT_KEEP_DAYS}d window"
    else
      warn "$proj: $_tx_old transcript export(s) past the ${TRANSCRIPT_KEEP_DAYS}d window (removed at that project's next export) — run --fix to remove now"
    fi
  fi
done
if [[ $_tx_dirs -eq 0 ]]; then
  ok "No transcript exports (feature opt-in / not yet run)"
else
  ok "$_tx_dirs project(s) with transcripts, ${_tx_total}B total"
fi
say ""

# ─────────────────────────────────────────────
# A4. project.md — the Brief, and how the notes are keyed
# ─────────────────────────────────────────────
say "Project notes ($CLAUDE_HOME/projects/*/memory/project.md):"
_proj_n=0; _proj_bad=0
if declare -F _project_brief >/dev/null 2>&1; then
  for pf in "$CLAUDE_HOME/projects"/*/memory/project.md; do
    _proj_n=$((_proj_n + 1))
    proj=$(basename "$(dirname "$(dirname "$pf")")")
    _b=$(_project_brief "$pf")
    bytes=$(wc -c < "$pf" 2>/dev/null | tr -d ' ')
    [[ -z "$bytes" ]] && bytes=0
    # characters, not bytes — measured the way the hook measures it
    _b_len=${#_b}
    declare -F _char_len >/dev/null 2>&1 && _b_len=$(_char_len "$_b")
    if [[ $_b_len -gt $BRIEF_MAX_CHARS ]]; then
      warn "$proj: Brief is ${_b_len} chars (cap $BRIEF_MAX_CHARS) — not inlined at session start; trim it to what every session needs"
      _proj_bad=1
    elif [[ -z "$_b" && "$bytes" -gt "$PROJECT_NOBRIEF_MAX_BYTES" ]]; then
      warn "$proj: project.md ${bytes}B with no Brief section — read whole at every start; add '## Brief' (up to $BRIEF_MAX_CHARS chars)"
      _proj_bad=1
    fi
  done
  if [[ $_proj_n -eq 0 ]]; then
    ok "No project.md files yet"
  elif [[ $_proj_bad -eq 0 ]]; then
    ok "$_proj_n project.md file(s): Brief sections within the cap"
  fi
  # The repository we are in: are its notes still keyed by path?
  if declare -F _resolve_project_file >/dev/null 2>&1 && git rev-parse --show-toplevel >/dev/null 2>&1; then
    _resolve_project
    _resolve_project_file "$PWD"
    # shellcheck disable=SC2154  # set by _resolve_project_file
    if [[ -n "$project_key" && "$project_file_source" != "remote" && -f "$project_path_file" ]]; then
      warn "this repository's project.md is keyed by path, not by its remote ($project_key) — another clone or a subdirectory session will not see it; run: bash ~/.claude/bin/rekey.sh --move"
    elif [[ "$project_file_source" == "remote" && -f "$project_file" && -f "$project_path_file" && "$project_path_file" != "$project_file" ]]; then
      warn "this repository has project.md under both the remote key and the path key — merge the path-keyed one by hand: $project_path_file"
    fi
  fi
else
  warn "bin/lib/slug.sh not found next to vault-doctor.sh — project.md checks skipped"
fi
say ""

# ─────────────────────────────────────────────
# A5. Lines the user asked to keep
# ─────────────────────────────────────────────
say "Lines the user asked to keep ([user YYYY-MM-DD]):"
if [[ -f "$_vd_here/user-lines.sh" ]]; then
  _ul_out=$(CLAUDE_HOME="$CLAUDE_HOME" bash "$_vd_here/user-lines.sh" 2>/dev/null); _ul_rc=$?
  if [[ $_ul_rc -eq 0 ]]; then
    ok "${_ul_out#user-lines: }"
  else
    while IFS= read -r _l; do
      case "$_l" in
        *"gone or changed:") warn "$_l" ;;
        "    "*)             say "  $_l" ;;
      esac
    done <<< "$_ul_out"
    say "      put them back, or — when the user agreed — bash ~/.claude/bin/user-lines.sh --accept <file>"
  fi
else
  warn "user-lines.sh not found next to vault-doctor.sh — check skipped"
fi
say ""

# ─────────────────────────────────────────────
# A6. Secrets in memory files
# ─────────────────────────────────────────────
say "Secrets in memory files (kind only — never the value):"
if [[ -f "$_vd_here/secret-scan.sh" ]]; then
  _sec_args=(--memory)
  if _sec_root=$(git rev-parse --show-toplevel 2>/dev/null) && [[ -n "$_sec_root" ]]; then
    [[ -d "$_sec_root/.claude-docs" ]] && _sec_args+=("$_sec_root/.claude-docs")
    [[ -f "$_sec_root/CLAUDE.md" ]]    && _sec_args+=("$_sec_root/CLAUDE.md")
  fi
  _sec_out=$(CLAUDE_HOME="$CLAUDE_HOME" bash "$_vd_here/secret-scan.sh" "${_sec_args[@]}" 2>/dev/null); _sec_rc=$?
  if [[ $_sec_rc -eq 0 ]]; then
    ok "No secrets found in account memory${_sec_root:+ or the docs of this repository}"
  else
    while IFS= read -r _l; do [[ -n "$_l" ]] && warn "$_l"; done <<< "$_sec_out"
    say "      replace the value with the name of its environment variable or file; a reviewed false positive: end the line with secret-scan:allow"
  fi
else
  warn "secret-scan.sh not found next to vault-doctor.sh — check skipped"
fi
say ""

# ─────────────────────────────────────────────
# B. Current repo .claude-docs/ (only if present in cwd)
# ─────────────────────────────────────────────
docs_dir=""
repo_root=""
if git rev-parse --show-toplevel >/dev/null 2>&1; then
  repo_root=$(git rev-parse --show-toplevel 2>/dev/null)
  [[ -d "$repo_root/.claude-docs" ]] && docs_dir="$repo_root/.claude-docs"
fi
if [[ -z "$docs_dir" && -d "$PWD/.claude-docs" ]]; then
  docs_dir="$PWD/.claude-docs"
  repo_root="$PWD"
fi

# Report broken relative markdown links in one file: [text](target.md ...)
# where the target is missing. $1=file, $2=label, $3..=base dirs to resolve against.
_broken=0
_check_links() {
  local file="$1" label="$2"; shift 2
  local target tgt b found
  while IFS= read -r target; do
    [[ -z "$target" ]] && continue
    [[ "$target" =~ ^https?:// || "$target" == \#* ]] && continue
    tgt="${target%%#*}"            # strip anchor
    [[ -z "$tgt" ]] && continue
    # Only validate path-like targets (contain an extension or a slash).
    # Skips prose examples such as the literal `[text](path)` in conventions.md.
    [[ "$tgt" == *.* || "$tgt" == */* ]] || continue
    found=0
    for b in "$@"; do
      [[ -e "$b/$tgt" ]] && { found=1; break; }
    done
    if [[ $found -eq 0 ]]; then
      fail "$label: broken link → $tgt (target file missing)"
      _broken=1
    fi
  done < <(grep -oE '\]\(([^)]+)\)' "$file" 2>/dev/null | sed -E 's/^\]\(//; s/\)$//')
  return 0
}

# Check every `src:` citation in one doc. $1=file, $2=label.
_cite_total=0
_cite_stale=0
_check_citations() {
  local file="$1" label="$2" c path sym sha n in_git=0
  git -C "$repo_root" rev-parse --is-inside-work-tree >/dev/null 2>&1 && in_git=1
  while IFS= read -r c; do
    [[ -z "$c" ]] && continue
    sha=""; sym=""
    if [[ "$c" == *" @ "* ]]; then sha="${c##* @ }"; c="${c%% @ *}"; fi
    if [[ "$c" == *"#"* ]]; then sym="${c#*#}"; path="${c%%#*}"; else path="$c"; fi
    [[ -z "$path" ]] && continue
    _cite_total=$((_cite_total + 1))
    if [[ ! -e "$repo_root/$path" ]]; then
      warn "$label: cited file is gone — $path (the fact that cites it may be stale)"
      _cite_stale=$((_cite_stale + 1)); continue
    fi
    if [[ -n "$sym" ]] && ! grep -qF -- "$sym" "$repo_root/$path" 2>/dev/null; then
      warn "$label: cited symbol '$sym' is no longer in $path"
      _cite_stale=$((_cite_stale + 1)); continue
    fi
    if [[ -n "$sha" && $in_git -eq 1 ]]; then
      if git -C "$repo_root" cat-file -e "${sha}^{commit}" 2>/dev/null; then
        n=$(git -C "$repo_root" rev-list --count "${sha}..HEAD" -- "$path" 2>/dev/null || echo 0)
        if [[ "$n" =~ ^[0-9]+$ && "$n" -ge "$CITE_MAX_COMMITS" ]]; then
          warn "$label: $path changed in $n commits since $sha — re-verify the fact that cites it, then move the citation forward"
          _cite_stale=$((_cite_stale + 1))
        fi
      else
        warn "$label: cited commit $sha is not in this repository (squashed away? cite a commit on the main branch)"
        _cite_stale=$((_cite_stale + 1))
      fi
    fi
  done < <(
    # `src:` lines outside fenced code blocks -> one citation per line, trimmed.
    awk '/^[[:space:]]*```/ { fence = !fence; next } !fence && /^[[:space:]]*src:[[:space:]]/ { sub(/^[[:space:]]*src:[[:space:]]*/, ""); print }' "$file" 2>/dev/null \
      | tr -d '`\r' | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
  )
  return 0
}

# L1a diet: CLAUDE.md loads into every session in the repo. Two cheap signals
# that it is carrying weight it should not.
_lint_l1a() {
  local f="$1" n dup
  n=$(grep -c '' "$f" 2>/dev/null || echo 0)
  if [[ "$n" -gt "$L1A_MAX_LINES" ]]; then
    warn "CLAUDE.md is $n lines (> $L1A_MAX_LINES) — it loads into every session; move reference material to .claude-docs/ and keep commands, MUST / MUST NOT and the doc index"
  fi
  if [[ -f "$repo_root/README.md" ]]; then
    # Long lines present verbatim in both files: overview prose copied from the
    # README, which an agent can read on demand.
    dup=$(awk 'length($0) >= 60' "$f" 2>/dev/null | tr -d '\r' | sort -u \
            | grep -cxFf <(tr -d '\r' < "$repo_root/README.md" | awk 'length($0) >= 60' | sort -u) 2>/dev/null || true)
    if [[ "$dup" =~ ^[0-9]+$ && "$dup" -ge 5 ]]; then
      warn "CLAUDE.md repeats $dup long lines of README.md — link to the README instead of copying it"
    fi
  fi
  return 0
}

if [[ -n "$docs_dir" ]]; then
  say "Repo docs ($docs_dir):"
  index="$docs_dir/index.md"
  for md in "$docs_dir"/*.md; do
    [[ -f "$md" ]] || continue
    base=$(basename "$md")

    # Missing frontmatter (must start with '---')
    if [[ "$(head -n1 "$md" 2>/dev/null)" != "---" ]]; then
      warn "$base: no YAML frontmatter (first line is not '---')"
    fi

    # Orphan: not referenced in index.md (index.md itself exempt)
    if [[ -f "$index" && "$base" != "index.md" ]]; then
      grep -q "$base" "$index" 2>/dev/null || warn "$base: orphaned — not linked from index.md"
    fi

    _check_links "$md" "$base" "$docs_dir" "$(dirname "$md")"
    _check_citations "$md" "$base"
  done

  # L1a entry point: the doc index in <repo>/CLAUDE.md is what routes an agent
  # to L1b. A dead row there sends every session after a file that isn't there.
  if [[ -n "$repo_root" && -f "$repo_root/CLAUDE.md" ]]; then
    _check_links "$repo_root/CLAUDE.md" "CLAUDE.md" "$repo_root"
    _lint_l1a "$repo_root/CLAUDE.md"
  fi

  [[ $_broken -eq 0 ]] && ok "All relative links resolve"
  if [[ $_cite_total -gt 0 ]]; then
    if [[ $_cite_stale -eq 0 ]]; then
      ok "Citations: $_cite_total checked, all current"
    else
      warn "Citations: $_cite_stale of $_cite_total need re-verification"
    fi
  fi
  say ""
else
  say "Repo docs: (no .claude-docs/ in current repo — skipped)"
  say ""
fi

# ─────────────────────────────────────────────
# Summary
# ─────────────────────────────────────────────
say "─────────────────────────────────"
printf 'Pass: \033[32m%d\033[0m  Fail: \033[31m%d\033[0m  Warn: \033[33m%d\033[0m\n' "$pass" "$fail" "$warn"
say ""
[[ $fail -gt 0 ]] && exit 1
exit 0
