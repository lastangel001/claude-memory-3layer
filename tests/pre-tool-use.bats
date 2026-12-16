#!/usr/bin/env bats
# Tests for hooks/pre-tool-use.sh — the guard that refuses to write a secret
# into a memory file. Sample values come from helpers (assembled at run time).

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

guard() {  # $1 = event JSON
  printf '%s' "$1" > "$WORK_DIR/.ev.json"
  run bash -c "bash '$REPO_ROOT/hooks/pre-tool-use.sh' < '$WORK_DIR/.ev.json'"
}

json_is_valid() {
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  printf '%s' "$1" | _validate_json_stream
}

denied() { [[ "$output" == *'"permissionDecision":"deny"'* ]]; }

@test "Write of a token into SESSION.md is refused; the reason names the kind, never the value" {
  guard "{\"session_id\":\"s\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/.claude/projects/p/memory/SESSION.md\",\"content\":\"# Goal\\ndeploy with $(fake_token)\\n\"}}"
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  denied
  [[ "$output" == *"github-token"* ]]
  [[ "$output" != *"$(fake_token)"* ]]
  [[ "$output" == *"Nothing was written"* ]]
}

@test "a clean write to a memory file passes silently" {
  guard '{"tool_name":"Write","tool_input":{"file_path":"/h/memory/SESSION.md","content":"# Goal\ntoken lives in env DEPLOY_TOKEN\n"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a secret written to a file that is not memory is none of this hook's business" {
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/repo/src/config.local\",\"content\":\"$(fake_token)\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "every kind of memory file is covered, Windows paths included" {
  local f
  for f in '/h/memory/IDENTITY.md' '/h/projects/p/memory/project.md' '/repo/.claude-docs/gotchas.md' '/repo/CLAUDE.md' 'C:\\repo\\.claude-docs\\gotchas.md' 'C:\\Users\\u\\.claude\\projects\\p\\memory\\project.md'; do
    guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$f\",\"content\":\"key $(fake_api_key)\"}}"
    denied || { echo "not refused for $f: $output" >&2; return 1; }
  done
}

@test "<private> spans pass in SESSION.md and nowhere else" {
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/memory/SESSION.md\",\"content\":\"tmp <private>$(fake_token)</private>\"}}"
  [ -z "$output" ]
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/memory/project.md\",\"content\":\"tmp <private>$(fake_token)</private>\"}}"
  denied
}

@test "an Edit that removes a secret passes; one that adds a secret is refused" {
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"/repo/.claude-docs/gotchas.md\",\"old_string\":\"token $(fake_token)\",\"new_string\":\"token: env DEPLOY_TOKEN\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"/repo/.claude-docs/gotchas.md\",\"old_string\":\"x\",\"new_string\":\"db: postgres://app:hunter2secret@db.internal/x\"}}"
  denied
  [[ "$output" == *"url-credentials"* ]]
}

@test "MultiEdit: every new_string is scanned" {
  guard "{\"tool_name\":\"MultiEdit\",\"tool_input\":{\"file_path\":\"/repo/CLAUDE.md\",\"edits\":[{\"old_string\":\"a\",\"new_string\":\"b\"},{\"old_string\":\"c\",\"new_string\":\"aws $(fake_aws_key)\"}]}}"
  denied
  [[ "$output" == *"aws-access-key"* ]]
}

@test "no JSON parser: the whole event is scanned (fail closed) and the reason says so" {
  printf '_cmd_runs() { return 1; }\n_json_parser() { return 1; }\n_validate_json_stream() { return 2; }\n' \
    > "$TEST_CLAUDE_HOME/bin/lib/validate-json.sh"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"/repo/.claude-docs/gotchas.md\",\"old_string\":\"token $(fake_token)\",\"new_string\":\"token: env DEPLOY_TOKEN\"}}"
  [ "$status" -eq 0 ]
  denied
  [[ "$output" == *"No JSON parser"* ]]
}

@test "Bash and PowerShell commands that write a secret into a memory file are refused" {
  guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo \\\"api_key: $(fake_token)\\\" >> ~/.claude/memory/IDENTITY.md\"}}"
  denied
  guard "{\"tool_name\":\"PowerShell\",\"tool_input\":{\"command\":\"Add-Content C:\\\\repo\\\\CLAUDE.md \\\"$(fake_token)\\\"\"}}"
  denied
  [[ "$output" == *"command that names a memory file"* ]]
}

@test "shell commands without a secret, or without a memory file, pass" {
  guard '{"tool_name":"Bash","tool_input":{"command":"cat ~/.claude/memory/IDENTITY.md && wc -l CLAUDE.md"}}'
  [ -z "$output" ]
  guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"curl -H \\\"Authorization: Bearer $(fake_token)\\\" https://example.invalid/api\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a line marked secret-scan:allow passes" {
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/repo/.claude-docs/gotchas.md\",\"content\":\"example shape: $(fake_token) secret-scan:allow\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "CLAUDE_MEMORY_GUARD=off turns the guard off" {
  export CLAUDE_MEMORY_GUARD=off
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/memory/project.md\",\"content\":\"$(fake_token)\"}}"
  unset CLAUDE_MEMORY_GUARD
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "other tools and empty stdin are ignored" {
  guard "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"/h/memory/SESSION.md\",\"content\":\"$(fake_token)\"}}"
  [ -z "$output" ]
  run bash -c "bash '$REPO_ROOT/hooks/pre-tool-use.sh' < /dev/null"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a refusal is journaled with the kind" {
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/memory/project.md\",\"content\":\"$(fake_token)\"}}"
  grep -q '"hook":"PreToolUse","outcome":"ok","note":"denied tool=Write kinds=github-token"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "a missing library lets the write through instead of blocking work" {
  rm -f "$TEST_CLAUDE_HOME/bin/lib/secret-patterns.sh"
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/memory/project.md\",\"content\":\"$(fake_token)\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
