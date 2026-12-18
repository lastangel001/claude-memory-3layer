#!/usr/bin/env bash
# bin/lib/slug.sh — sourced library: locate the Claude Code project directory
# (~/.claude/projects/<slug>) for the current session.
#
# Usage: source "${CLAUDE_HOME}/bin/lib/slug.sh"
#   _resolve_project [hook_stdin_json] [cwd]   # preferred — see below
#   _compute_slug [cwd]                        # formula only
#
# After _resolve_project returns:
#   $slug                  — project directory name under $CLAUDE_HOME/projects
#   $project_dir           — $CLAUDE_HOME/projects/$slug (where memory/ is read)
#   $canonical_slug        — Claude Code's own directory name (transcripts);
#                            differs from $slug only when $slug_source = legacy
#   $current_cwd_canonical — Windows-style canonical cwd (C:/dev/foo) or $PWD
#   $slug_source           — transcript | formula | legacy
#
# Resolution order (never ask the MODEL to derive a slug — it gets it wrong and
# memory splits across two directories, see gotchas.md):
#   1. transcript — hook stdin JSON carries "transcript_path"; its parent
#      directory name IS the slug Claude Code uses. Exact, no formula needed.
#   2. formula    — Claude Code replaces every non-alphanumeric character of the
#      native cwd with "-":  C:\dev\my_app -> C--dev-my-app,
#      /home/dev/my.app -> -home-dev-my-app. Best effort for non-ASCII paths
#      (per-character vs per-UTF-16-unit) and paths over 200 chars (Claude Code
#      truncates + hashes) — those rely on (1).
#   3. legacy     — the pre-v6.19.0 formula (only "/" and "_" mapped, leading
#      "-" stripped on unix). Used ONLY when the directory from (1)/(2) holds no
#      SESSION.md but the legacy one does, so an upgrade never hides existing
#      memory. doctor.sh reports such directories for a manual move.

