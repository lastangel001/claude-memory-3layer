#!/usr/bin/env bats
# Tests for bin/lib/slug.sh — project directory resolution: transcript path
# (exact), formula (every non-alphanumeric -> "-"), legacy-directory fallback.

load helpers

setup() {
  setup_claude_home
  source "$REPO_ROOT/bin/lib/slug.sh"
}

teardown() {
  teardown_claude_home
}

@test "formula: underscore, dot and space all map to a dash" {
  _compute_slug "/c/dev/my_app"
  [ "$slug" = "C--dev-my-app" ]
  _compute_slug "/c/Users/Jo/My Docs 2026/site.com"
  [ "$slug" = "C--Users-Jo-My-Docs-2026-site-com" ]
}

@test "formula: unix path keeps the leading dash" {
  _compute_slug "/home/dev/my.app"
  [ "$slug" = "-home-dev-my-app" ]
  [ "$current_cwd_canonical" = "/home/dev/my.app" ]
}

@test "formula: MSYS drive path yields Windows-style canonical cwd" {
  _compute_slug "/c/dev/foo"
  [ "$current_cwd_canonical" = "C:/dev/foo" ]
}

@test "transcript_path (Windows, JSON-escaped backslashes) gives the slug" {
  _resolve_project '{"session_id":"s","transcript_path":"C:\\Users\\u\\.claude\\projects\\C--real-slug\\abc.jsonl","cwd":"C:\\x"}' "/c/somewhere/else"
  [ "$slug" = "C--real-slug" ]
  [ "$slug_source" = "transcript" ]
  [ "$project_dir" = "$TEST_CLAUDE_HOME/projects/C--real-slug" ]
}

@test "escaped backslash followed by u is a path, not a unicode escape" {
  # C:\\Users\\user\\… contains the characters \\u — must not trip the \uXXXX guard.
  _resolve_project '{"transcript_path":"C:\\Users\\user\\.claude\\projects\\C--real-slug\\abc.jsonl"}' "/c/else"
  [ "$slug" = "C--real-slug" ]
  [ "$slug_source" = "transcript" ]
}

@test "a real unicode escape in transcript_path is decoded" {
  _resolve_project '{"transcript_path":"/home/\u0444/.claude/projects/-home-x/abc.jsonl"}' "/c/dev/foo"
  [ "$slug" = "-home-x" ]
  [ "$slug_source" = "transcript" ]
}

@test "_json_path_field decodes a uXXXX escape to UTF-8 under any locale; one it cannot take gives nothing" {
  [ "$(LC_ALL=C _json_path_field '{"file_path":"C:\\Users\\\u0444\u0430\\memory\\SESSION.md"}' file_path)" = 'C:/Users/фа/memory/SESSION.md' ]
  [ "$(_json_path_field '{"file_path":"/a/\u4e2d\u0041/x\u005cy.md"}' file_path)" = '/a/中A/x/y.md' ]
  [ -z "$(_json_path_field '{"file_path":"/a/\ud83d\ude00/SESSION.md"}' file_path)" ]
  [ -z "$(_json_path_field '{"file_path":"/a/\u0001/SESSION.md"}' file_path)" ]
  [ -z "$(_json_path_field '{"file_path":"/a/\u44/SESSION.md"}' file_path)" ]
}

@test "JSON-escaped forward slashes are accepted" {
  _resolve_project '{"transcript_path":"\/home\/u\/.claude\/projects\/-home-u-proj\/abc.jsonl"}' "/other"
  [ "$slug" = "-home-u-proj" ]
}

@test "transcript_path (unix) gives the slug, leading dash intact" {
  _resolve_project '{"transcript_path":"/home/u/.claude/projects/-home-u-proj/abc.jsonl"}' "/other"
  [ "$slug" = "-home-u-proj" ]
  [ "$slug_source" = "transcript" ]
}

@test "no transcript_path falls back to the formula" {
  _resolve_project '{"tool_name":"Read"}' "/c/dev/my_app"
  [ "$slug" = "C--dev-my-app" ]
  [ "$slug_source" = "formula" ]
}

@test "implausible transcript directory name is ignored" {
  _resolve_project '{"transcript_path":"/weird/dir with space/abc.jsonl"}' "/c/dev/foo"
  [ "$slug" = "C--dev-foo" ]
  [ "$slug_source" = "formula" ]
}

@test "legacy directory is used when only it holds SESSION.md" {
  mkdir -p "$TEST_CLAUDE_HOME/projects/home-dev-my.app/memory"
  printf '# Goal\nx\n' > "$TEST_CLAUDE_HOME/projects/home-dev-my.app/memory/SESSION.md"
  _resolve_project "" "/home/dev/my.app"
  [ "$slug" = "home-dev-my.app" ]
  [ "$slug_source" = "legacy" ]
}

