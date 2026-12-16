#!/usr/bin/env bash
# bin/lib/repo-config.sh — sourced library: what a repository tells memory about
# itself. One optional file at the repository root, `.claude-memory`:
#
#     task_dir: docs/tasks/<KEY>
#     task_key: [A-Z][A-Z0-9]+-[0-9]+
#
# task_dir — where a task's shared files live (plan, acceptance criteria,
#            contracts, assumptions, decisions with reasons). `<KEY>` is
#            replaced by the task key. Relative to the repository root.
# task_key — extended regular expression that finds the key in the branch name
#            (the first capture group when it has one, else the whole match).
#            Default: a tracker key such as ABC-123.
#
# Usage: source "${CLAUDE_HOME}/bin/lib/repo-config.sh"
#   _task_folder <repo-root> <branch>
# Sets $task_key, $task_dir (relative, key filled in) and $task_dir_exists
# (1 | 0). All empty / 0 when the repository has no `.claude-memory`, names no
# task_dir, or the branch carries no key. A repository without the file behaves
# exactly as before.
#
# Nothing here is executed: the pattern is only matched, and the key may hold
# letters, digits, dot, dash and underscore — it cannot leave the repository.

# shellcheck disable=SC2034  # outputs are consumed by the sourcing script
_task_folder() {
  local root="${1:-}" branch="${2:-}" conf line k v pat="" re='[A-Z][A-Z0-9]+-[0-9]+'
  task_key=""; task_dir=""; task_dir_exists=0
  [[ -n "$root" && -n "$branch" ]] || return 0
  conf="$root/.claude-memory"
  [[ -f "$conf" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" == *:* ]] || continue
    k="${line%%:*}"; v="${line#*:}"
    k="${k#"${k%%[![:space:]]*}"}"; k="${k%"${k##*[![:space:]]}"}"
    v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
    case "$k" in
      task_dir) pat="$v" ;;
      task_key) [[ -n "$v" ]] && re="$v" ;;
    esac
  done < "$conf"
  [[ "$pat" == *"<KEY>"* ]] || return 0
  case "$pat" in /*|[A-Za-z]:*|*..*|*\\*) return 0 ;; esac
  # An invalid expression makes [[ =~ ]] fail with a message — keep it quiet.
  if { [[ "$branch" =~ $re ]]; } 2>/dev/null; then
    task_key="${BASH_REMATCH[1]:-${BASH_REMATCH[0]}}"
  fi
  if [[ ! "$task_key" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    task_key=""
    return 0
  fi
  task_dir="${pat//<KEY>/$task_key}"
  task_dir="${task_dir%/}"
  [[ -d "$root/$task_dir" ]] && task_dir_exists=1
  return 0
}
