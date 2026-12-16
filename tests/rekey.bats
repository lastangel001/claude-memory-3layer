#!/usr/bin/env bats
# Tests for the remote-keyed project.md: bin/lib/slug.sh (_remote_key,
# _remote_slug, _resolve_project_file, aliases), bin/rekey.sh, and the
# SessionStart hook's choice of file.

load helpers

setup() {
  setup_claude_home
  WORK_DIR="$(mktemp -d)"
  REPO="$WORK_DIR/repo"
  mkdir -p "$REPO/src/deep"
  cd "$REPO"
  git init -q . 2>/dev/null
  git remote add origin https://example.invalid/Acme/widgets.git
  REMOTE_DIR="$TEST_CLAUDE_HOME/projects/git-example-invalid--acme--widgets/memory"
  source "$REPO_ROOT/bin/lib/slug.sh"
}

teardown() {
  cd /
  rm -rf "$WORK_DIR"
  teardown_claude_home
}

path_file() {  # the path-keyed project.md of the current directory
  _resolve_project
  printf '%s' "$project_dir/memory/project.md"
}

run_start() {
  printf '{"session_id":"r1","hook_event_name":"SessionStart","source":"startup"}' > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
}

@test "_remote_key: URL forms of one repository give one key" {
  [ "$(_remote_key 'https://example.invalid/Acme/widgets.git')" = "example.invalid/acme/widgets" ]
  [ "$(_remote_key 'git@example.invalid:acme/widgets.git')"      = "example.invalid/acme/widgets" ]
  [ "$(_remote_key 'ssh://git@example.invalid:2222/acme/widgets')" = "example.invalid/acme/widgets" ]
  [ "$(_remote_key 'https://user:pw@example.invalid/acme/widgets/')" = "example.invalid/acme/widgets" ]
  [ "$(_remote_key 'https://example.invalid/acme/group/widgets.git')" = "example.invalid/acme/group/widgets" ]
}

@test "_remote_key: a local path, a drive letter or file: is not a remote key" {
  [ -z "$(_remote_key '/srv/git/widgets.git')" ]
  [ -z "$(_remote_key 'C:/repos/widgets')" ]
  [ -z "$(_remote_key 'file:///srv/widgets.git')" ]
  [ -z "$(_remote_key '')" ]
}

@test "_remote_slug is a single directory name" {
  [ "$(_remote_slug 'example.invalid/acme/widgets')" = "git-example-invalid--acme--widgets" ]
}

@test "a new project resolves to the remote-keyed file, from the root and from a subdirectory" {
  _resolve_project; _resolve_project_file "$PWD"
  [ "$project_file_source" = "remote" ]
  [ "$project_key" = "example.invalid/acme/widgets" ]
  [ "$project_file" = "$REMOTE_DIR/project.md" ]
  cd src/deep
  _resolve_project; _resolve_project_file "$PWD"
  [ "$project_file" = "$REMOTE_DIR/project.md" ]
}

@test "notes that already exist under the path key stay in use until moved" {
  pf="$(path_file)"
  mkdir -p "$(dirname "$pf")" && printf '# old notes\n' > "$pf"
  _resolve_project_file "$PWD"
  [ "$project_file_source" = "path" ]
  [ "$project_file" = "$pf" ]
}

@test "CLAUDE_MEMORY_REMOTE_KEY=0 keeps everything keyed by path" {
  export CLAUDE_MEMORY_REMOTE_KEY=0
  _resolve_project; _resolve_project_file "$PWD"
  unset CLAUDE_MEMORY_REMOTE_KEY
  [ "$project_file_source" = "path" ]
  [ -z "$project_key" ]
}

@test "a repository without a remote is keyed by path" {
  git remote remove origin
  _resolve_project; _resolve_project_file "$PWD"
  [ "$project_file_source" = "path" ]
  run bash "$REPO_ROOT/bin/rekey.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no usable git remote"* ]]
}

@test "rekey.sh shows both locations and which is in use" {
  run bash "$REPO_ROOT/bin/rekey.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"remote key: example.invalid/acme/widgets"* ]]
  [[ "$output" == *"by remote:"*"(none)"* ]]
  [[ "$output" == *"in use:"*"git-example-invalid--acme--widgets"* ]]
}

