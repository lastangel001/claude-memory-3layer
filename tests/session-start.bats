#!/usr/bin/env bats
# Tests for hooks/session-start.sh — staleness, CWD mismatch, privacy
# redaction (incl. multiline), compression flag, JSON validity.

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

run_hook() {
  run bash "$REPO_ROOT/hooks/session-start.sh"
}

json_is_valid() {
  # Use the repo's own validator so the test picks a WORKING parser (dodges the
  # Windows Store python3 stub — presence-only checks pick it and it exits 49).
  source "$REPO_ROOT/bin/lib/validate-json.sh"
  printf '%s' "$1" | _validate_json_stream
}

@test "emits valid JSON with protocol reminder (no SESSION.md)" {
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"MEMORY PROTOCOL ACTIVE"* ]]
}

@test "staleness warning fires when last_updated >24h" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago $((3*86400)))
cwd: $PWD
---
# Goal
old task
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"STALENESS WARNING"* ]]
}

@test "no staleness warning when last_updated is fresh" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
# Goal
current task
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" != *"STALENESS WARNING"* ]]
}

@test "missing last_updated marker produces suspicion note" {
  make_session "$PWD" <<EOF
# Goal
no frontmatter at all
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"no last_updated marker"* ]]
}

@test "cwd mismatch warning when session belongs to another project" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: C:/somewhere/else
---
# Goal
other project task
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"CWD MISMATCH"* ]]
}

@test "cwd mismatch detected in metadata-nested frontmatter (indexer rewrite, regression v6.15.0)" {
  make_session "$PWD" <<EOF
---
name: ""
metadata:
  node_type: memory
  last_updated: $(iso_ago 60)
  cwd: C:/somewhere/else
---
# Goal
other project task
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"CWD MISMATCH"* ]]
}

@test "privacy: single-line <private> block stripped from SESSION.md" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
key was <private>sk-secret-123</private>, stored in env.
EOF
  run_hook
  [ "$status" -eq 0 ]
  ! grep -q "sk-secret-123" "$SESSION_FILE"
  grep -q "stored in env" "$SESSION_FILE"
}

@test "privacy: MULTILINE <private> block stripped (regression v6.15.0)" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
before
<private>secret line A
secret line B</private>
after
EOF
  run_hook
  [ "$status" -eq 0 ]
  ! grep -q "secret line A" "$SESSION_FILE"
  ! grep -q "secret line B" "$SESSION_FILE"
  grep -q "before" "$SESSION_FILE"
  grep -q "after" "$SESSION_FILE"
}

@test "privacy: two <private> blocks on one line stripped non-greedily" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
a <private>one</private> keep <private>two</private> b
EOF
  run_hook
  [ "$status" -eq 0 ]
  ! grep -q "one" "$SESSION_FILE"
  ! grep -q "two" "$SESSION_FILE"
  grep -q "keep" "$SESSION_FILE"
}

@test "compression enabled by default" {
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"SESSION COMPRESSION: enabled"* ]]
  [[ "$output" == *"agent-only memory prose"* ]]
}

@test "compression disabled via env var" {
  CLAUDE_SESSION_COMPRESS=0 run bash "$REPO_ROOT/hooks/session-start.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SESSION COMPRESSION: disabled"* ]]
}

@test "compression disabled via flag file" {
  touch "$TEST_CLAUDE_HOME/.session-compress-disabled"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"SESSION COMPRESSION: disabled"* ]]
}

@test ".claude-private globs injected into context" {
  printf '# comment\nsecrets/**\n.env.local\n' > "$WORK_DIR/.claude-private"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"PRIVATE PATH EXCLUSIONS"* ]]
  [[ "$output" == *"secrets/**"* ]]
}

@test "staleness fires on metadata-nested last_updated (indexer format, matrix)" {
  make_session "$PWD" <<EOF
---
name: ""
metadata:
  node_type: memory
  last_updated: $(iso_ago $((3*86400)))
  cwd: $PWD
---
# Goal
old task
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"STALENESS WARNING"* ]]
}

@test "SESSION.md size warning fires above 4KB" {
  {
    printf -- '---\nlast_updated: %s\ncwd: %s\n---\n' "$(iso_ago 60)" "$PWD"
    head -c 5000 /dev/zero | tr '\0' 'x'
  } | make_session "$PWD"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"SESSION.md SIZE"* ]]
}

@test "no size warning for a small SESSION.md" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
# Goal
tiny
EOF
  run_hook
  [[ "$output" != *"SESSION.md SIZE"* ]]
}

@test "missing last_updated note is a strong imperative" {
  make_session "$PWD" <<EOF
# Goal
no frontmatter
EOF
  run_hook
  [[ "$output" == *"REQUIRED FIRST ACTION"* ]]
}

@test "version-drift nudge fires when source CHANGELOG is newer" {
  printf 'v1.0.0\n' > "$TEST_CLAUDE_HOME/.memory-version"
  fake_src="$(mktemp -d)"
  printf '## v9.9.9 — test\n' > "$fake_src/CHANGELOG.md"
  printf '%s\n' "$fake_src" > "$TEST_CLAUDE_HOME/.memory-source"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"UPDATE AVAILABLE"* ]]
  [[ "$output" == *"v9.9.9"* ]]
  rm -rf "$fake_src"
}

