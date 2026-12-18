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

@test "a short password written to a memory file is refused as kind password" {
  guard '{"tool_name":"Write","tool_input":{"file_path":"/h/projects/p/memory/project.md","content":"stand db: PGPASSWORD=Xy7#kq!2zz\n"}}'
  denied
  [[ "$output" == *"(password)"* ]]
  [[ "$output" != *"Xy7#kq"* ]]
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

@test "a command that only reads memory files passes, whatever else it carries" {
  local c
  for c in "wc -l ~/.claude/memory/SESSION.md; echo $(fake_token) > /tmp/x" \
           "grep -n deploy CLAUDE.md 2>/dev/null && curl -H 'Authorization: Bearer $(fake_token)' https://example.invalid" \
           "n=\$(wc -l < .claude-docs/gotchas.md); echo $(fake_token) | tee /tmp/x" \
           "git diff -- CLAUDE.md AGENTS.md 2>&1 | head; export T=$(fake_token)" \
           "(Get-Content C:\\\\x\\\\memory\\\\SESSION.md).Count; \$t = '$(fake_token)'"; do
    guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"
    [ -z "$output" ] || { echo "not passed: $c -> $output" >&2; return 1; }
  done
}

@test "a command that may write a memory file is still scanned" {
  local c
  for c in "echo $(fake_token) > ~/.claude/memory/SESSION.md" \
           "cd ~/.claude/projects/p/memory/ && echo $(fake_token) > notes.md" \
           "python3 - <<'EOF'\\nopen('/h/.claude/memory/SESSION.md','w').write('$(fake_token)')\\nEOF" \
           "sed -i s/a/$(fake_token)/ CLAUDE.md" \
           "cat SESSION.md; mystery-tool CLAUDE.md $(fake_token)" \
           "cat SESSION.md \$(python3 -c 'open(\\\"CLAUDE.md\\\",\\\"w\\\").write(1)'); echo $(fake_token)" \
           "cut -c1 CLAUDE.md <<'EOF'\n$(fake_token)\nEOF" \
           "git config -f CLAUDE.md a.b $(fake_token)" \
           "sed -n 's/^/$(fake_token)/w CLAUDE.md' /tmp/x"; do
    guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"
    denied || { echo "not refused: $c -> $output" >&2; return 1; }
  done
}

@test "a Write whose path carries a uXXXX escape is judged by the decoded path" {
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/\\u0444\\u0430/memory/SESSION.md\",\"content\":\"deploy with $(fake_token)\"}}"
  denied
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/\\u0444\\u0430/memory/SESSION.md\",\"content\":\"tmp <private>$(fake_token)</private>\"}}"
  [ -z "$output" ]
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/tmp/\\u0444/notes.txt\",\"content\":\"see CLAUDE.md, $(fake_token)\"}}"
  [ -z "$output" ]
}

@test "a Write whose path it cannot decode is scanned, not let through" {
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/\\ud83d\\ude00/memory/SESSION.md\",\"content\":\"tmp <private>$(fake_token)</private>\"}}"
  denied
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

# --- lines the user asked to keep ([user YYYY-MM-DD]) ---

asked() { [[ "$output" == *'"permissionDecision":"ask"'* ]]; }

mk_marked() {  # a project.md with two marked lines and one plain line; echoes its path
  local d="$WORK_DIR/projects/p/memory"
  mkdir -p "$d"
  printf -- '# Project\n\n- keep me [user 2026-12-01]\n- and me [user 2026-12-02]\n- plain line\n' > "$d/project.md"
  printf '%s' "$d/project.md"
}

@test "an Edit that drops a marked line asks, names the line and the accept command" {
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- keep me [user 2026-12-01]\\n\",\"new_string\":\"\"}}"
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  asked
  [[ "$output" == *"keep me [user 2026-12-01]"* ]]
  [[ "$output" != *"and me"* ]]
  [[ "$output" == *"user-lines.sh --accept $pf"* ]]
  grep -q '"note":"asked tool=Edit user-lines=1"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "an Edit that keeps every marked line passes; so does one that would not apply" {
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- plain line\",\"new_string\":\"- plain line, edited\"}}"
  [ -z "$output" ]
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"not in the file\",\"new_string\":\"\"}}"
  [ -z "$output" ]
}

@test "Edit with replace_all and MultiEdit are applied in full before the check" {
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- \",\"new_string\":\"* \",\"replace_all\":true}}"
  asked
  [[ "$output" == *"2 line(s)"* ]]
  guard "{\"tool_name\":\"MultiEdit\",\"tool_input\":{\"file_path\":\"$pf\",\"edits\":[{\"old_string\":\"- plain line\",\"new_string\":\"- x\"},{\"old_string\":\" [user 2026-12-02]\",\"new_string\":\"\"}]}}"
  asked
  [[ "$output" == *"and me [user 2026-12-02]"* ]]
}

@test "a Write without a marked line asks; one that carries them all passes" {
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$pf\",\"content\":\"# Project\\n- keep me [user 2026-12-01]\\n\"}}"
  asked
  [[ "$output" == *"and me [user 2026-12-02]"* ]]
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$pf\",\"content\":\"# New order\\n- and me [user 2026-12-02]\\n- keep me [user 2026-12-01]\\n\"}}"
  [ -z "$output" ]
}

@test "the node path applies edits the same way (no python3)" {
  command -v node >/dev/null 2>&1 && node -e '' >/dev/null 2>&1 || skip "node not available"
  printf '\n_json_parser() { printf node; }\n' >> "$TEST_CLAUDE_HOME/bin/lib/validate-json.sh"
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- \",\"new_string\":\"* \",\"replace_all\":true}}"
  asked
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- plain line\",\"new_string\":\"- \$& stays literal\"}}"
  [ -z "$output" ]
}

@test "no JSON parser: an Edit that drops a marked line passes as before" {
  printf '_cmd_runs() { return 1; }\n_json_parser() { return 1; }\n_validate_json_stream() { return 2; }\n' \
    > "$TEST_CLAUDE_HOME/bin/lib/validate-json.sh"
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- keep me [user 2026-12-01]\\n\",\"new_string\":\"\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a secret is still refused, not asked about, when the edit also drops a marked line" {
  pf="$(mk_marked)"
  guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$pf\",\"old_string\":\"- keep me [user 2026-12-01]\",\"new_string\":\"- $(fake_token)\"}}"
  denied
  ! asked
}

@test "shell commands that overwrite project.md or IDENTITY.md ask; appends and reads pass" {
  local c
  for c in 'cat > ~/.claude/projects/p/memory/project.md <<EOF\nx\nEOF' \
           'echo x | tee IDENTITY.md' \
           'sed -i s/a/b/ ~/.claude/memory/IDENTITY.md' \
           'Set-Content -Path C:\\\\x\\\\project.md -Value a' \
           '\"a\" | Out-File C:\\\\x\\\\IDENTITY.md'; do
    guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"
    asked || { echo "not asked for: $c" >&2; return 1; }
  done
  for c in 'echo x >> ~/.claude/memory/IDENTITY.md' \
           'echo x | tee -a IDENTITY.md' \
           '\"a\" | Out-File C:\\\\x\\\\IDENTITY.md -Append' \
           'wc -l project.md 2>&1 > /dev/null' \
           'sed -n 1,5p ~/.claude/memory/IDENTITY.md' \
           'cat x > my-project.md'; do
    guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"
    [ -z "$output" ] || { echo "asked for: $c -> $output" >&2; return 1; }
  done
}

@test "a memory file named only in the description of a command does not ask" {
  guard '{"tool_name":"Bash","tool_input":{"command":"ls","description":"then tee project.md > x"}}'
  [ -z "$output" ]
}

@test "a missing library lets the write through instead of blocking work" {
  rm -f "$TEST_CLAUDE_HOME/bin/lib/secret-patterns.sh"
  guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/h/memory/project.md\",\"content\":\"$(fake_token)\"}}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
