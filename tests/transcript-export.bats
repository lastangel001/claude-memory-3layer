#!/usr/bin/env bats
# Tests for bin/transcript-export.sh — verbatim recall layer (v6.16.0).

load helpers

setup() {
  setup_claude_home
  SLUG="C--dev-proj"
  PROJ_DIR="$TEST_CLAUDE_HOME/projects/$SLUG"
  mkdir -p "$PROJ_DIR"
  WORK_DIR="$(mktemp -d)"
}

teardown() {
  teardown_claude_home
  rm -rf "$WORK_DIR"
}

make_jsonl() {
  cat > "$PROJ_DIR/sess-1.jsonl" <<'EOF'
{"type":"user","message":{"role":"user","content":"fix the login bug please"}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Found it: token expiry uses < not <=."},{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"grep -r expiry"}}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"noise from tool"}]}}
{"type":"user","isMeta":true,"message":{"role":"user","content":"meta line skipped"}}
{"type":"user","message":{"role":"user","content":"key is <private>sk-secret-123</private> ok"}}
EOF
}

run_export() {
  (cd "$WORK_DIR" && run_export_inner)
}

run_export_inner() {
  CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
}

@test "exports user+assistant text, skips tool noise and meta lines" {
  make_jsonl
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  [ -f "$out" ]
  grep -q "fix the login bug" "$out"
  grep -q "token expiry uses" "$out"
  ! grep -q "noise from tool" "$out"
  ! grep -q "meta line skipped" "$out"
}

@test "strips <private> blocks from export" {
  make_jsonl
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  [ -f "$out" ]
  ! grep -q "sk-secret-123" "$out"
}

@test "strips hook-injected <memory-record> blocks from export (loop guard)" {
  make_jsonl
  cat >> "$PROJ_DIR/sess-1.jsonl" <<'EOF'
{"type":"user","message":{"role":"user","content":"before <memory-record kind=\"record-of-past-work\">\nINJECTED-STATE-MARKER\n</memory-record> after-record"}}
EOF
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  ! grep -q "INJECTED-STATE-MARKER" "$out"
  grep -q "after-record" "$out"
}

@test "opt-out flag file disables export" {
  make_jsonl
  touch "$TEST_CLAUDE_HOME/.transcript-export-disabled"
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  [ ! -e "$PROJ_DIR/memory/raw/transcripts/sess-1.md" ]
}

@test ".claude-private in project root skips export entirely" {
  make_jsonl
  touch "$WORK_DIR/.claude-private"
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  [ ! -e "$PROJ_DIR/memory/raw/transcripts/sess-1.md" ]
}

@test "a slug given by hand from another folder: .claude-private in the project's recorded cwd still skips" {
  make_jsonl
  local root="$WORK_DIR/private-repo"
  mkdir -p "$root" "$PROJ_DIR/memory"
  touch "$root/.claude-private"
  printf -- '---\ncwd: %s\n---\n\n# Goal\nx\n' "$root" > "$PROJ_DIR/memory/SESSION.md"
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  [ ! -e "$PROJ_DIR/memory/raw/transcripts/sess-1.md" ]
  # A recorded cwd without the file does not block the export.
  rm -f "$root/.claude-private"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ -s "$PROJ_DIR/memory/raw/transcripts/sess-1.md" ]
}

@test "incremental: unchanged jsonl is not re-exported" {
  make_jsonl
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  [ -f "$out" ]
  # Mark the export, re-run, marker must survive (file not rewritten).
  echo "MARKER-DO-NOT-REWRITE" >> "$out"
  touch -d "2020-01-01" "$PROJ_DIR/sess-1.jsonl" 2>/dev/null || touch -t 202001010000 "$PROJ_DIR/sess-1.jsonl"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  grep -q "MARKER-DO-NOT-REWRITE" "$out"
}

# --- size cap: a long session keeps its end (v6.25.2) ---

make_long_jsonl() {  # six turns of ~350 bytes; Cyrillic, so a byte cut can land inside a character
  local i who filler
  filler=$(printf 'слово %.0s' $(seq 1 30))
  for i in 1 2 3 4 5 6; do
    who=user
    [[ $((i % 2)) -eq 0 ]] && who=assistant
    printf '{"type":"%s","message":{"role":"%s","content":"TURN-%s %s"}}\n' "$who" "$who" "$i" "$filler"
  done > "$PROJ_DIR/sess-1.jsonl"
}

@test "a session over the cap keeps its latest turns, from a message boundary" {
  make_long_jsonl
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" TRANSCRIPT_MAX_BYTES=1000 bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  grep -q "TURN-6" "$out"
  grep -q "TURN-5" "$out"
  ! grep -q "TURN-1" "$out"
  ! grep -q "TURN-4" "$out"
  grep -q "truncated at size cap" "$out"
  # The kept part starts at a whole message, not in the middle of one.
  grep -A2 "truncated at size cap" "$out" | grep -q '^\*\*User:\*\*$'
  ! grep -q $'\xef\xbf\xbd' "$out"
  # The cap holds on disk: no CRLF added on the way out (python on Windows did).
  ! grep -q $'\r' "$out"
  [ "$(wc -c < "$out")" -lt 1600 ]
}

