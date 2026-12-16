#!/usr/bin/env bash
# bin/rekey.sh — key a project's notes (project.md) by its git remote.
#
#   rekey.sh                 show where this repository's project.md is, and
#                            where the remote key puts it (changes nothing)
#   rekey.sh --move          move the path-keyed project.md under the remote key
#   rekey.sh --from <old>    the remote changed: move the notes kept under the
#                            old remote (a URL or host/owner/repo) to this
#                            repository's current one, and record an alias so a
#                            clone that still names the old remote finds them
#   --dry-run                with --move / --from: say what would happen
#
# Why: the path slug gives one project several memories — a second clone, a
# moved folder, a subdirectory session, another machine's layout. The remote
# (`host/owner/repo`) is the same in all of them. Since v6.25.0 a project with
# no notes yet gets its project.md under the remote key from the start; notes
# that already exist under a path key stay where they are until moved here —
# an upgrade never moves memory on its own.
#
# SESSION.md is not touched: working state belongs to one working copy.
# The `[user YYYY-MM-DD]` sidecar of project.md moves with it.
# Aliases live in $CLAUDE_HOME/memory/.project-aliases (`old-key new-key`).
#
# Exit: 0 done / nothing to do · 1 refused (both files exist, no remote) · 2 usage.

set -uo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/slug.sh
source "$_here/lib/slug.sh"

mode="show"; from=""; dry=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --move)    mode="move"; shift ;;
    --from)    mode="from"; from="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
    --dry-run) dry=1; shift ;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)         printf 'rekey: unknown argument %s\n' "$1" >&2; exit 2 ;;
  esac
done
if [[ "$mode" == "from" && -z "$from" ]]; then
  echo "rekey: --from needs the old remote (a URL or host/owner/repo)" >&2
  exit 2
fi

# Filled in by _resolve_project_file. Named here because a `shellcheck disable`
# directive covers one command only, and these are read all over the script.
project_key=""; project_file=""; project_path_file=""
_resolve_project
_resolve_project_file "$PWD"
key="$project_key"
if [[ -z "$key" ]]; then
  echo "rekey: this directory has no usable git remote — project.md stays keyed by path:"
  echo "  $(_native_path "$project_path_file")"
  exit 1
fi
remote_dir="$CLAUDE_HOME/projects/$(_remote_slug "$key")/memory"
remote_file="$remote_dir/project.md"

_move_notes() {  # $1 = source project.md, $2 = destination directory
  local src="$1" dst_dir="$2" side
  side="${src%/*}/.project.md.user-lines"
  if [[ $dry -eq 1 ]]; then
    echo "  [dry] mv $(_native_path "$src") -> $(_native_path "$dst_dir/project.md")"
    return 0
  fi
  mkdir -p "$dst_dir" || return 1
  mv "$src" "$dst_dir/project.md" || return 1
  [[ -f "$side" ]] && mv "$side" "$dst_dir/.project.md.user-lines"
  echo "  moved: $(_native_path "$src") -> $(_native_path "$dst_dir/project.md")"
}

echo "remote key: $key"
case "$mode" in
  show)
    echo "  by remote: $(_native_path "$remote_file") $([[ -f "$remote_file" ]] && echo '(exists)' || echo '(none)')"
    echo "  by path:   $(_native_path "$project_path_file") $([[ -f "$project_path_file" ]] && echo '(exists)' || echo '(none)')"
    echo "  in use:    $(_native_path "$project_file")"
    if [[ -f "$project_path_file" && ! -f "$remote_file" ]]; then
      echo "  -> 'rekey.sh --move' puts the notes under the remote key (same file for every clone and subdirectory)."
    elif [[ -f "$project_path_file" && -f "$remote_file" ]]; then
      echo "  -> both exist: the remote-keyed file is in use. Merge what is still true from the path-keyed one by hand, then delete it."
    fi
    exit 0
    ;;
  move)
    if [[ ! -f "$project_path_file" ]]; then
      echo "  nothing to move: no path-keyed project.md"
      exit 0
    fi
    if [[ -f "$remote_file" ]]; then
      echo "  refused: both files exist — merge by hand:" >&2
      echo "    $(_native_path "$project_path_file")" >&2
      echo "    $(_native_path "$remote_file")" >&2
      exit 1
    fi
    _move_notes "$project_path_file" "$remote_dir" || exit 1
    exit 0
    ;;
  from)
    old="$from"
    if [[ "$old" == *://* || "$old" == *@*:* ]]; then old=$(_remote_key "$old"); fi
    old="${old,,}"; old="${old%/}"; old="${old%.git}"
    if [[ -z "$old" || "$old" != */* ]]; then
      echo "rekey: cannot read a remote key from '$from'" >&2
      exit 2
    fi
    if [[ "$old" == "$key" ]]; then
      echo "  nothing to do: the old key is the current one"
      exit 0
    fi
    old_file="$CLAUDE_HOME/projects/$(_remote_slug "$old")/memory/project.md"
    if [[ -f "$old_file" && -f "$remote_file" ]]; then
      echo "  refused: notes exist under both keys — merge by hand:" >&2
      echo "    $(_native_path "$old_file")" >&2
      echo "    $(_native_path "$remote_file")" >&2
      exit 1
    fi
    if [[ -f "$old_file" ]]; then
      _move_notes "$old_file" "$remote_dir" || exit 1
    else
      echo "  no notes under the old key ($old) — recording the alias only"
    fi
    alias_file="$CLAUDE_HOME/memory/.project-aliases"
    if grep -qxF -- "$old $key" "$alias_file" 2>/dev/null; then
      echo "  alias already recorded"
    elif [[ $dry -eq 1 ]]; then
      echo "  [dry] alias: $old -> $key"
    else
      mkdir -p "$CLAUDE_HOME/memory" && printf '%s %s\n' "$old" "$key" >> "$alias_file"
      echo "  alias: $old -> $key"
    fi
    exit 0
    ;;
esac