@test "version-drift nudge does not fire backwards (installed newer)" {
  printf 'v9.9.9\n' > "$TEST_CLAUDE_HOME/.memory-version"
  fake_src="$(mktemp -d)"
  printf '## v1.0.0 — test\n' > "$fake_src/CHANGELOG.md"
  printf '%s\n' "$fake_src" > "$TEST_CLAUDE_HOME/.memory-source"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" != *"UPDATE AVAILABLE"* ]]
  rm -rf "$fake_src"
}

@test "version-drift check is debounced (marker suppresses second run)" {
  printf 'v1.0.0\n' > "$TEST_CLAUDE_HOME/.memory-version"
  fake_src="$(mktemp -d)"
  printf '## v9.9.9 — test\n' > "$fake_src/CHANGELOG.md"
  printf '%s\n' "$fake_src" > "$TEST_CLAUDE_HOME/.memory-source"
  run_hook
  [[ "$output" == *"UPDATE AVAILABLE"* ]]
  # Second run within the week: marker is fresh, no repeat nudge.
  run_hook
  [[ "$output" != *"UPDATE AVAILABLE"* ]]
  rm -rf "$fake_src"
}

@test "hook-trace.log rotation caps the log at 2000 lines" {
  seq 1 5000 | sed 's/^/line /' > "$TEST_CLAUDE_HOME/debug/hook-trace.log"
  run_hook
  [ "$status" -eq 0 ]
  # After rotation the log holds ~2000 lines (+ this run's own append lines).
  [ "$(wc -l < "$TEST_CLAUDE_HOME/debug/hook-trace.log")" -lt 2100 ]
}

@test "closed session (status: done) does not raise the staleness warning" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago $((90*86400)))
cwd: $PWD
status: done
---
# Goal
(none — last task: shipped)
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" != *"STALENESS WARNING"* ]]
}

@test "closed session in metadata-nested frontmatter is not stale either (matrix)" {
  make_session "$PWD" <<EOF
---
name: ""
metadata:
  node_type: memory
  last_updated: $(iso_ago $((90*86400)))
  cwd: $PWD
  status: done
---
# Goal
(none)
EOF
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" != *"STALENESS WARNING"* ]]
}

@test "active old session still raises the staleness warning" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago $((3*86400)))
cwd: $PWD
status: active
---
# Goal
old task
EOF
  run_hook
  [[ "$output" == *"STALENESS WARNING"* ]]
}

@test "context carries absolute memory paths and no derive-the-slug instruction" {
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"/memory/SESSION.md"* ]]
  [[ "$output" == *"/memory/project.md"* ]]
  [[ "$output" == *"do NOT derive a project slug"* ]]
  [[ "$output" != *"Derive project slug from cwd"* ]]
}

@test "transcript_path on stdin decides the project directory" {
  d="$TEST_CLAUDE_HOME/projects/C--from-transcript/memory"
  mkdir -p "$d"
  cat > "$d/SESSION.md" <<EOF
---
last_updated: $(iso_ago $((3*86400)))
cwd: $PWD
---
# Goal
task of the transcript project
EOF
  printf '%s' '{"session_id":"s","transcript_path":"C:\\Users\\u\\.claude\\projects\\C--from-transcript\\abc.jsonl","source":"startup"}' > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"C--from-transcript/memory/SESSION.md"* ]]
  [[ "$output" == *"STALENESS WARNING"* ]]
}

@test "legacy slug directory is used and announced when only it holds memory" {
  source "$REPO_ROOT/bin/lib/slug.sh"
  legacy="$(_legacy_slug "$PWD")"
  _compute_slug "$PWD"
  if [[ "$legacy" == "$slug" ]]; then skip "cwd has no character the formulas disagree on"; fi
  mkdir -p "$TEST_CLAUDE_HOME/projects/$legacy/memory"
  printf -- '---\nlast_updated: %s\ncwd: %s\n---\n# Goal\nx\n' "$(iso_ago 60)" "$PWD" \
    > "$TEST_CLAUDE_HOME/projects/$legacy/memory/SESSION.md"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"LEGACY MEMORY DIR"* ]]
  [[ "$output" == *"$legacy/memory/SESSION.md"* ]]
  grep -q '"outcome":"degraded","note":"slug=legacy legacy-slug-dir"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "a clean run is journaled as ok in hook-diag.jsonl" {
  run_hook
  [ "$status" -eq 0 ]
  grep -q '"hook":"SessionStart","outcome":"ok","note":"slug=formula"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

# --- post-compaction re-injection (source = compact) ---

run_hook_source() {  # $1 = source value
  printf '{"session_id":"s","hook_event_name":"SessionStart","source":"%s"}' "$1" > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
}

small_session() {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
status: active
---
# Goal
ship the retry window fix

# State
- next: run the integration suite
EOF
}