@test "canonical directory wins when it already holds SESSION.md" {
  mkdir -p "$TEST_CLAUDE_HOME/projects/home-dev-my.app/memory" \
           "$TEST_CLAUDE_HOME/projects/-home-dev-my-app/memory"
  printf 'old\n' > "$TEST_CLAUDE_HOME/projects/home-dev-my.app/memory/SESSION.md"
  printf 'new\n' > "$TEST_CLAUDE_HOME/projects/-home-dev-my-app/memory/SESSION.md"
  _resolve_project "" "/home/dev/my.app"
  [ "$slug" = "-home-dev-my-app" ]
  [ "$slug_source" = "formula" ]
}

# --- helpers added in v6.25.0 ---

@test "_json_path_field reads any path field; a Windows path comes back with forward slashes" {
  source "$REPO_ROOT/bin/lib/slug.sh"
  [ "$(_json_path_field '{"tool_input":{"file_path":"C:\\repo\\.claude-docs\\gotchas.md","content":"x"}}' file_path)" = 'C:/repo/.claude-docs/gotchas.md' ]
  [ "$(_json_path_field '{"file_path":"/repo/CLAUDE.md"}' file_path)" = '/repo/CLAUDE.md' ]
  [ -z "$(_json_path_field '{"other":"x"}' file_path)" ]
}

@test "_git_position and _record_stamp: rev, branch, dirty mark, short session id" {
  source "$REPO_ROOT/bin/lib/slug.sh"
  d="$(mktemp -d)"; cd "$d"
  _git_position "$PWD"
  [ -z "$git_rev" ]
  [ "$(_record_stamp abc)" = "session: abc" ]   # outside git: the session id alone
  git init -q . 2>/dev/null
  printf 'x\n' > f && git add f
  git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m init
  git checkout -q -b topic
  _git_position "$PWD"
  [ "$git_rev" = "$(git rev-parse --short=7 HEAD)" ]
  [ "$git_branch" = "topic" ]
  [ -z "$git_dirty" ]
  [ "$(_record_stamp 0123456789abcdef)" = "rev: $git_rev branch: topic session: 01234567" ]
  printf 'y\n' >> f
  _git_position "$PWD"
  [ "$git_dirty" = "+" ]
  printf 'u\n' > untracked
  git checkout -q f
  _git_position "$PWD"
  [ -z "$git_dirty" ]
  cd /; rm -rf "$d"
}

@test "_project_brief: from the Brief heading to the next heading of the same level" {
  source "$REPO_ROOT/bin/lib/slug.sh"
  f="$(mktemp)"
  printf '# P\n## Brief\none\n### sub\ntwo\n## Next\nthree\n' > "$f"
  out="$(_project_brief "$f")"
  [[ "$out" == *"one"* && "$out" == *"### sub"* && "$out" == *"two"* ]]
  [[ "$out" != *"three"* ]]
  printf '# P\nno brief here\n' > "$f"
  [ -z "$(_project_brief "$f")" ]
  [ -z "$(_project_brief "$f.missing")" ]
  rm -f "$f"
}

@test "_memory_scope_list: names pass through, a remote key becomes its directory name" {
  source "$REPO_ROOT/bin/lib/slug.sh"
  CLAUDE_MEMORY_SCOPE="self,C--dev-shared example.invalid/acme/widgets"
  _memory_scope_active
  out="$(_memory_scope_list | tr '\n' ' ')"
  [[ "$out" == *"C--dev-shared"* ]]
  [[ "$out" == *"git-example-invalid--acme--widgets"* ]]
  [[ "$out" != *"self"* ]]
  CLAUDE_MEMORY_SCOPE="all"
  ! _memory_scope_active
  unset CLAUDE_MEMORY_SCOPE
  ! _memory_scope_active
}

@test "_task_folder: key from the branch, folder from the repository's file" {
  source "$REPO_ROOT/bin/lib/repo-config.sh"
  d="$(mktemp -d)"
  _task_folder "$d" "feature/ABC-12-x"
  [ -z "$task_key" ]
  printf '# comment\ntask_dir: docs/tasks/<KEY>\n' > "$d/.claude-memory"
  _task_folder "$d" "feature/ABC-12-x"
  [ "$task_key" = "ABC-12" ]
  [ "$task_dir" = "docs/tasks/ABC-12" ]
  [ "$task_dir_exists" = "0" ]
  mkdir -p "$d/docs/tasks/ABC-12"
  _task_folder "$d" "feature/ABC-12-x"
  [ "$task_dir_exists" = "1" ]
  _task_folder "$d" "main"
  [ -z "$task_key" ]
  printf 'task_dir: /abs/<KEY>\n' > "$d/.claude-memory"
  _task_folder "$d" "feature/ABC-12-x"
  [ -z "$task_key" ]
  printf 'task_dir: docs/<KEY>\ntask_key: ([unclosed\n' > "$d/.claude-memory"
  _task_folder "$d" "feature/ABC-12-x"
  [ -z "$task_key" ]
  rm -rf "$d"
}

