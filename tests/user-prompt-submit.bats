#!/usr/bin/env bats
# Tests for hooks/user-prompt-submit.sh — a session that has written nothing to
# SESSION.md is told so once, on its third request — and for the two hooks that
# share its start marker: post-tool-use.sh (an auto-captured line is not a
# write) and pre-compact.sh (a silent session's summary is told it is the only
# record).

load helpers

setup() {
  setup_claude_home
  WORK_DIR="$(mktemp -d)"
  cd "$WORK_DIR"
}

teardown() {
  cd /
  rm -rf "$WORK_DIR"
  teardown_claude_home
}

prompt() {  # $1 = session id
  printf '{"session_id":"%s","hook_event_name":"UserPromptSubmit","prompt":"next step"}' "$1" > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/user-prompt-submit.sh' < '$WORK_DIR/.in.json'"
}

precompact() {  # $1 = session id
  printf '{"session_id":"%s","trigger":"auto"}' "$1" > "$WORK_DIR/.pc.json"
  run bash -c "bash '$REPO_ROOT/hooks/pre-compact.sh' < '$WORK_DIR/.pc.json'"
}

write_session() {  # $1 = goal text; SESSION.md for the current directory
  make_session "$PWD" <<SESSION
---
last_updated: $(iso_ago 1)
cwd: $PWD
---
# Goal
$1
SESSION
}

json_is_valid() {
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  printf '%s' "$1" | _validate_json_stream
}

@test "the third request of a silent session gets the reminder, once" {
  prompt s1; [ "$status" -eq 0 ]; [ -z "$output" ]
  prompt s1; [ "$status" -eq 0 ]; [ -z "$output" ]
  prompt s1
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *'"hookEventName":"UserPromptSubmit"'* ]]
  [[ "$output" == *"MEMORY CHECK"* ]]
  [[ "$output" == *"request 3"* ]]
  [[ "$output" == *"memory/SESSION.md"* ]]
  prompt s1; [ "$status" -eq 0 ]; [ -z "$output" ]
  prompt s1; [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "a session that wrote SESSION.md is never told" {
  prompt s2
  sleep 1
  write_session "working"
  prompt s2; [ -z "$output" ]
  prompt s2; [ -z "$output" ]
  prompt s2; [ -z "$output" ]
}

@test "a SESSION.md left by an earlier session does not count as a write" {
  write_session "yesterday's task"
  sleep 1
  prompt s3; prompt s3; prompt s3
  [[ "$output" == *"MEMORY CHECK"* ]]
}

@test "sessions are counted separately" {
  prompt a1; prompt a1
  prompt b1
  [ -z "$output" ]
  prompt a1
  [[ "$output" == *"MEMORY CHECK"* ]]
}

@test "CLAUDE_MEMORY_NUDGE_TURNS sets the request number; 0 turns the hook off" {
  export CLAUDE_MEMORY_NUDGE_TURNS=2
  prompt t1; [ -z "$output" ]
  prompt t1
  [[ "$output" == *"request 2"* ]]
  export CLAUDE_MEMORY_NUDGE_TURNS=0
  prompt t2; prompt t2; prompt t2; prompt t2
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  unset CLAUDE_MEMORY_NUDGE_TURNS
}

@test "no session id or empty stdin: silent, exit 0" {
  printf '{"prompt":"x"}' > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/user-prompt-submit.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run bash -c "bash '$REPO_ROOT/hooks/user-prompt-submit.sh' < /dev/null"
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "the reminder is journaled" {
  prompt j1; prompt j1; prompt j1
  grep -q '"hook":"UserPromptSubmit","outcome":"ok","note":"nudged turn=3' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "a line auto-captured by PostToolUse does not count as the session's write" {
  write_session "an older task"
  sleep 1
  prompt c1
  sleep 1
  printf '{"session_id":"c1","tool_name":"Write","tool_input":{"file_path":"/repo/.claude-docs/gotchas.md"}}' > "$WORK_DIR/.ev.json"
  run bash -c "bash '$REPO_ROOT/hooks/post-tool-use.sh' < '$WORK_DIR/.ev.json'"
  [ "$status" -eq 0 ]
  grep -q 'L1b updated' "$SESSION_FILE"
  prompt c1
  prompt c1
  [[ "$output" == *"MEMORY CHECK"* ]]
}

@test "PreCompact tells the summary of a silent session that it is the only record" {
  prompt p1
  precompact p1
  [ "$status" -eq 0 ]
  [[ "$output" == *"wrote nothing to its working-state file"* ]]
  [[ "$output" == *"Nothing was saved to SESSION.md before this compaction"* ]]
  grep -q '"hook":"PreCompact".*silent=1' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "PreCompact says nothing extra for a session that wrote, or one it knows nothing about" {
  precompact q0
  [[ "$output" != *"wrote nothing"* ]]
  prompt q1
  sleep 1
  write_session "working"
  precompact q1
  [ "$status" -eq 0 ]
  [[ "$output" != *"wrote nothing"* ]]
  [[ "$output" == *"Working state file"* ]]
}
