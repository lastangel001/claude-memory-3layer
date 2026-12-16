#!/usr/bin/env bats
# Tests for bin/user-lines.sh and bin/lib/user-lines.sh — a line the user asked
# to keep (it ends in "[user YYYY-MM-DD]") is reported when it disappears or is
# reworded, until it is put back or the change is accepted.

load helpers

setup() {
  setup_claude_home
  mkdir -p "$TEST_CLAUDE_HOME/memory" "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory"
  ID="$TEST_CLAUDE_HOME/memory/IDENTITY.md"
  PJ="$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory/project.md"
  printf '# Identity\n- answers in short sentences [user 2026-01-15]\n- no marker here\n' > "$ID"
  printf '# Project\n## Timeline\n- 2026-02-01: shipped the importer\n- staging is rebuilt nightly, never hotfix it [user 2026-02-03]\n' > "$PJ"
  WORK_DIR="$(mktemp -d)"
  cd "$WORK_DIR"
}

teardown() {
  cd /
  rm -rf "$WORK_DIR"
  teardown_claude_home
}

ul() { run bash "$REPO_ROOT/bin/user-lines.sh" "$@"; }

@test "first run records the marked lines and reports none missing" {
  ul
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 marked line(s) in 2 file(s), none missing"* ]]
  [ -f "$TEST_CLAUDE_HOME/memory/.IDENTITY.md.user-lines" ]
  [ -f "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory/.project.md.user-lines" ]
}

@test "a removed marked line is reported verbatim, exit 1" {
  ul
  printf '# Identity\n- no marker here\n' > "$ID"
  ul
  [ "$status" -eq 1 ]
  [[ "$output" == *"IDENTITY.md: 1 marked line(s) gone or changed:"* ]]
  [[ "$output" == *"answers in short sentences [user 2026-01-15]"* ]]
}

@test "a reworded marked line is reported, and stays reported on the next run" {
  ul
  sed -i 's/never hotfix it/hotfix when needed/' "$PJ"
  ul
  [ "$status" -eq 1 ]
  [[ "$output" == *"never hotfix it [user 2026-02-03]"* ]]
  ul
  [ "$status" -eq 1 ]
}

@test "putting the line back clears the report" {
  ul
  cp "$PJ" "$WORK_DIR/keep"
  sed -i '/never hotfix it/d' "$PJ"
  ul; [ "$status" -eq 1 ]
  cp "$WORK_DIR/keep" "$PJ"
  ul
  [ "$status" -eq 0 ]
}

@test "--accept takes the file as it is now" {
  ul
  sed -i '/never hotfix it/d' "$PJ"
  ul --accept "$PJ"
  [ "$status" -eq 0 ]
  [[ "$output" == *"accepted (0 marked line(s) now)"* ]]
  ul
  [ "$status" -eq 0 ]
}

@test "--accept without a file is a usage error" {
  ul --accept
  [ "$status" -eq 2 ]
}

@test "a new marked line is picked up; unmarked lines may change freely" {
  ul
  printf -- '- deploys go out on Tuesdays [user 2026-03-01]\n' >> "$PJ"
  sed -i 's/shipped the importer/shipped the importer, v2/' "$PJ"
  ul
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 marked line(s)"* ]]
  sed -i '/Tuesdays/d' "$PJ"
  ul
  [ "$status" -eq 1 ]
  [[ "$output" == *"deploys go out on Tuesdays"* ]]
}

@test "a marker in the middle of a line, or with a malformed date, is not a marker" {
  printf -- '- [user 2026-01-01] at the start only\n- wrong date [user 26-1-1]\n' > "$ID"
  ul "$ID"
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 marked line(s)"* ]]
}

@test "SessionStart warns about a marked line that is gone" {
  ul
  printf '# Identity\n- no marker here\n' > "$ID"
  printf '{"session_id":"u1","hook_event_name":"SessionStart","source":"startup"}' > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"USER-MARKED LINES MISSING"* ]]
  [[ "$output" == *"answers in short sentences"* ]]
}

@test "vault-doctor lists a missing marked line" {
  ul
  sed -i '/never hotfix it/d' "$PJ"
  run bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"project.md: 1 marked line(s) gone or changed:"* ]]
  [[ "$output" == *"never hotfix it [user 2026-02-03]"* ]]
}