@test "a session under the cap is exported whole, with no truncation line" {
  make_long_jsonl
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  grep -q "TURN-1" "$out"
  grep -q "TURN-6" "$out"
  ! grep -q "truncated at size cap" "$out"
}

@test "one message longer than the cap keeps its end and stays valid UTF-8" {
  filler=$(printf 'слово %.0s' $(seq 1 300))
  printf '{"type":"user","message":{"role":"user","content":"START-MARK %s END-MARK"}}\n' "$filler" > "$PROJ_DIR/sess-1.jsonl"
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" TRANSCRIPT_MAX_BYTES=1001 bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  out="$PROJ_DIR/memory/raw/transcripts/sess-1.md"
  grep -q "END-MARK" "$out"
  ! grep -q "START-MARK" "$out"
  grep -q "truncated at size cap" "$out"
  ! grep -q $'\xef\xbf\xbd' "$out"
  [ "$(wc -c < "$out")" -lt 2000 ]
}

# --- the window is measured from the last entry, not from the file's date (v6.25.3) ---

iso_days_ago() {  # $1 = days -> UTC ISO-8601 with milliseconds, GNU or BSD date
  date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null \
    || date -u -v-"$1"d +%Y-%m-%dT%H:%M:%S.000Z
}

make_dated_jsonl() {  # $1 = session name, $2 = timestamp of its only message, $3 = its text
  printf '{"type":"user","timestamp":"%s","message":{"role":"user","content":"%s"}}\n' "$2" "$3" \
    > "$PROJ_DIR/$1.jsonl"
  # what Claude Code appends long after a session ended: no timestamp, new file date
  printf '%s\n' '{"type":"cost-state","sessionId":"s","totalCostUSD":1}' \
                '{"type":"last-prompt","lastPrompt":"p","sessionId":"s"}' >> "$PROJ_DIR/$1.jsonl"
}

@test "a session that ended before the window is not exported, though its file changed today" {
  make_dated_jsonl old-1 "$(iso_days_ago 200)" "SESSION-FROM-LONG-AGO"
  make_dated_jsonl new-1 "$(iso_days_ago 1)" "SESSION-FROM-YESTERDAY"
  run run_export
  [ "$status" -eq 0 ]
  [ ! -e "$PROJ_DIR/memory/raw/transcripts/old-1.md" ]
  grep -q "SESSION-FROM-YESTERDAY" "$PROJ_DIR/memory/raw/transcripts/new-1.md"
}

@test "TRANSCRIPT_KEEP_DAYS moves the window for the last entry too" {
  make_dated_jsonl mid-1 "$(iso_days_ago 40)" "SESSION-FROM-FORTY-DAYS-AGO"
  run run_export
  [ "$status" -eq 0 ]
  [ ! -e "$PROJ_DIR/memory/raw/transcripts/mid-1.md" ]
  cd "$WORK_DIR"
  run env CLAUDE_HOME="$TEST_CLAUDE_HOME" TRANSCRIPT_KEEP_DAYS=60 bash "$REPO_ROOT/bin/transcript-export.sh" "$SLUG"
  [ "$status" -eq 0 ]
  grep -q "SESSION-FROM-FORTY-DAYS-AGO" "$PROJ_DIR/memory/raw/transcripts/mid-1.md"
}

@test "an older timestamp inside a later line does not age a recent session" {
  make_dated_jsonl mix-1 "$(iso_days_ago 2)" "RECENT-WITH-OLD-PAYLOAD"
  printf '%s\n' '{"type":"user","toolUseResult":{"timestamp":"2001-02-03T04:05:06.000Z"},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"x"}]}}' \
    >> "$PROJ_DIR/mix-1.jsonl"
  run run_export
  [ "$status" -eq 0 ]
  grep -q "RECENT-WITH-OLD-PAYLOAD" "$PROJ_DIR/memory/raw/transcripts/mix-1.md"
}

# --- completion stamp (v6.26.0) ---

@test "a finished export leaves a completion stamp; a switched-off one leaves none" {
  make_jsonl
  run run_export
  [ "$status" -eq 0 ]
  stamp="$PROJ_DIR/memory/raw/transcripts/.last-export-done"
  [[ "$(cat "$stamp")" =~ ^[0-9]+$ ]]
  rm -f "$stamp"
  touch "$TEST_CLAUDE_HOME/.transcript-export-disabled"
  run run_export
  [ "$status" -eq 0 ]
  [ ! -e "$stamp" ]
}
