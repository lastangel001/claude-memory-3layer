#!/usr/bin/env bash
# bin/lib/secret-patterns.sh — sourced library: find secrets in text.
#
# Usage: source "${CLAUDE_HOME}/bin/lib/secret-patterns.sh"
#   _secret_scan_stream <label> [private_ok] < text
#     prints one `label:line: kind` per finding — never the value
#     returns 0 when something was found, 1 when the text is clean
#
# `<private>` and `.claude-private` rely on the author marking a secret. This
# catches the one nobody marked. Used by bin/secret-scan.sh (report) and
# hooks/pre-tool-use.sh (refuses the write).
#
# Not flagged:
#   - a line that carries `secret-scan:allow` (a reviewed false positive);
#   - with private_ok=1, text inside <private>…</private> on one line — the
#     SessionStart hook strips those spans from SESSION.md, and only from it,
#     so callers pass 1 for SESSION.md alone;
#   - an assignment whose value is an environment variable name (API_KEY=MY_VAR)
#     or has no digit in it (password: see-the-team-vault).
#
# One grep preselects candidate lines; the kind is decided in bash. No
# interpreter is needed, so the check works the same on a machine with no
# python3, node or jq.

# name<TAB>extended regular expression (valid for grep -E and for [[ =~ ]])
_SECRET_KINDS=(
  $'anthropic-key\tsk-ant-[A-Za-z0-9_-]{20,}'
  $'openai-key\tsk-(proj-)?[A-Za-z0-9_-]{32,}'
  $'github-token\tgh[pousr]_[A-Za-z0-9]{30,}'
  $'github-token\tgithub_pat_[A-Za-z0-9_]{40,}'
  $'gitlab-token\tglpat-[A-Za-z0-9_-]{20,}'
  $'aws-access-key\t(AKIA|ASIA)[0-9A-Z]{16}'
  $'slack-token\txox[baprs]-[A-Za-z0-9-]{10,}'
  $'google-api-key\tAIza[0-9A-Za-z_-]{35}'
  $'private-key\t-----BEGIN [A-Z ]*PRIVATE KEY-----'
  $'jwt\teyJ[A-Za-z0-9_-]{10,}[.]eyJ[A-Za-z0-9_-]{10,}[.][A-Za-z0-9_-]{10,}'
  $'bearer-token\t[Bb]earer[[:space:]]+[A-Za-z0-9._~+/-]{20,}'
  $'url-credentials\t[A-Za-z][A-Za-z0-9+.-]*://[^/[:space:]:@"\'$<{*]+:[^/[:space:]@"\'$<{*]{3,}@'
)
# keyword [quote] : or = [quote] value — matched without regard to case.
_SECRET_ASSIGN_RE='(password|passwd|secret|token|api[_-]?key|secret[_-]?key|access[_-]?key)["'\'']?[[:space:]]*[:=][[:space:]]*["'\'']?([A-Za-z0-9+_=-]{20,})'

_secret_scan_stream() {
  local label="${1:--}" private_ok="${2:-0}" found=1 entry re cand cline n text kind val
  local args=(-e "$_SECRET_ASSIGN_RE")
  for entry in "${_SECRET_KINDS[@]}"; do args+=(-e "${entry#*$'\t'}"); done
  cand=$(tr -d '\r' \
    | { if [[ "$private_ok" == "1" ]]; then sed -e 's/<private>[^<]*<\/private>//g'; else cat; fi; } \
    | grep -n -i -E "${args[@]}" 2>/dev/null || true)
  [[ -n "$cand" ]] || return 1
  while IFS= read -r cline; do
    [[ -n "$cline" ]] || continue
    n="${cline%%:*}"; text="${cline#*:}"
    [[ "$text" == *"secret-scan:allow"* ]] && continue
    kind=""
    for entry in "${_SECRET_KINDS[@]}"; do
      re="${entry#*$'\t'}"
      if [[ "$text" =~ $re ]]; then kind="${entry%%$'\t'*}"; break; fi
    done
    if [[ -z "$kind" ]]; then
      val=""
      shopt -s nocasematch
      if [[ "$text" =~ $_SECRET_ASSIGN_RE ]]; then val="${BASH_REMATCH[2]}"; fi
      shopt -u nocasematch
      if [[ -n "$val" && "$val" == *[0-9]* && ! "$val" =~ ^[A-Z0-9_]+$ ]]; then
        kind="assigned-secret"
      fi
    fi
    if [[ -n "$kind" ]]; then
      printf '%s:%s: %s\n' "$label" "$n" "$kind"
      found=0
    fi
  done <<< "$cand"
  return $found
}
