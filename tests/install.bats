#!/usr/bin/env bats
# Tests for install.sh — completeness sanity: every command/*.md, bin/*.sh,
# bin/lib/*.sh and hook in the repo must be mentioned by a dry-run install.
# Catches "file exists in repo but installer forgot it" (the /memstat bug class).

load helpers

setup() {
  TEST_HOME="$(mktemp -d)"
}

teardown() {
  rm -rf "$TEST_HOME"
}

@test "dry-run covers every commands/*.md in the repo" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --dry-run
  [ "$status" -eq 0 ]
  for f in "$REPO_ROOT"/commands/*.md; do
    name="$(basename "$f")"
    [[ "$output" == *"commands/$name"* ]] || {
      echo "installer does not mention commands/$name" >&2
      return 1
    }
  done
}

@test "dry-run covers every bin/*.sh and bin/lib/*.sh in the repo" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --dry-run
  [ "$status" -eq 0 ]
  for f in "$REPO_ROOT"/bin/*.sh "$REPO_ROOT"/bin/lib/*.sh; do
    name="$(basename "$f")"
    [[ "$output" == *"$name"* ]] || {
      echo "installer does not mention bin script $name" >&2
      return 1
    }
  done
}

@test "dry-run covers every hooks/*.sh in the repo" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --dry-run
  [ "$status" -eq 0 ]
  for f in "$REPO_ROOT"/hooks/*.sh; do
    name="$(basename "$f")"
    [[ "$output" == *"hooks/$name"* ]] || {
      echo "installer does not mention hooks/$name" >&2
      return 1
    }
  done
}

@test "dry-run installs templates to CLAUDE_HOME/templates" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"templates/repo/CLAUDE.md"* ]]
  [[ "$output" == *"templates/project.md.fallback.template"* ]]
}

@test "dry-run writes nothing" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --dry-run
  [ "$status" -eq 0 ]
  [ ! -f "$TEST_HOME/CLAUDE.md" ]
}

@test "memory hooks merged even when other tools' hooks occupy same events (regression v6.15.1)" {
  mkdir -p "$TEST_HOME"
  cat > "$TEST_HOME/settings.json" <<'EOF'
{
  "hooks": {
    "SessionStart": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/other-tool/hook.sh"}]}
    ],
    "PreCompact": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/other-tool/pc.sh"}]}
    ],
    "PostToolUse": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/other-tool/ptu.sh"}]}
    ]
  }
}
EOF
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  grep -q 'hooks/session-start.sh' "$TEST_HOME/settings.json"
  grep -q 'hooks/pre-compact.sh'   "$TEST_HOME/settings.json"
  grep -q 'hooks/post-tool-use.sh' "$TEST_HOME/settings.json"
  grep -q 'other-tool/hook.sh'     "$TEST_HOME/settings.json"
}

@test "upgrade migrates our old PostToolUse '*' matcher and adds async (v6.19.0)" {
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  case "$(_json_parser)" in
    python3|node) ;;
    *) skip "matcher sync needs python3 or node" ;;
  esac
  mkdir -p "$TEST_HOME"
  cat > "$TEST_HOME/settings.json" <<'EOF'
{
  "model": "keep-me",
  "hooks": {
    "SessionStart": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/session-start.sh"}]}
    ],
    "PreCompact": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/pre-compact.sh"}]}
    ],
    "PostToolUse": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/other-tool/ptu.sh"}]},
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/post-tool-use.sh"}]}
    ]
  }
}
EOF
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  grep -q '"matcher": "Bash|PowerShell|Write|Edit|MultiEdit"' "$TEST_HOME/settings.json"
  grep -q '"async": true' "$TEST_HOME/settings.json"
  # The other tool keeps its own matcher; unrelated keys survive.
  grep -q 'other-tool/ptu.sh' "$TEST_HOME/settings.json"
  [ "$(grep -c '"matcher": "\*"' "$TEST_HOME/settings.json")" -eq 3 ]
  grep -q '"model": "keep-me"' "$TEST_HOME/settings.json"
}

@test "upgrade from a three-hook install adds UserPromptSubmit and PreToolUse (v6.25.0)" {
  mkdir -p "$TEST_HOME"
  cat > "$TEST_HOME/settings.json" <<'EOF'
{
  "model": "keep-me",
  "hooks": {
    "SessionStart": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/session-start.sh"}]}
    ],
    "PreCompact": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/pre-compact.sh"}]}
    ],
    "PostToolUse": [
      {"matcher": "Bash|PowerShell|Write|Edit|MultiEdit", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/post-tool-use.sh", "async": true}]}
    ],
    "PreToolUse": [
      {"matcher": "Bash", "hooks": [{"type": "command", "command": "bash ~/other-tool/guard.sh"}]}
    ]
  }
}
EOF
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  grep -q 'hooks/user-prompt-submit.sh' "$TEST_HOME/settings.json"
  grep -q 'hooks/pre-tool-use.sh'       "$TEST_HOME/settings.json"
  grep -q '"matcher": "Write|Edit|MultiEdit|Bash|PowerShell"' "$TEST_HOME/settings.json"
  # Another tool's PreToolUse hook and unrelated keys survive.
  grep -q 'other-tool/guard.sh' "$TEST_HOME/settings.json"
  grep -q '"model": "keep-me"'  "$TEST_HOME/settings.json"
  # The write guard must be able to refuse: it is never registered as async.
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  _validate_json_stream < "$TEST_HOME/settings.json"
  ! grep -A3 'hooks/pre-tool-use.sh' "$TEST_HOME/settings.json" | grep -q '"async": true'
  # Second run: nothing left to add.
  cp "$TEST_HOME/settings.json" "$TEST_HOME/settings.before"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  cmp -s "$TEST_HOME/settings.json" "$TEST_HOME/settings.before"
}

@test "uninstall removes the two new hooks from settings.json and from disk" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [ -f "$TEST_HOME/hooks/pre-tool-use.sh" ]
  run env CLAUDE_HOME="$TEST_HOME" bash "$TEST_HOME/bin/uninstall.sh" --yes
  [ "$status" -eq 0 ]
  [ ! -f "$TEST_HOME/hooks/pre-tool-use.sh" ]
  [ ! -f "$TEST_HOME/hooks/user-prompt-submit.sh" ]
  [ ! -f "$TEST_HOME/bin/secret-scan.sh" ]
  ! grep -q 'pre-tool-use.sh\|user-prompt-submit.sh' "$TEST_HOME/settings.json"
}

@test "re-running install on an up-to-date settings.json rewrites nothing" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  before="$(cat "$TEST_HOME/settings.json")"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already up to date"* ]]
  [ "$(cat "$TEST_HOME/settings.json")" = "$before" ]
  ! ls "$TEST_HOME"/settings.json.bak-* >/dev/null 2>&1
}

@test "a group the user combined with another hook keeps its matcher" {
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  case "$(_json_parser)" in
    python3|node) ;;
    *) skip "matcher sync needs python3 or node" ;;
  esac
  mkdir -p "$TEST_HOME"
  cat > "$TEST_HOME/settings.json" <<'EOF'
{
  "hooks": {
    "SessionStart": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/session-start.sh"}]}
    ],
    "PreCompact": [
      {"matcher": "*", "hooks": [{"type": "command", "command": "bash ~/.claude/hooks/pre-compact.sh"}]}
    ],
    "PostToolUse": [
      {"matcher": "*", "hooks": [
        {"type": "command", "command": "bash ~/.claude/hooks/post-tool-use.sh"},
        {"type": "command", "command": "bash ~/other-tool/ptu.sh"}
      ]}
    ]
  }
}
EOF
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  # The combined PostToolUse group keeps "*": our narrow PostToolUse matcher is
  # not forced onto the other tool's hook. (PreToolUse, added in v6.25.0, has
  # its own matcher that also names Bash and PowerShell — hence the full string.)
  ! grep -q '"matcher": "Bash|PowerShell|Write|Edit|MultiEdit"' "$TEST_HOME/settings.json"
  grep -q 'other-tool/ptu.sh' "$TEST_HOME/settings.json"
}

@test "--native-memory=off writes autoMemoryEnabled:false and keeps everything else" {
  mkdir -p "$TEST_HOME"
  printf '{\n  "model": "keep-me",\n  "permissions": {"deny": ["Read(x)"]}\n}\n' > "$TEST_HOME/settings.json"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --native-memory=off
  [ "$status" -eq 0 ]
  grep -qE '"autoMemoryEnabled"[[:space:]]*:[[:space:]]*false' "$TEST_HOME/settings.json"
  grep -q '"keep-me"' "$TEST_HOME/settings.json"
  grep -q 'Read(x)' "$TEST_HOME/settings.json"
  grep -q 'hooks/session-start.sh' "$TEST_HOME/settings.json"
  ls "$TEST_HOME"/settings.json.bak-*-native >/dev/null
}

@test "default install leaves native auto memory alone and says how to turn it off" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  ! grep -q 'autoMemoryEnabled' "$TEST_HOME/settings.json"
  [[ "$output" == *"--native-memory=off"* ]]
}

@test "--native-memory=off is idempotent" {
  env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --native-memory=off >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --native-memory=off
  [ "$status" -eq 0 ]
  [[ "$output" == *"already off"* ]]
}

@test "unknown installer argument is rejected" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh" --nonsense
  [ "$status" -eq 2 ]
  [ ! -f "$TEST_HOME/CLAUDE.md" ]
}

@test "upgrade removes our obsolete /memory command file, keeping a backup" {
  mkdir -p "$TEST_HOME/commands"
  printf '# /memory — Memory status & index refresh\nold\n' > "$TEST_HOME/commands/memory.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [ ! -f "$TEST_HOME/commands/memory.md" ]
  ls "$TEST_HOME"/commands/memory.md.bak-* >/dev/null
}

@test "a user's own commands/memory.md is not touched" {
  mkdir -p "$TEST_HOME/commands"
  printf '# my own memory command\n' > "$TEST_HOME/commands/memory.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  [ -f "$TEST_HOME/commands/memory.md" ]
}

@test "fresh-install settings.json contains our hook commands" {
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  grep -q 'hooks/session-start.sh' "$TEST_HOME/settings.json"
}

@test "update.sh --dry-run pulls nothing and writes nothing" {
  src_clone="$(mktemp -d)/repo"
  git clone -q "$REPO_ROOT" "$src_clone"
  env CLAUDE_HOME="$TEST_HOME" bash "$src_clone/install.sh" >/dev/null

  head_before="$(git -C "$src_clone" rev-parse HEAD)"
  ver_before="$(cat "$TEST_HOME/.memory-version")"
  # Run the WORKING-TREE update.sh (the installed copy in TEST_HOME comes from
  # the clone's committed HEAD and may lag behind uncommitted changes under test).
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/update.sh" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping git pull"* ]]
  [ "$(git -C "$src_clone" rev-parse HEAD)" = "$head_before" ]
  [ "$(cat "$TEST_HOME/.memory-version")" = "$ver_before" ]
  rm -rf "$(dirname "$src_clone")"
}