# --- v6.25.1: sizes in characters, Timeline by date ---------------------------

@test "_char_len: counts characters, not bytes, whatever the locale" {
  s='заметка проекта — 12'          # 20 characters, 35 bytes
  [ "$(_char_len "$s")" = "20" ]
  [ "$(_char_len "")" = "0" ]
  [ "$(_char_len "plain ascii")" = "11" ]
  run env LC_ALL=C bash -c 'source "$1"; _char_len "$2"' _ "$REPO_ROOT/bin/lib/slug.sh" "$s"
  [ "$output" = "20" ]
  run bash -c 'export LC_ALL=C.UTF-8 2>/dev/null; source "$1"; _char_len "$2"' _ "$REPO_ROOT/bin/lib/slug.sh" "$s"
  [ "${lines[${#lines[@]}-1]}" = "20" ]
}

@test "_char_cut: cuts at characters, not bytes, whatever the locale; the tail marks a cut line only" {
  run bash -c 'source "$1"; printf "абвгдеёжзи\nshort\nабвгд\nаб中cdef\n" | _char_cut 5 " [...]"' _ "$REPO_ROOT/bin/lib/slug.sh"
  [ "${lines[0]}" = "абвгд [...]" ]
  [ "${lines[1]}" = "short" ]
  [ "${lines[2]}" = "абвгд" ]
  [ "${lines[3]}" = "аб中cd [...]" ]
  run env LC_ALL=C bash -c 'source "$1"; printf "абвгдеёжзи\n" | _char_cut 3' _ "$REPO_ROOT/bin/lib/slug.sh"
  [ "$output" = "абв" ]
}

@test "_char_len: leaves the caller's locale alone" {
  before="${LC_ALL-unset}"
  _char_len "привет" >/dev/null
  [ "${LC_ALL-unset}" = "$before" ]
}

@test "_project_timeline_latest: an appended file gives its last lines, oldest first" {
  f="$(mktemp)"
  printf '# P\n## Timeline\n- 2026-01-01: one\n- 2026-01-02: two\n- 2026-01-03: three\n- 2026-01-04: four\n## Next\n- 2026-09-09: not timeline\n' > "$f"
  out="$(_project_timeline_latest "$f" 3)"
  [ "$out" = "$(printf -- '- 2026-01-02: two\n- 2026-01-03: three\n- 2026-01-04: four')" ]
  rm -f "$f"
}

@test "_project_timeline_latest: a file that grows from the top still gives the newest lines" {
  f="$(mktemp)"
  printf '## Timeline\n\n- 2026-03-09: newest\n- 2026-03-08: b second of the day\n- 2026-03-08: a first of the day\n- 2026-02-01: old\n- 2026-01-01: oldest\n' > "$f"
  out="$(_project_timeline_latest "$f" 3)"
  [ "$out" = "$(printf -- '- 2026-03-08: a first of the day\n- 2026-03-08: b second of the day\n- 2026-03-09: newest')" ]
  rm -f "$f"
}

@test "_project_timeline_latest: lines in no order are picked by date; an undated line stays with its neighbour" {
  f="$(mktemp)"
  printf '## Timeline\n- 2026-05-01: early\n- 2026-07-20: late\n- note with no date, written after late\n- 2026-06-10: middle\n- 2026-07-25..28: range, latest\n' > "$f"
  out="$(_project_timeline_latest "$f" 3)"
  [ "$out" = "$(printf -- '- 2026-07-20: late\n- note with no date, written after late\n- 2026-07-25..28: range, latest')" ]
  rm -f "$f"
}

@test "_project_timeline_latest: a first-level heading works and ends at the next first-level heading" {
  f="$(mktemp)"
  printf '# Notes\ntext\n# Timeline\n- 2026-01-01: one\n```\n# not a heading\n- 2026-12-31: inside a fence\n```\n- 2026-01-02: two\n# Other\n- 2026-08-08: other section\n' > "$f"
  out="$(_project_timeline_latest "$f")"
  [ "$out" = "$(printf -- '- 2026-01-01: one\n- 2026-01-02: two')" ]
  printf '# P\nno timeline here\n- 2026-01-01: a bullet elsewhere\n' > "$f"
  [ -z "$(_project_timeline_latest "$f")" ]
  [ -z "$(_project_timeline_latest "$f.missing")" ]
  rm -f "$f"
}