@test "compact: SESSION.md is re-injected inside a memory-record frame" {
  small_session
  run_hook_source compact
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"<memory-record"* ]]
  [[ "$output" == *"RECORD of work done before the context was compacted"* ]]
  [[ "$output" == *"ship the retry window fix"* ]]
  [[ "$output" == *"next: run the integration suite"* ]]
}

@test "compact: the PreCompact snapshot rides along" {
  small_session
  cat > "$(dirname "$SESSION_FILE")/compact-snapshot.md" <<'EOF'
---
tags: [memory/l2, compact-snapshot]
---
# Git position at compaction
- branch: feature/x

# Last user turns (verbatim, oldest first)
1. please keep the 250 ms backoff
EOF
  run_hook_source compact
  json_is_valid "$output"
  [[ "$output" == *"Pre-compaction snapshot"* ]]
  [[ "$output" == *"please keep the 250 ms backoff"* ]]
  [[ "$output" == *"branch: feature/x"* ]]
  # Frontmatter of the snapshot file is not injected.
  [[ "$output" != *"compact-snapshot]"* ]]
}

@test "startup and resume do not inline SESSION.md" {
  small_session
  run_hook_source startup
  [[ "$output" != *"<memory-record"* ]]
  [[ "$output" != *"ship the retry window fix"* ]]
  run_hook_source resume
  [[ "$output" != *"<memory-record"* ]]
}

@test "compact: an oversize SESSION.md is not inlined — the model is told to read it" {
  {
    printf -- '---\nlast_updated: %s\ncwd: %s\n---\n# Goal\nUNIQUE-GOAL-MARKER\n' "$(iso_ago 60)" "$PWD"
    head -c 7000 /dev/zero | tr '\0' 'x'
  } | make_session "$PWD"
  run_hook_source compact
  json_is_valid "$output"
  [[ "$output" == *"too large to inline"* ]]
  [[ "$output" == *"READ IT NOW"* ]]
  [[ "$output" != *"UNIQUE-GOAL-MARKER"* ]]
}

# Near-limit SESSION.md + a snapshot long enough to be truncated at its budget.
big_session_and_snapshot() {
  {
    printf -- '---\nlast_updated: %s\ncwd: %s\n---\n# Goal\nCAP-MARKER\n' "$(iso_ago 60)" "$PWD"
    head -c 4700 /dev/zero | tr '\0' 'x'
  } | make_session "$PWD"
  # make_session ran in a pipeline subshell — its SESSION_FILE did not survive.
  SESSION_FILE="$TEST_CLAUDE_HOME/projects/$(slug_for "$PWD")/memory/SESSION.md"
  {
    printf '# Git position at compaction\n- branch: b\n\n# Last user turns (verbatim, oldest first)\n'
    for i in $(seq 1 60); do printf '%d. %s\n' "$i" "SNAP-TURN padding padding padding padding padding padding"; done
  } > "$(dirname "$SESSION_FILE")/compact-snapshot.md"
}

# .claude-private patterns enlarge the fixed part of the context by ~$1 chars.
bloat_base() {
  local n=$(( $1 / 40 )) i
  for i in $(seq 1 "$n"); do printf 'private/path/number/%04d/with/padding/**\n' "$i"; done > "$WORK_DIR/.claude-private"
}

@test "compact: maximum-size SESSION.md and snapshot both fit by default" {
  big_session_and_snapshot
  run_hook_source compact
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"CAP-MARKER"* ]]
  [[ "$output" == *"SNAP-TURN"* ]]
  [[ "$output" == *"snapshot truncated"* ]]
  # Whatever is emitted must stay under Claude Code's 10,000-character cap.
  [ "${#output}" -lt 10000 ]
}

@test "compact: invalid UTF-8 in SESSION.md or the snapshot is cleaned, not fatal" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
# Goal
UTF8-SESS-MARKER $(printf '\xd0')
EOF
  # A Cyrillic subject cut mid-character by a byte-counting tool: \xd0 alone.
  printf '# Git position at compaction\n- head: abc1234 Влита задача \xd0\n\n# Last user turns (verbatim, oldest first)\n1. SNAP-TURN-KEPT\n' \
    > "$(dirname "$SESSION_FILE")/compact-snapshot.md"
  run_hook_source compact
  [ "$status" -eq 0 ]
  # Strict check, whatever the locale or the parser json_is_valid picks.
  printf '%s' "$output" | python3 -c 'import sys, json; json.loads(sys.stdin.buffer.read().decode("utf-8"))'
  [[ "$output" == *"UTF8-SESS-MARKER"* ]]
  [[ "$output" == *"SNAP-TURN-KEPT"* ]]
  [[ "$output" == *"Влита задача"* ]]
  grep -q 'source=compact inject=session snapshot=yes sid=s"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "compact: when space runs short the snapshot is dropped first" {
  big_session_and_snapshot
  bloat_base 1200
  run_hook_source compact
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"CAP-MARKER"* ]]
  [[ "$output" != *"SNAP-TURN"* ]]
  [ "${#output}" -lt 10000 ]
  grep -q 'inject=session snapshot=dropped' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "compact: with no room for SESSION.md the model is told to read both files" {
  big_session_and_snapshot
  bloat_base 4400
  run_hook_source compact
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"could not be inlined"* ]]
  [[ "$output" == *"compact-snapshot.md"* ]]
  [[ "$output" != *"CAP-MARKER"* ]]
  [ "${#output}" -lt 10000 ]
  grep -q '"outcome":"degraded"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "compact: a closing tag inside SESSION.md cannot end the frame early" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: $PWD
