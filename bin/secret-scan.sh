#!/usr/bin/env bash
# bin/secret-scan.sh — look for secrets in memory files.
#
#   secret-scan.sh --memory          account memory: IDENTITY.md and every
#                                    projects/*/memory/*.md (transcripts excluded)
#   secret-scan.sh <file|dir>...     the files named; a directory means its *.md
#   secret-scan.sh -                 the text on stdin
#
# Prints `file:line: kind` — the kind of secret, never its value. Kinds: API
# keys and tokens of common services, private key blocks, JWTs, bearer tokens,
# credentials inside a URL, and `password = <value>` style assignments.
#
# A reviewed false positive: end the line with `secret-scan:allow`.
# In SESSION.md a value inside <private>…</private> is not flagged (the
# SessionStart hook strips those); anywhere else it is.
#
# Exit: 0 clean · 1 at least one finding · 2 usage.
#
# The same patterns back the PreToolUse guard (hooks/pre-tool-use.sh), which
# refuses to write a secret into a memory file in the first place.

set -uo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/secret-patterns.sh
source "$_here/lib/secret-patterns.sh"

targets=(); memory=0; stdin=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --memory)  memory=1; shift ;;
    -)         stdin=1; shift ;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*)        printf 'secret-scan: unknown option %s\n' "$1" >&2; exit 2 ;;
    *)         targets+=("$1"); shift ;;
  esac
done
if [[ $memory -eq 0 && $stdin -eq 0 && ${#targets[@]} -eq 0 ]]; then
  echo "secret-scan: nothing to scan. Usage: secret-scan.sh --memory | <file|dir>... | -" >&2
  exit 2
fi

files=()
_add_dir() {  # *.md under $1, verbatim transcripts left out
  local f
  while IFS= read -r f; do
    [[ -n "$f" ]] && files+=("$f")
  done < <(find "$1" -type f -name '*.md' -not -path '*/raw/transcripts/*' 2>/dev/null | sort)
}
if [[ $memory -eq 1 ]]; then
  [[ -d "$CLAUDE_HOME/memory" ]] && _add_dir "$CLAUDE_HOME/memory"
  shopt -s nullglob
  for _d in "$CLAUDE_HOME"/projects/*/memory; do _add_dir "$_d"; done
  shopt -u nullglob
fi
for _t in ${targets[@]+"${targets[@]}"}; do
  if [[ -d "$_t" ]]; then _add_dir "$_t"
  elif [[ -f "$_t" ]]; then files+=("$_t")
  else printf 'secret-scan: not found: %s\n' "$_t" >&2
  fi
done

rc=0
if [[ $stdin -eq 1 ]]; then
  _secret_scan_stream "stdin" 0 && rc=1
fi
for _f in ${files[@]+"${files[@]}"}; do
  _pok=0
  [[ "${_f##*/}" == "SESSION.md" ]] && _pok=1
  _secret_scan_stream "$_f" "$_pok" < "$_f" && rc=1
done
exit $rc
