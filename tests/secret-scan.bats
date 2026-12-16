#!/usr/bin/env bats
# Tests for bin/secret-scan.sh and bin/lib/secret-patterns.sh — what counts as
# a secret, what does not, and that a finding names the kind, never the value.
# Sample values come from helpers (assembled at run time).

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

scan_text() {  # $1 = text; scanned from stdin
  printf '%s\n' "$1" > "$WORK_DIR/.sample"
  run bash -c "bash '$REPO_ROOT/bin/secret-scan.sh' - < '$WORK_DIR/.sample'"
}

@test "each shaped kind is recognised and named" {
  scan_text "$(fake_token)";      [ "$status" -eq 1 ]; [[ "$output" == *"github-token"* ]]
  scan_text "$(fake_api_key)";    [ "$status" -eq 1 ]; [[ "$output" == *"anthropic-key"* ]]
  scan_text "$(fake_aws_key)";    [ "$status" -eq 1 ]; [[ "$output" == *"aws-access-key"* ]]
  scan_text "$(fake_jwt)";        [ "$status" -eq 1 ]; [[ "$output" == *"jwt"* ]]
  scan_text "$(fake_key_block)";  [ "$status" -eq 1 ]; [[ "$output" == *"private-key"* ]]
  scan_text "db: postgres://app:hunter2secret@db.internal/main"
  [ "$status" -eq 1 ]; [[ "$output" == *"url-credentials"* ]]
}

@test "a finding gives file, line and kind — never the value" {
  printf 'line one\ntoken %s\n' "$(fake_token)" > notes.md
  run bash "$REPO_ROOT/bin/secret-scan.sh" notes.md
  [ "$status" -eq 1 ]
  [[ "$output" == *"notes.md:2: github-token"* ]]
  [[ "$output" != *"$(fake_token)"* ]]
}

@test "an assigned value needs length and a digit; names and prose are left alone" {
  scan_text "api_key = Zx9Kq2Lm8Vt4Rw7Yp3Nd6Hs1"
  [ "$status" -eq 1 ]; [[ "$output" == *"assigned-secret"* ]]
  scan_text "api_key = DEPLOY_API_KEY_FROM_VAULT"
  [ "$status" -eq 0 ]
  scan_text "password: see the team vault for the current value"
  [ "$status" -eq 0 ]
  scan_text "max_tokens = 4096 and token budget stays the same"
  [ "$status" -eq 0 ]
}

@test "a URL with a variable in place of the password is not a secret" {
  scan_text 'db: postgres://app:${DB_PASSWORD}@db.internal/main'
  [ "$status" -eq 0 ]
  scan_text 'see https://example.invalid/docs/setup for details'
  [ "$status" -eq 0 ]
}

@test "secret-scan:allow on the line switches the finding off" {
  scan_text "shape of a token: $(fake_token) secret-scan:allow"
  [ "$status" -eq 0 ]
}

@test "<private> spans are ignored in SESSION.md only" {
  printf 'tmp <private>%s</private>\n' "$(fake_token)" > SESSION.md
  cp SESSION.md project.md
  run bash "$REPO_ROOT/bin/secret-scan.sh" SESSION.md
  [ "$status" -eq 0 ]
  run bash "$REPO_ROOT/bin/secret-scan.sh" project.md
  [ "$status" -eq 1 ]
}

@test "--memory walks IDENTITY.md and every project's memory files" {
  mkdir -p "$TEST_CLAUDE_HOME/memory" "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory"
  printf '# Identity\n- terse answers\n' > "$TEST_CLAUDE_HOME/memory/IDENTITY.md"
  printf '# notes\nall clean\n' > "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory/project.md"
  run bash "$REPO_ROOT/bin/secret-scan.sh" --memory
  [ "$status" -eq 0 ]
  printf 'key %s\n' "$(fake_aws_key)" >> "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory/project.md"
  run bash "$REPO_ROOT/bin/secret-scan.sh" --memory
  [ "$status" -eq 1 ]
  [[ "$output" == *"C--dev-alpha/memory/project.md:3: aws-access-key"* ]]
}

@test "a directory argument is scanned recursively; markdown only" {
  mkdir -p docs/deep
  printf 'k %s\n' "$(fake_token)" > docs/deep/a.md
  printf 'k %s\n' "$(fake_token)" > docs/deep/b.bin
  run bash "$REPO_ROOT/bin/secret-scan.sh" docs
  [ "$status" -eq 1 ]
  [[ "$output" == *"a.md:1: github-token"* ]]
  [[ "$output" != *"b.bin"* ]]
}

@test "no arguments and unknown options are usage errors" {
  run bash "$REPO_ROOT/bin/secret-scan.sh"
  [ "$status" -eq 2 ]
  run bash "$REPO_ROOT/bin/secret-scan.sh" --nope
  [ "$status" -eq 2 ]
}

@test "vault-doctor reports a secret in account memory by kind" {
  mkdir -p "$TEST_CLAUDE_HOME/memory" "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory"
  printf '# Identity\n' > "$TEST_CLAUDE_HOME/memory/IDENTITY.md"
  printf 'key %s\n' "$(fake_token)" > "$TEST_CLAUDE_HOME/projects/C--dev-alpha/memory/project.md"
  run bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"project.md:1: github-token"* ]]
  [[ "$output" != *"$(fake_token)"* ]]
}