@test "rekey.sh --dry-run moves nothing; --move moves the notes and their marked-line record" {
  pf="$(path_file)"
  mkdir -p "$(dirname "$pf")"
  printf '# notes\n- keep me [user 2026-01-01]\n' > "$pf"
  printf -- '- keep me [user 2026-01-01]\n' > "$(dirname "$pf")/.project.md.user-lines"
  run bash "$REPO_ROOT/bin/rekey.sh" --move --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"[dry] mv"* ]]
  [ -f "$pf" ]
  run bash "$REPO_ROOT/bin/rekey.sh" --move
  [ "$status" -eq 0 ]
  [ ! -f "$pf" ]
  grep -q 'keep me' "$REMOTE_DIR/project.md"
  [ -f "$REMOTE_DIR/.project.md.user-lines" ]
  _resolve_project_file "$PWD"
  [ "$project_file_source" = "remote" ]
}

@test "rekey.sh --move refuses when notes exist under both keys" {
  pf="$(path_file)"
  mkdir -p "$(dirname "$pf")" "$REMOTE_DIR"
  printf 'a\n' > "$pf"; printf 'b\n' > "$REMOTE_DIR/project.md"
  run bash "$REPO_ROOT/bin/rekey.sh" --move
  [ "$status" -eq 1 ]
  [[ "$output" == *"both files exist"* ]]
  [ "$(cat "$pf")" = "a" ]
  [ "$(cat "$REMOTE_DIR/project.md")" = "b" ]
}

@test "rekey.sh --from moves notes from the old remote and a stale clone still finds them" {
  old_dir="$TEST_CLAUDE_HOME/projects/git-old-invalid--acme--widgets/memory"
  mkdir -p "$old_dir" && printf '# carried over\n' > "$old_dir/project.md"
  run bash "$REPO_ROOT/bin/rekey.sh" --from https://old.invalid/acme/widgets.git
  [ "$status" -eq 0 ]
  [[ "$output" == *"alias: old.invalid/acme/widgets -> example.invalid/acme/widgets"* ]]
  grep -q 'carried over' "$REMOTE_DIR/project.md"
  grep -q '^old.invalid/acme/widgets example.invalid/acme/widgets$' "$TEST_CLAUDE_HOME/memory/.project-aliases"
  # a clone that still names the old remote
  git remote set-url origin https://old.invalid/acme/widgets.git
  _resolve_project; _resolve_project_file "$PWD"
  [ "$project_file" = "$REMOTE_DIR/project.md" ]
}

@test "SessionStart names the remote-keyed project.md and says how it is keyed" {
  mkdir -p "$REMOTE_DIR" && printf '# Project\n## Brief\nwidgets service\n' > "$REMOTE_DIR/project.md"
  cd src/deep
  run_start
  [ "$status" -eq 0 ]
  [[ "$output" == *"git-example-invalid--acme--widgets/memory/project.md"* ]]
  [[ "$output" == *"keyed by the git remote (example.invalid/acme/widgets)"* ]]
  [[ "$output" == *"widgets service"* ]]
}

@test "SessionStart keeps path-keyed notes in use and does not move them" {
  pf="$(path_file)"
  mkdir -p "$(dirname "$pf")" && printf '# old notes\n' > "$pf"
  run_start
  [ "$status" -eq 0 ]
  [[ "$output" != *"keyed by the git remote"* ]]
  [ -f "$pf" ]
  [ ! -e "$REMOTE_DIR/project.md" ]
}

@test "vault-doctor suggests rekey for path-keyed notes in a repository with a remote" {
  pf="$(path_file)"
  mkdir -p "$(dirname "$pf")" "$TEST_CLAUDE_HOME/memory"
  printf '# old notes\n' > "$pf"
  printf '# Identity\n' > "$TEST_CLAUDE_HOME/memory/IDENTITY.md"
  run bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"keyed by path, not by its remote (example.invalid/acme/widgets)"* ]]
  [[ "$output" == *"rekey.sh --move"* ]]
}