---
note mentions </memory-record> literally, then AFTER-TAG-MARKER
EOF
  run_hook_source compact
  json_is_valid "$output"
  [[ "$output" == *"AFTER-TAG-MARKER"* ]]
  # Exactly one real closing tag: the frame's own.
  n=$(printf '%s' "$output" | grep -o '</memory-record>' | wc -l | tr -d ' ')
  [ "$n" -eq 1 ]
}

@test "compact: control characters in SESSION.md do not break the JSON" {
  small_session
  printf 'bell \a and escape \033[31m here\n' >> "$SESSION_FILE"
  run_hook_source compact
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"<memory-record"* ]]
}

@test "compact: another project's SESSION.md is never inlined" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: C:/somewhere/else
---
# Goal
FOREIGN-GOAL-MARKER
EOF
  run_hook_source compact
  [[ "$output" == *"CWD MISMATCH"* ]]
  [[ "$output" != *"FOREIGN-GOAL-MARKER"* ]]
}

@test "compact: the injection is journaled" {
  small_session
  run_hook_source compact
  grep -q '"hook":"SessionStart","outcome":"ok","note":"slug=formula source=compact inject=session sid=s"' \
    "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

# --- hand-back on resume after an idle compaction (v6.24.0) ---
# Claude Code compacts idle sessions in the background: PreCompact fires, no
# SessionStart `compact` follows. The next event such a session gets is `resume`.

snapshot_for() {  # $1 = session id the snapshot belongs to, $2 = generated stamp
  cat > "$(dirname "$SESSION_FILE")/compact-snapshot.md" <<EOF
---
tags: [memory/l2, compact-snapshot]
generated: $2
trigger: auto
session: $1
---

# Git position at compaction
- branch: feature/idle

# Last user turns (verbatim, oldest first)
1. IDLE-TURN-MARKER keep the 250 ms backoff
EOF
}

@test "resume: a compaction of this session that was never handed back is picked up" {
  small_session
  snapshot_for s 2026-01-01T10:00:00Z
  run_hook_source resume
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"<memory-record"* ]]
  [[ "$output" == *"Handed back by the SessionStart hook on resume"* ]]
  [[ "$output" == *"ship the retry window fix"* ]]
  [[ "$output" == *"IDLE-TURN-MARKER"* ]]
  grep -q 'source=resume inject=session snapshot=yes sid=s"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "resume: the record is handed back once, not on every resume" {
  small_session
  snapshot_for s 2026-01-01T10:00:00Z
  run_hook_source resume
  [[ "$output" == *"<memory-record"* ]]
  [ "$(cat "$(dirname "$SESSION_FILE")/.compact-handed-back")" = "s 2026-01-01T10:00:00Z" ]
  run_hook_source resume
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" != *"<memory-record"* ]]
  [[ "$output" != *"IDLE-TURN-MARKER"* ]]
}

@test "resume: a later compaction of the same session is handed back again" {
  small_session
  snapshot_for s 2026-01-01T10:00:00Z
  run_hook_source resume
  snapshot_for s 2026-01-02T08:30:00Z
  run_hook_source resume
  [[ "$output" == *"<memory-record"* ]]
  [ "$(cat "$(dirname "$SESSION_FILE")/.compact-handed-back")" = "s 2026-01-02T08:30:00Z" ]
}

@test "resume: after a compact hand-back the same record is not repeated" {
  small_session
  snapshot_for s 2026-01-01T10:00:00Z
  run_hook_source compact
  [[ "$output" == *"<memory-record"* ]]
  run_hook_source resume
  [[ "$output" != *"<memory-record"* ]]
}

@test "resume: another session's compaction is not handed to this one" {
  small_session
  snapshot_for some-other-session 2026-01-01T10:00:00Z
  run_hook_source resume
  [ "$status" -eq 0 ]
  [[ "$output" != *"<memory-record"* ]]
  [[ "$output" != *"IDLE-TURN-MARKER"* ]]
  [ ! -f "$(dirname "$SESSION_FILE")/.compact-handed-back" ]
}

@test "startup: a matching snapshot is not handed back (new session, nothing to restore)" {
  small_session
  snapshot_for s 2026-01-01T10:00:00Z
  run_hook_source startup
  [[ "$output" != *"<memory-record"* ]]
}

@test "compact: the last turns of another session are left out of the record" {
  small_session
  snapshot_for some-other-session 2026-01-01T10:00:00Z
  run_hook_source compact
  json_is_valid "$output"
  [[ "$output" == *"<memory-record"* ]]
  [[ "$output" == *"ship the retry window fix"* ]]
  [[ "$output" != *"IDLE-TURN-MARKER"* ]]
}