# Echo a string field of a hook stdin JSON blob (transcript_path, file_path) with every path
# separator normalized to "/" (C:/Users/u/.claude/projects/<slug>/<id>.jsonl),
# or nothing. Pure bash on purpose: hooks run on every event, an interpreter
# spawn costs 100+ ms on Git Bash.
#
# The substitutions below are deliberately UNQUOTED assignments with the
# separator kept in a variable: backslash patterns inside "${var//…}" are
# parsed differently across bash versions and inside eval.
_json_path_field() {  # $1 = JSON, $2 = field name -> the string value as a "/" path
  local json="${1:-}" field="${2:-}" tp="" sep=$'\x01'
  local re='"'"$field"'"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
  if [[ "$json" =~ $re ]]; then
    tp=${BASH_REMATCH[1]}
    # JSON "\\" is one path backslash. Park it first: in C:\\users\\… the pair
    # followed by "u" is NOT a \uXXXX escape and must not be mistaken for one.
    tp=${tp//\\\\/$sep}
    # A real \uXXXX escape is decoded to UTF-8 bytes by hand: printf's own \u
    # depends on the locale, and hooks run under a byte one. One it cannot
    # take (a surrogate pair, a control character, a short escape) gives ""
    # and the caller falls back.
    local u_re='\\u([0-9A-Fa-f]{4})' hex ch
    while [[ $tp =~ $u_re ]]; do
      hex=${BASH_REMATCH[1]}
      ch=$(_utf8_from_hex "$hex") || { tp=""; break; }
      [[ $ch == '\' ]] && ch=$sep
      tp=${tp//"\\u$hex"/"$ch"}
    done
    if [[ $tp == *\\u* ]]; then
      tp=""
    else
      tp=${tp//\\\///}        # JSON "\/" -> "/"
      tp=${tp//$sep//}        # parked backslash -> "/"
    fi
  fi
  printf '%s' "$tp"
}

# $1 = four hex digits -> that code point as UTF-8 bytes; fails on a control
# character or a UTF-16 surrogate half (an emoji arrives as a pair).
_utf8_from_hex() {
  local c=$((16#$1)) f
  (( c >= 0x20 )) || return 1
  (( c < 0xD800 || c > 0xDFFF )) || return 1
  if (( c < 0x80 )); then
    printf -v f '\\x%02x' "$c"
  elif (( c < 0x800 )); then
    printf -v f '\\x%02x\\x%02x' $((0xC0 | c >> 6)) $((0x80 | (c & 0x3F)))
  else
    printf -v f '\\x%02x\\x%02x\\x%02x' $((0xE0 | c >> 12)) $((0x80 | ((c >> 6) & 0x3F))) $((0x80 | (c & 0x3F)))
  fi
  # shellcheck disable=SC2059  # f holds only \xHH escapes built above
  printf "$f"
}

_transcript_path_from_json() { _json_path_field "${1:-}" transcript_path; }

# Echo the "session_id" value from a hook stdin JSON blob, or nothing.
_session_id_from_json() {
  local json="${1:-}"
  local re='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_-]+)"'
  if [[ "$json" =~ $re ]]; then printf '%s' "${BASH_REMATCH[1]}"; fi
}

# Pre-v6.19.0 formula, kept only for the legacy-directory fallback.
_legacy_slug() {
  local _cwd="${1:-$PWD}" s=""
  if [[ "$_cwd" =~ ^/([a-zA-Z])/(.*)$ ]]; then
    local _rest="${BASH_REMATCH[2]}"
    s="${BASH_REMATCH[1]^^}--${_rest//\//-}"
  elif [[ "$_cwd" =~ ^/([a-zA-Z])/?$ ]]; then
    s="${BASH_REMATCH[1]^^}-"
  else
    s="${_cwd//\//-}"
    s="${s#-}"
  fi
  printf '%s' "${s//_/-}"
}

# Formula slug. Sets $slug and $current_cwd_canonical.
# shellcheck disable=SC2034  # slug + current_cwd_canonical are set FOR the sourcing script
_compute_slug() {
  local _cwd="${1:-$PWD}"
  slug=""
  current_cwd_canonical=""

  if [[ "$_cwd" =~ ^/([a-zA-Z])/(.*)$ ]]; then
    # MSYS /c/dev/foo == native C:\dev\foo -> "C" + ":" + "\" + rest
    local _drive="${BASH_REMATCH[1]^^}"
    local _rest="${BASH_REMATCH[2]}"
    slug="${_drive}--${_rest//[^a-zA-Z0-9]/-}"
    current_cwd_canonical="${_drive}:/${_rest}"
  elif [[ "$_cwd" =~ ^/([a-zA-Z])/?$ ]]; then
    local _drive="${BASH_REMATCH[1]^^}"
    slug="${_drive}--"
    current_cwd_canonical="${_drive}:/"
  else
    slug="${_cwd//[^a-zA-Z0-9]/-}"
    current_cwd_canonical="$_cwd"
  fi
}

# Resolve the project directory. $1 = hook stdin JSON (may be empty), $2 = cwd.
# shellcheck disable=SC2034  # outputs are consumed by the sourcing script
_resolve_project() {
  local _json="${1:-}" _cwd="${2:-$PWD}"
  local _home="${CLAUDE_HOME:-$HOME/.claude}"
  _compute_slug "$_cwd"
  slug_source="formula"

  local _tp _dir _name
  _tp=$(_transcript_path_from_json "$_json")
  if [[ -n "$_tp" ]]; then
    _dir="${_tp%/*}"             # drop the <session-id>.jsonl component
    _name="${_dir##*/}"
    # A real slug holds only alphanumerics and dashes; anything else means the
    # path was not what we expected — keep the formula result.
    if [[ -n "$_name" && "$_name" =~ ^[A-Za-z0-9-]+$ ]]; then
      slug="$_name"
      slug_source="transcript"
    fi
  fi

  # The directory Claude Code itself uses (transcripts live here) — stays put
  # even when memory is read from a legacy directory below.
  canonical_slug="$slug"
  project_dir="$_home/projects/$slug"

  if [[ ! -f "$project_dir/memory/SESSION.md" ]]; then
    local _legacy
    _legacy=$(_legacy_slug "$_cwd")
    if [[ -n "$_legacy" && "$_legacy" != "$slug" \
          && -f "$_home/projects/$_legacy/memory/SESSION.md" ]]; then
      slug="$_legacy"
      project_dir="$_home/projects/$slug"
      slug_source="legacy"
    fi
  fi
}

# For a LINKED git worktree, echo the root of the MAIN worktree (in the same
# path form `_compute_slug` accepts); echo nothing for a main checkout, a bare
# repository or a non-repository. Used to share project.md — project-level
# knowledge — across worktrees, while SESSION.md stays per worktree.
_main_worktree_root() {
  local cwd="${1:-$PWD}" common gitdir root rest
  common=$(git -C "$cwd" rev-parse --git-common-dir 2>/dev/null) || return 0
  gitdir=$(git -C "$cwd" rev-parse --git-dir 2>/dev/null) || return 0
  [[ -n "$common" && "$common" != "$gitdir" ]] || return 0
  case "$common" in
    /*|[A-Za-z]:*) ;;
    *) common="$cwd/$common" ;;   # relative to cwd
  esac
  common=${common//\\//}
  [[ "${common##*/}" == ".git" ]] || return 0
  root="${common%/.git}"
  if [[ "$root" =~ ^([A-Za-z]):/(.*)$ ]]; then
    rest=${BASH_REMATCH[2]}
    root="/${BASH_REMATCH[1],,}/${rest}"
  fi
  printf '%s' "$root"
}

# Echo a path in the form the model's file tools accept on this platform:
# /c/Users/x -> C:/Users/x under Git Bash/MSYS, unchanged elsewhere.
_native_path() {
  local p="$1"
  if [[ "$p" =~ ^/([a-zA-Z])/(.*)$ ]]; then
    case "$(uname -s 2>/dev/null || echo unknown)" in
      MINGW*|MSYS*|CYGWIN*) p="${BASH_REMATCH[1]^^}:/${BASH_REMATCH[2]}" ;;
    esac
  fi
  printf '%s' "$p"
}

# --- Git position: revision, branch, dirty flag (v6.25.0) ---------------------
# One git call. Sets $git_rev (7 chars, empty outside a repository or before the
# first commit), $git_branch ("detached" for a detached HEAD) and $git_dirty
# ("+" when tracked files differ from HEAD, else empty; untracked files do not
# count — `-uno` keeps the call cheap in large trees).
# shellcheck disable=SC2034  # outputs are consumed by the sourcing script
_git_position() {
  local _cwd="${1:-$PWD}" _out _line
  git_rev=""; git_branch=""; git_dirty=""
  _out=$(git -C "$_cwd" status --porcelain=v2 --branch -uno 2>/dev/null) || return 0
  while IFS= read -r _line; do
    _line="${_line%$'\r'}"
    case "$_line" in
      "# branch.oid "*)  git_rev="${_line#\# branch.oid }" ;;
      "# branch.head "*) git_branch="${_line#\# branch.head }" ;;
      "#"*) ;;
      ?*) git_dirty="+" ;;
    esac
  done <<< "$_out"
  [[ "$git_rev" == "(initial)" ]] && git_rev=""
  git_rev="${git_rev:0:7}"
  [[ "$git_branch" == "(detached)" ]] && git_branch="detached"
  return 0
}

# Echo the record stamp `rev: <sha>[+] branch: <name> session: <id>` built from
# the variables _git_position set and a session id ($1, shortened to 8 chars).
# Parts that are unknown are left out; echoes nothing when all are.
_record_stamp() {
  local _sid="${1:-}" _s=""
  [[ -n "${git_rev:-}" ]]    && _s="rev: ${git_rev}${git_dirty:-}"
  [[ -n "${git_branch:-}" ]] && _s="${_s}${_s:+ }branch: ${git_branch}"
  [[ -n "$_sid" ]]           && _s="${_s}${_s:+ }session: ${_sid:0:8}"
  printf '%s' "$_s"
}

# --- project.md keyed by the git remote (v6.25.0) -----------------------------
# The path slug gives one project several memories: a second clone, a moved
# folder, a subdirectory session. The remote is the same in all of them.

# Echo `host/owner/repo` (lower case) for a remote URL; nothing for a local
# path, a file:// URL or anything unrecognised.
_remote_key() {
  local url="${1:-}" host="" path=""
  url="${url%$'\r'}"
  url="${url%/}"
  url="${url%.git}"
  case "$url" in file:*|/*|.*|"") return 0 ;; esac
  if [[ "$url" =~ ^[A-Za-z][A-Za-z0-9+.-]*://([^/]+)/(.+)$ ]]; then
    host="${BASH_REMATCH[1]}"; path="${BASH_REMATCH[2]}"
  elif [[ "$url" =~ ^([^/:@]+@)?([^/:@]+):([^/].*)$ ]]; then   # scp form: git@host:owner/repo
    host="${BASH_REMATCH[2]}"; path="${BASH_REMATCH[3]}"
    [[ ${#host} -le 1 ]] && return 0                          # C:/repos/x is a drive, not a host
  else
    return 0
  fi
  host="${host##*@}"     # user[:password]@
  host="${host%%:*}"     # :port
  path="${path%/}"
  [[ -n "$host" && -n "$path" ]] || return 0
  local key="${host}/${path}"
  printf '%s' "${key,,}"
}

# Echo the project directory name for a remote key:
# github.com/owner/repo -> git-github-com--owner--repo. A path slug starts with
# "-" (unix) or "X--" (Windows drive), so the two name spaces cannot collide.
_remote_slug() {
  local key="${1:-}" part out="" parts=()
  [[ -n "$key" ]] || return 0
  IFS=/ read -r -a parts <<< "$key"
  for part in ${parts[@]+"${parts[@]}"}; do
    [[ -n "$part" ]] || continue
    part="${part//[^a-zA-Z0-9]/-}"
    out="${out}${out:+--}${part}"
  done
  [[ -n "$out" ]] && printf 'git-%s' "$out"
  return 0
}

# Echo the key an alias file maps $1 to, or $1 itself. The file
# ($CLAUDE_HOME/memory/.project-aliases, written by bin/rekey.sh) holds
# `old-key new-key` lines: a clone that still names the old remote keeps
# reading the notes that moved with the new one.
_remote_alias() {
  local key="${1:-}" f="${CLAUDE_HOME:-$HOME/.claude}/memory/.project-aliases" old new hops=0
  if [[ -n "$key" && -f "$f" ]]; then
    while [[ $hops -lt 5 ]]; do
      local hit=""
      while read -r old new _; do
        new="${new%$'\r'}"
        if [[ "$old" == "$key" && -n "$new" && "$new" != "$key" ]]; then hit="$new"; break; fi
      done < "$f"
      [[ -n "$hit" ]] || break
      key="$hit"; hops=$((hops + 1))
    done
  fi
  printf '%s' "$key"
}

# Echo the remote key of the repository at $1 (default cwd): `origin`, or the
# only remote when there is no origin; aliases applied. Nothing when there is
# no usable remote or CLAUDE_MEMORY_REMOTE_KEY=0.
_project_remote_key() {
  local _cwd="${1:-$PWD}" _url="" _remotes=""
  [[ "${CLAUDE_MEMORY_REMOTE_KEY:-1}" == "0" ]] && return 0
  _url=$(git -C "$_cwd" remote get-url origin 2>/dev/null || true)
  if [[ -z "$_url" ]]; then
    _remotes=$(git -C "$_cwd" remote 2>/dev/null || true)
    _remotes="${_remotes//$'\r'/}"
    if [[ -n "$_remotes" && "$_remotes" != *$'\n'* ]]; then
      _url=$(git -C "$_cwd" remote get-url "$_remotes" 2>/dev/null || true)
    fi
  fi
  [[ -n "$_url" ]] || return 0
  _remote_alias "$(_remote_key "$_url")"
}

# Decide which project.md this session uses. Call after _resolve_project.
# Sets:
#   $project_file        — absolute path
#   $project_file_source — remote | worktree | path
#   $project_key         — host/owner/repo, or empty
#   $project_path_file   — the path-keyed file (the main checkout's for a linked
#                          worktree); differs from $project_file when the remote
#                          key is in use
# Order: the remote-keyed file when it exists; else the path-keyed file when IT
# exists (an upgrade never hides or silently moves notes — bin/rekey.sh moves
# them); else, for a project with no notes yet, the remote-keyed path.
# shellcheck disable=SC2034,SC2154  # outputs for the sourcing script; project_dir from _resolve_project
_resolve_project_file() {
  local _cwd="${1:-$PWD}" _home="${CLAUDE_HOME:-$HOME/.claude}" _wt="" _wt_slug="" _rslug=""
  # Stands on its own: a caller that has not resolved the project yet gets it
  # resolved here, instead of a path built from an empty directory name.
  [[ -n "${project_dir:-}" ]] || _resolve_project
  project_path_file="${project_dir}/memory/project.md"
  project_file_source="path"
  project_key=""
  _wt=$(_main_worktree_root "$_cwd" || true)
  if [[ -n "$_wt" ]]; then
    _wt_slug=$( _compute_slug "$_wt"; printf '%s' "$slug" )
    if [[ -n "$_wt_slug" ]]; then
      project_path_file="$_home/projects/${_wt_slug}/memory/project.md"
      project_file_source="worktree"
    fi
  fi
  project_file="$project_path_file"
  project_key=$(_project_remote_key "$_cwd" || true)
  if [[ -n "$project_key" ]]; then
    _rslug=$(_remote_slug "$project_key")
    if [[ -n "$_rslug" ]]; then
      local _remote_file="$_home/projects/${_rslug}/memory/project.md"
      if [[ -f "$_remote_file" || ! -f "$project_path_file" ]]; then
        project_file="$_remote_file"
        project_file_source="remote"
      fi
    fi
  fi
  return 0
}

# --- Session scope (v6.25.0) --------------------------------------------------
# CLAUDE_MEMORY_SCOPE limits what /recall and the memory MCP tools search:
#   unset or "all"  — every project (the behaviour before v6.25.0)
#   "self"          — this project only
#   a list          — this project plus the named ones; comma or space
#                     separated; a project directory name (C--dev-app) or a
#                     remote key (github.com/owner/repo)
# It keeps other projects' memory out of a context. It is NOT an access
# boundary: the files stay readable to anything that opens them by path.
_memory_scope_active() {
  [[ -n "${CLAUDE_MEMORY_SCOPE:-}" && "${CLAUDE_MEMORY_SCOPE}" != "all" ]]
}

# Echo the project directory names the scope adds to the session's own, one per line.
_memory_scope_list() {
  local raw="${CLAUDE_MEMORY_SCOPE:-}" w words=()
  raw="${raw//,/ }"
  read -r -a words <<< "$raw"
  for w in ${words[@]+"${words[@]}"}; do
    case "$w" in self|all|"") continue ;; esac
    if [[ "$w" == */* ]]; then
      w=$(_remote_slug "${w,,}")
    fi
    if [[ "$w" =~ ^[A-Za-z0-9-]+$ ]]; then printf '%s\n' "$w"; fi
  done
  return 0
}

