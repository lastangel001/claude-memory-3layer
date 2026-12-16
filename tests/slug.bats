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

@test "a real unicode escape in transcript_path falls back to the formula" {
  _resolve_project '{"transcript_path":"/home/\u0444/.claude/projects/-home-x/abc.jsonl"}' "/c/dev/foo"
  [ "$slug" = "C--dev-foo" ]
  [ "$slug_source" = "formula" ]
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