@test "resume: a cwd-mismatched SESSION.md is not handed back" {
  make_session "$PWD" <<EOF
---
last_updated: $(iso_ago 60)
cwd: C:/somewhere/else
---
# Goal
FOREIGN-GOAL-MARKER
EOF
  snapshot_for s 2026-01-01T10:00:00Z
  run_hook_source resume
  [[ "$output" != *"FOREIGN-GOAL-MARKER"* ]]
  [[ "$output" != *"<memory-record"* ]]
}

# --- background refresh block (dead until v6.21.0) ---

wait_for_file() {  # $1 = path, waits up to ~15 s
  local i
  for i in $(seq 1 75); do
    [[ -s "$1" ]] && return 0
    sleep 0.2
  done
  return 1
}

@test "paths.sh: _augment_node_path survives set -e when a directory is missing" {
  run bash -c "set -euo pipefail; source '$REPO_ROOT/bin/lib/paths.sh'; _augment_node_path; echo SURVIVED"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SURVIVED"* ]]
}

@test "background block runs: qmd update is called and the completion stamp is written" {
  stub_dir="$(mktemp -d)"
  cat > "$stub_dir/qmd" <<'EOF'
#!/usr/bin/env bash
echo "stub qmd $*"
EOF
  chmod +x "$stub_dir/qmd"
  printf '{"source":"startup"}' > "$WORK_DIR/.in.json"
  run bash -c "PATH='$stub_dir':\"\$PATH\" QMD_FORCE_REFRESH=1 bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  # The hook's own output is still clean JSON — nothing from the background leaks in.
  json_is_valid "$output"
  wait_for_file "$TEST_CLAUDE_HOME/.qmd-last-refresh-done"
  grep -q '"hook":"SessionStartBg","outcome":"ok"' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
  rm -rf "$stub_dir"
}

@test "background block is skipped inside the 6h debounce window" {
  date +%s > "$TEST_CLAUDE_HOME/.qmd-last-refresh"
  run_hook
  [ "$status" -eq 0 ]
  sleep 1
  [ ! -f "$TEST_CLAUDE_HOME/.qmd-last-refresh-done" ]
}

# --- transcript export: its own marker, one per project (v6.25.2) ---

tx_setup() {  # a project with one session file; the export script installed
  TX_PROJ="$TEST_CLAUDE_HOME/projects/C--tx-proj"
  mkdir -p "$TX_PROJ"
  cp "$REPO_ROOT/bin/transcript-export.sh" "$TEST_CLAUDE_HOME/bin/"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"export me please"}}' > "$TX_PROJ/abc.jsonl"
  printf '%s' '{"session_id":"s","transcript_path":"C:\\Users\\u\\.claude\\projects\\C--tx-proj\\abc.jsonl","source":"startup"}' > "$WORK_DIR/.in.json"
}

@test "transcript export runs inside the 6h qmd window, whatever another project's marker says" {
  tx_setup
  date +%s > "$TEST_CLAUDE_HOME/.qmd-last-refresh"
  mkdir -p "$TEST_CLAUDE_HOME/projects/C--other/memory/raw/transcripts"
  date +%s > "$TEST_CLAUDE_HOME/projects/C--other/memory/raw/transcripts/.last-export"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  wait_for_file "$TX_PROJ/memory/raw/transcripts/abc.md"
  grep -q "export me please" "$TX_PROJ/memory/raw/transcripts/abc.md"
  [ -s "$TX_PROJ/memory/raw/transcripts/.last-export" ]
  # The index refresh keeps its own, machine-wide window.
  [ ! -f "$TEST_CLAUDE_HOME/.qmd-last-refresh-done" ]
}

qmd_stub() {  # a qmd that leaves a trace of each call. The hook puts the npm
              # folders first on PATH: callers empty APPDATA / USERPROFILE / HOME
              # so a real qmd there is not the one that runs.
  QMD_STUB_DIR="$(mktemp -d)"
  cat > "$QMD_STUB_DIR/qmd" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$QMD_STUB_DIR/calls"
EOF
  chmod +x "$QMD_STUB_DIR/qmd"
}

@test "an export that wrote a file inside the 6h window updates the index; one that wrote nothing does not" {
  tx_setup
  qmd_stub
  date +%s > "$TEST_CLAUDE_HOME/.qmd-last-refresh"
  run bash -c "APPDATA= USERPROFILE= HOME='$WORK_DIR' PATH='$QMD_STUB_DIR':\"\$PATH\" bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  wait_for_file "$QMD_STUB_DIR/calls"
  grep -q '^update' "$QMD_STUB_DIR/calls"
  [ ! -f "$TEST_CLAUDE_HOME/.qmd-last-refresh-done" ]
  # Next window: the export is current, nothing is written, no index update.
  rm -f "$QMD_STUB_DIR/calls" "$TX_PROJ/memory/raw/transcripts/.last-export"
  touch "$TX_PROJ/memory/raw/transcripts/abc.md"
  run bash -c "APPDATA= USERPROFILE= HOME='$WORK_DIR' PATH='$QMD_STUB_DIR':\"\$PATH\" bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  wait_for_file "$TX_PROJ/memory/raw/transcripts/.last-export-done"
  sleep 2
  [ ! -e "$QMD_STUB_DIR/calls" ]
  rm -rf "$QMD_STUB_DIR"
}

