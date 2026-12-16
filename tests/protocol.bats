#!/usr/bin/env bats
# Tests for PROTOCOL.md itself — it loads into every session on every machine,
# so its size is a budget, and a rule the hooks rely on must stay in the text.

load helpers

@test "PROTOCOL.md stays within its line budget" {
  [ "$(wc -l < "$REPO_ROOT/PROTOCOL.md")" -le 150 ]
}

@test "PROTOCOL.md carries the rules the hooks and tools rely on" {
  p="$REPO_ROOT/PROTOCOL.md"
  grep -q "<<'EOF'" "$p"                 # text through the shell: quoted heredoc
  grep -q 'RECORD STAMP' "$p"            # decisions carry rev, branch, session
  grep -q '\[user YYYY-MM-DD\]' "$p"     # lines the user asked to keep
  grep -q '## Brief' "$p"                # bounded start load of project.md
  grep -q 'task folder' "$p"             # task files live in the repository
  grep -q 'secret-scan:allow' "$p"       # the write guard and its escape hatch
}

@test "every hook the snippet registers exists, and every hook file is registered" {
  for f in "$REPO_ROOT"/hooks/*.sh; do
    grep -q "hooks/$(basename "$f")" "$REPO_ROOT/settings.snippet.json"
  done
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  _validate_json_stream < "$REPO_ROOT/settings.snippet.json"
}