# --- The Brief of a project.md (v6.25.0) --------------------------------------
# Print the Brief section of the file $1: from a `# Brief` or `## Brief` heading
# to the next heading of the same or a higher level. Headings inside fenced
# code blocks do not count. Prints nothing when the file has no Brief.
# The SessionStart hook inlines it (up to 3000 characters) instead of having
# the agent read the whole file; vault-doctor.sh measures it the same way.
_project_brief() {
  [[ -f "${1:-}" ]] || return 0
  tr -d '\r' < "$1" 2>/dev/null | awk '
    /^```/ { fence = !fence }
    !on && !fence && /^##? Brief[[:space:]]*$/ { on = 1; lvl = length($1); next }
    on && !fence && /^##? / { if (length($1) <= lvl) exit }
    on { print }' || true
  return 0
}

# --- Length in characters, whatever the locale (v6.25.1) ----------------------
# `${#var}` counts BYTES when the shell runs under C/POSIX — and a hook does:
# Claude Code starts it with no LANG / LC_ALL on Windows. A cap documented in
# characters then halves for Cyrillic and shrinks to a third for CJK. Count the
# way that does not depend on the locale: drop the UTF-8 continuation bytes
# (0x80-0xBF), what is left is one byte per character.
_char_len() {
  local LC_ALL=C _cl_s="${1:-}"
  _cl_s=${_cl_s//[$'\x80'-$'\xbf']/}
  printf '%s\n' "${#_cl_s}"
}

# Cut each line of stdin to $1 characters (UTF-8), appending $2 to a line that
# was cut. Counted in bytes under LC_ALL=C, skipping continuation bytes, so the
# result is the same under any locale and never splits a letter: `cut -c` and
# awk substr() count bytes under a byte locale and gave Cyrillic half the room.
_char_cut() {
  LC_ALL=C awk -v max="${1:-240}" -v tail="${2:-}" '
    BEGIN { cont = "[" sprintf("%c", 128) "-" sprintf("%c", 191) "]" }
    {
      if (length($0) <= max) { print; next }
      n = 0; out = ""; len = length($0)
      for (i = 1; i <= len; i++) {
        c = substr($0, i, 1)
        if (c !~ cont && ++n > max) break
        out = out c
      }
      if (i <= len) out = out tail
      print out
    }'
}

# --- The latest Timeline lines of a project.md (v6.25.1) ----------------------
# Print the $2 (default 5) latest bullet lines of the Timeline section of the
# file $1, the oldest of them first. The section runs from a `# Timeline` or
# `## Timeline` heading to the next heading of the same or a higher level;
# fenced code blocks do not count.
# "Latest" goes by the date a line starts with (`- YYYY-MM-DD`), not by its
# place in the file: some files are appended to, some grow from the top, some
# are in no order at all. A line with no date keeps the date of its neighbour,
# and lines of one day keep the order they were written in (a file whose first
# date is later than its last one is read bottom-up).
_project_timeline_latest() {
  [[ -f "${1:-}" ]] || return 0
  local _tl_n="${2:-5}"
  [[ "$_tl_n" =~ ^[0-9]+$ ]] || _tl_n=5
  tr -d '\r' < "$1" 2>/dev/null | awk '
    function datekey(s,   t) {
      if (match(s, /^[[:space:]]*-[[:space:]]+[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)) {
        t = substr(s, RSTART, RLENGTH)
        return substr(t, length(t) - 9)
      }
      return ""
    }
    /^```/ { fence = !fence }
    !on && !fence && /^##? Timeline/ { on = 1; lvl = length($1); next }
    on && !fence && /^##? / { if (length($1) <= lvl) exit }
    on && !fence && /^[[:space:]]*-[[:space:]]/ { line[++c] = $0 }
    END {
      first = ""; last = ""
      for (i = 1; i <= c; i++) { d = datekey(line[i]); if (d != "") { if (first == "") first = d; last = d } }
      desc = (first != "" && first > last)
      prev = "0000-00-00"
      for (k = 1; k <= c; k++) {
        i = desc ? c - k + 1 : k
        d = datekey(line[i]); if (d == "") d = prev; else prev = d
        printf "%s\t%s\n", d, line[i]
      }
    }' | LC_ALL=C sort -s -t "$(printf '\t')" -k1,1 | tail -n "$_tl_n" | cut -f2- || true
  return 0
}