@test "a start inside the project's own export window does not export again" {
  tx_setup
  date +%s > "$TEST_CLAUDE_HOME/.qmd-last-refresh"
  mkdir -p "$TX_PROJ/memory/raw/transcripts"
  date +%s > "$TX_PROJ/memory/raw/transcripts/.last-export"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  sleep 2
  [ ! -e "$TX_PROJ/memory/raw/transcripts/abc.md" ]
}

@test "no export is kicked off for an opted-out machine or a private project" {
  tx_setup
  date +%s > "$TEST_CLAUDE_HOME/.qmd-last-refresh"
  touch "$TEST_CLAUDE_HOME/.transcript-export-disabled"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  [ ! -e "$TX_PROJ/memory/raw/transcripts/.last-export" ]
  rm -f "$TEST_CLAUDE_HOME/.transcript-export-disabled"
  touch "$WORK_DIR/.claude-private"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  [ ! -e "$TX_PROJ/memory/raw/transcripts/.last-export" ]
}

# --- git worktrees: project.md is shared, SESSION.md is per worktree ---

@test "linked worktree: project.md points at the main checkout, SESSION.md stays local" {
  main="$WORK_DIR/main"
  mkdir -p "$main" && cd "$main"
  git init -q . 2>/dev/null
  printf 'x\n' > f.txt && git add f.txt
  git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m init
  git worktree add -q "$WORK_DIR/wt" -b feature-x 2>/dev/null
  cd "$WORK_DIR/wt"
  source "$REPO_ROOT/bin/lib/slug.sh"
  # Expected slug comes from the path as GIT reports it: under Git Bash the
  # mktemp path (/tmp/…) is an alias of a Windows directory, and the hook
  # derives the main checkout from git, exactly as it would in a real session.
  top="$(git -C "$main" rev-parse --show-toplevel)"
  if [[ "$top" =~ ^([A-Za-z]):/(.*)$ ]]; then top="/${BASH_REMATCH[1],,}/${BASH_REMATCH[2]}"; fi
  _compute_slug "$top";             main_slug="$slug"
  _compute_slug "$WORK_DIR/wt";     wt_slug="$slug"
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"GIT WORKTREE"* ]]
  [[ "$output" == *"$main_slug/memory/project.md"* ]]
  [[ "$output" == *"$wt_slug/memory/SESSION.md"* ]]
  cd "$main" && git worktree remove --force "$WORK_DIR/wt" 2>/dev/null || true
}

@test "main checkout: no worktree note, project.md is its own" {
  git init -q . 2>/dev/null
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" != *"GIT WORKTREE"* ]]
}

@test "output JSON stays valid with SESSION.md containing quotes and backslashes" {
  make_session "$PWD" <<'EOF'
---
last_updated: 2020-01-01T00:00:00Z
cwd: C:/somewhere/else
---
path "C:\temp\x" and "quoted" text
EOF
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
}

# --- project.md: the Brief is inlined, the rest is not loaded (v6.25.0) ---

make_project() {  # content from stdin → project.md of the current directory
  local d="$TEST_CLAUDE_HOME/projects/$(slug_for "$PWD")/memory"
  mkdir -p "$d"
  cat > "$d/project.md"
  PROJECT_FILE="$d/project.md"
}

@test "brief: the Brief section and the latest Timeline lines are inlined, the rest is not" {
  make_project <<'EOF'
# Project
## Brief
BRIEF-MARKER ships from the release branch only
## Architecture
ARCH-MARKER must not be loaded at start
## Timeline
- 2026-01-01: T-ONE oldest
- 2026-01-02: T-TWO
- 2026-01-03: T-THREE
- 2026-01-04: T-FOUR
- 2026-01-05: T-FIVE
- 2026-01-06: T-SIX newest
EOF
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *'kind=\"project-brief\"'* ]]
  [[ "$output" == *"BRIEF-MARKER"* ]]
  [[ "$output" != *"ARCH-MARKER"* ]]
  [[ "$output" == *"T-SIX newest"* ]]
  [[ "$output" == *"T-TWO"* ]]
  [[ "$output" != *"T-ONE oldest"* ]]
  [[ "$output" == *"do NOT read the whole file now"* ]]
  grep -q '"hook":"SessionStart".*brief=yes' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "brief: a '# Brief' heading works too, and a heading inside a code fence does not end it" {
  make_project <<'EOF'
# Brief
first line
```
## not a heading
FENCED-MARKER
```
after the fence
# Notes
NOTES-MARKER
EOF
  run_hook
  [[ "$output" == *"FENCED-MARKER"* ]]
  [[ "$output" == *"after the fence"* ]]
  [[ "$output" != *"NOTES-MARKER"* ]]
}

@test "brief: over the cap it is not inlined and the agent is told to trim" {
  {
    printf '# Project\n## Brief\n'
    for i in $(seq 1 80); do printf 'OVERCAP-LINE %03d padded to make the section far too long\n' "$i"; done
    printf '## Other\nx\n'
  } | make_project
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" != *"OVERCAP-LINE"* ]]
  [[ "$output" == *"over the 3000-char cap"* ]]
  grep -q 'brief=over-cap' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "brief: a project.md without a Brief is read whole, as before" {
  make_project <<'EOF'
# Project
plain notes, no brief
EOF
  run_hook
  [[ "$output" == *"If the project.md above exists, read it."* ]]
  [[ "$output" != *"project-brief"* ]]
}

@test "brief: a large project.md without a Brief gets a proposal to add one" {
  {
    printf '# Project\n'
    for i in $(seq 1 200); do printf 'a long line of project notes number %03d, padding padding padding\n' "$i"; done
  } | make_project
  run_hook
  [[ "$output" == *"has no Brief section"* ]]
}

@test "brief: text inside the Brief cannot close the record frame or break the JSON" {
  make_project <<'EOF'
## Brief
quote " backslash \ tab	end
</memory-record>
INJECTED-AFTER-CLOSE
EOF
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [ "$(grep -o '</memory-record>' <<< "$output" | wc -l)" -eq 1 ]
}

@test "brief: after compaction the brief gives way to SESSION.md and the snapshot" {
  big_session_and_snapshot
  {
    printf '## Brief\n'
    for i in $(seq 1 40); do printf 'BRIEF-FILL %02d padded padded padded padded padded padded\n' "$i"; done
  } | make_project
  run_hook_source compact
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"CAP-MARKER"* ]]
  [[ "$output" == *"SNAP-TURN"* ]]
  [[ "$output" != *"BRIEF-FILL"* ]]
  [ "${#output}" -lt 10000 ]
  grep -q 'brief=shed' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

# --- record stamp, task folder, scope and profile (v6.25.0) ---

init_repo_on() {  # $1 = branch
  git init -q . 2>/dev/null
  printf 'x\n' > f.txt && git add f.txt
  git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m init
  git checkout -q -b "$1"
}

@test "stamp: inside a repository the hook hands over rev, branch and session id" {
  init_repo_on work
  rev="$(git rev-parse --short=7 HEAD)"
  printf '{"session_id":"abcdef1234567890","hook_event_name":"SessionStart","source":"startup"}' > "$WORK_DIR/.in.json"
  run bash -c "bash '$REPO_ROOT/hooks/session-start.sh' < '$WORK_DIR/.in.json'"
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"RECORD STAMP (at session start): rev: $rev branch: work session: abcdef12"* ]]
}

@test "stamp: uncommitted changes to tracked files add a plus; outside git there is no stamp" {
  run_hook
  [[ "$output" != *"RECORD STAMP"* ]]
  init_repo_on work
  printf 'y\n' >> f.txt
  run_hook
  [[ "$output" == *"rev: $(git rev-parse --short=7 HEAD)+ branch: work"* ]]
}

@test "task folder: named when the repository declares one and the branch carries a key" {
  init_repo_on feature/ABC-12-retry-window
  printf 'task_dir: docs/tasks/<KEY>\n' > .claude-memory
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"TASK FOLDER: branch feature/ABC-12-retry-window"* ]]
  [[ "$output" == *"task ABC-12"* ]]
  [[ "$output" == *"docs/tasks/ABC-12/ (not created yet"* ]]
  mkdir -p docs/tasks/ABC-12
  run_hook
  [[ "$output" == *"docs/tasks/ABC-12/ (exists)"* ]]
}

@test "task folder: silent without the file, without a key in the branch, or with an unsafe path" {
  init_repo_on feature/ABC-12-retry-window
  run_hook
  [[ "$output" != *"TASK FOLDER"* ]]
  printf 'task_dir: ../outside/<KEY>\n' > .claude-memory
  run_hook
  [[ "$output" != *"TASK FOLDER"* ]]
  printf 'task_dir: docs/tasks/<KEY>\n' > .claude-memory
  git checkout -q -b cleanup
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" != *"TASK FOLDER"* ]]
}

@test "task folder: a custom key pattern with a capture group" {
  init_repo_on task-417-export
  printf 'task_dir: notes/<KEY>\ntask_key: ^task-([0-9]+)\n' > .claude-memory
  run_hook
  [[ "$output" == *"task 417"* ]]
  [[ "$output" == *"notes/417/"* ]]
}

@test "scope: CLAUDE_MEMORY_SCOPE is announced; unset or 'all' says nothing" {
  run_hook
  [[ "$output" != *"MEMORY SCOPE"* ]]
  CLAUDE_MEMORY_SCOPE=all run_hook
  [[ "$output" != *"MEMORY SCOPE"* ]]
  export CLAUDE_MEMORY_SCOPE="self, C--dev-shared"
  run_hook
  unset CLAUDE_MEMORY_SCOPE
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"MEMORY SCOPE (CLAUDE_MEMORY_SCOPE)"* ]]
  [[ "$output" == *"plus: C--dev-shared"* ]]
  [[ "$output" == *"not an access control"* ]]
}

@test "identity: off withholds L0, a path replaces it" {
  export CLAUDE_MEMORY_IDENTITY=off
  run_hook
  [[ "$output" == *"IDENTITY (L0) is withheld from this session"* ]]
  [[ "$output" != *"1. Read ~/.claude/memory/IDENTITY.md (L0)."* ]]
  export CLAUDE_MEMORY_IDENTITY="/profiles/reviewer.md"
  run_hook
  unset CLAUDE_MEMORY_IDENTITY
  json_is_valid "$output"
  [[ "$output" == *"Read /profiles/reviewer.md"* ]]
  [[ "$output" == *"Do NOT read the default IDENTITY.md"* ]]
}

# --- v6.25.1: the caps are in characters, the Timeline goes by date ------------

@test "brief: a Cyrillic Brief under 3000 characters is inlined though it is over 3000 bytes" {
  {
    printf '# Проект\n## Brief\nКИРИЛЛИЦА-МАРКЕР\n'
    for i in $(seq 100 164); do printf 'строка номер %s: что нужно знать сразу\n' "$i"; done
    printf '## Остальное\nНЕ-ЗАГРУЖАТЬ\n'
  } | make_project
  # make_project ran in a pipeline, so PROJECT_FILE did not come back: name the file
  [ "$(wc -c < "$TEST_CLAUDE_HOME/projects/$(slug_for "$PWD")/memory/project.md")" -gt 4000 ]
  export LC_ALL=C
  run_hook
  unset LC_ALL
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"КИРИЛЛИЦА-МАРКЕР"* ]]
  [[ "$output" == *"строка номер 164"* ]]
  [[ "$output" != *"НЕ-ЗАГРУЖАТЬ"* ]]
  [[ "$output" != *"over the 3000-char cap"* ]]
  grep -q 'brief=yes' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "brief: over the cap the message gives the size in characters" {
  {
    printf '# Проект\n## Brief\n'
    for i in $(seq 100 179); do printf 'строка номер %s: что нужно знать сразу\n' "$i"; done
    printf '## Остальное\nx\n'
  } | make_project
  export LC_ALL=C
  run_hook
  unset LC_ALL
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  # 80 lines of 39 characters and 79 line breaks between them (5,519 bytes)
  [[ "$output" == *"Its Brief section is 3199 chars"*"over the 3000-char cap"* ]]
  grep -q 'brief=over-cap' "$TEST_CLAUDE_HOME/debug/hook-diag.jsonl"
}

@test "brief: a Timeline line is cut at 240 characters, not 240 bytes" {
  local short long
  short="- 2026-12-01: $(printf 'ж%.0s' $(seq 1 200)) КОНЕЦ-КОРОТКОЙ"   # 229 chars, over 400 bytes
  long="- 2026-12-02: $(printf 'ы%.0s' $(seq 1 300)) КОНЕЦ-ДЛИННОЙ"
  printf '# Проект\n## Brief\nx\n## Timeline\n%s\n%s\n' "$short" "$long" | make_project
  export LC_ALL=C
  run_hook
  unset LC_ALL
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"КОНЕЦ-КОРОТКОЙ"* ]]
  [[ "$output" != *"КОНЕЦ-ДЛИННОЙ"* ]]
  [[ "$output" == *"$(printf 'ы%.0s' $(seq 1 226)) [...]"* ]]
}

@test "brief: Timeline lines come from a first-level heading too, the latest by date wherever they sit" {
  make_project <<'EOF'
# Project
## Brief
BRIEF-MARKER
# Timeline
- 2026-02-06: TL-SIX newest, written at the top
- 2026-02-05: TL-FIVE
- 2026-02-04: TL-FOUR
- 2026-02-03: TL-THREE
- 2026-02-02: TL-TWO
- 2026-02-01: TL-ONE oldest, at the bottom
EOF
  run_hook
  [ "$status" -eq 0 ]
  json_is_valid "$output"
  [[ "$output" == *"BRIEF-MARKER"* ]]
  [[ "$output" == *"TL-SIX newest"* ]]
  [[ "$output" == *"TL-TWO"* ]]
  [[ "$output" != *"TL-ONE oldest"* ]]
  # shown in the order they happened
  [[ "$output" == *"TL-TWO"*"TL-SIX newest"* ]]
}

# --- a partial install: a library the hook sources is not there ---

@test "a missing library ends in the fallback JSON that names it, not in exit 1 with no output" {
  for lib in slug.sh validate-json.sh; do
    cp "$REPO_ROOT/bin/lib/"*.sh "$TEST_CLAUDE_HOME/bin/lib/"
    rm -f "$TEST_CLAUDE_HOME/bin/lib/$lib"
    run_hook
    [ "$status" -eq 0 ]
    [[ "$output" == *'"hookEventName":"SessionStart"'* ]]
    [[ "$output" == *"MEMORY HOOK ERROR"* ]]
    [[ "$output" == *"missing-lib=$lib"* ]]
    json_is_valid "$output"
  done
  grep -q 'missing-lib=slug.sh' "$TEST_CLAUDE_HOME/debug/hook-trace.log"
}
