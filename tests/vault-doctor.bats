#!/usr/bin/env bats
# Tests for bin/vault-doctor.sh — memory content health: IDENTITY size,
# SESSION oversize + staleness, and the --fix stale-session wipe.

load helpers

setup() {
  TEST_HOME="$(mktemp -d)"
  mkdir -p "$TEST_HOME/memory" "$TEST_HOME/projects"
  printf 'one line identity\n' > "$TEST_HOME/memory/IDENTITY.md"
  # Neutral cwd with no .claude-docs so the repo-docs section is skipped.
  WORK_DIR="$(mktemp -d)"
  cd "$WORK_DIR"
}

teardown() {
  cd /
  rm -rf "$WORK_DIR" "$TEST_HOME"
}

mk_session() {  # $1=slug  $2=last_updated  $3=extra-bytes
  local d="$TEST_HOME/projects/$1/memory"
  mkdir -p "$d"
  {
    printf -- '---\nlast_updated: %s\ncwd: C:/some/%s\n---\n# Goal\nx\n' "$2" "$1"
    [[ -n "${3:-}" ]] && head -c "$3" /dev/zero | tr '\0' 'y'
  } > "$d/SESSION.md"
  printf '%s' "$d/SESSION.md"
}

@test "vault-doctor passes when memory is healthy (exit 0)" {
  mk_session "C--fresh" "$(iso_ago 3600)" >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
}

@test "vault-doctor warns on IDENTITY.md over the 25-line cap" {
  seq 1 40 > "$TEST_HOME/memory/IDENTITY.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"over"*"line cap"* ]]
}

@test "vault-doctor flags a stale session but does not wipe without --fix" {
  sf="$(mk_session "C--stale" "$(iso_ago $((40*86400)))")"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"stale"* ]]
  # Original goal still present (not wiped).
  grep -q '# Goal' "$sf"
  ! grep -q 'wiped by vault-doctor' "$sf"
}

@test "vault-doctor --fix wipes a stale session and keeps its cwd" {
  sf="$(mk_session "C--stale2" "$(iso_ago $((40*86400)))")"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  grep -q 'wiped by vault-doctor' "$sf"
  grep -q 'cwd: C:/some/C--stale2' "$sf"
  ls "$sf".bak-* >/dev/null
}

@test "vault-doctor leaves a fresh session untouched under --fix" {
  sf="$(mk_session "C--fresh2" "$(iso_ago 3600)")"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  ! grep -q 'wiped by vault-doctor' "$sf"
}

@test "vault-doctor does not call a closed (status: done) session stale" {
  d="$TEST_HOME/projects/C--closed/memory"
  mkdir -p "$d"
  printf -- '---\nlast_updated: %s\ncwd: %s\nstatus: done\n---\n# Goal\n(none)\n' \
    "$(iso_ago $((90*86400)))" "$WORK_DIR" > "$d/SESSION.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  [[ "$output" != *"C--closed"* ]]
  ! ls "$d"/SESSION.md.bak-* >/dev/null 2>&1
}

# Claude Code's Write/Edit re-nests the header of a file in the memory folder
# under `metadata:` (gotchas.md). The doctor must read the fields there too.
mk_nested_session() {  # $1 = slug, $2 = last_updated, $3 = status, $4 = cwd (default: a path that is not there)
  local d="$TEST_HOME/projects/$1/memory"
  mkdir -p "$d"
  printf -- '---\nname: ""\nmetadata:\n  node_type: memory\n  last_updated: %s\n  cwd: %s\n  status: %s\n  tags:\n    - memory/l2\n    - session\n  originSessionId: 0000\n  modified: 2026-01-01T00:00:00.000Z\n---\n\n# Goal\nnested\n' \
    "$2" "${4:-C:/some/$1}" "$3" > "$d/SESSION.md"
  echo "$d/SESSION.md"
}

@test "vault-doctor reads a closed session whose header is nested under metadata:" {
  sf="$(mk_nested_session "C--nested-closed" "$(iso_ago $((90*86400)))" done "$WORK_DIR")"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  [[ "$output" != *"C--nested-closed"* ]]
  ! ls "$sf".bak-* >/dev/null 2>&1
}

@test "vault-doctor --fix wipes a stale nested-header session and keeps its cwd" {
  sf="$(mk_nested_session "C--nested-stale" "$(iso_ago $((90*86400)))" active)"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  grep -q 'wiped by vault-doctor' "$sf"
  grep -q 'cwd: C:/some/C--nested-stale' "$sf"
  ls "$sf".bak-* >/dev/null
}

# --- --fix leaves a Timeline line before the wipe ---

mk_goal_session() {  # $1 = slug, $2 = last_updated, $3 = cwd (default: a path that is not there)
  local d="$TEST_HOME/projects/$1/memory"
  mkdir -p "$d"
  printf -- '---\nlast_updated: %s\ncwd: %s\n---\n\n# Goal\n\n- Teach the parser nested lists\n\n# State\n- branch: feat/lists\n- next: add the indent test\n\n# Decisions\n' \
    "$2" "${3:-C:/some/$1}" > "$d/SESSION.md"
  printf '%s' "$d/SESSION.md"
}

@test "vault-doctor --fix writes the goal and next step to Timeline before the wipe" {
  lu="$(iso_ago $((40*86400)))"
  sf="$(mk_goal_session "C--tl-new" "$lu")"
  pf="$TEST_HOME/projects/C--tl-new/memory/project.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  grep -q 'wiped by vault-doctor' "$sf"
  grep -q '^## Timeline$' "$pf"
  grep -qxF -- "- ${lu:0:10}: Teach the parser nested lists — next: add the indent test (closed stale 40d)" "$pf"
  [[ "$output" == *"Timeline in $pf"* ]]
}

@test "vault-doctor --fix appends at the end of an existing Timeline, before the next section" {
  lu="$(iso_ago $((40*86400)))"
  mk_goal_session "C--tl-mid" "$lu" >/dev/null
  pf="$TEST_HOME/projects/C--tl-mid/memory/project.md"
  printf '# Project: mid\n\n## Timeline\n\n- 2026-01-01: older work\n\n## Notes\n\n- keep me\n' > "$pf"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  run grep -n '' "$pf"
  [[ "${lines[4]}" == "5:- 2026-01-01: older work" ]]
  [[ "${lines[5]}" == "6:- ${lu:0:10}: Teach the parser nested lists"* ]]
  [[ "${lines[7]}" == "8:## Notes" ]]
  [[ "${lines[9]}" == "10:- keep me" ]]
}

@test "vault-doctor --fix adds a Timeline section to a project.md that has none" {
  mk_goal_session "C--tl-nosec" "$(iso_ago $((40*86400)))" >/dev/null
  pf="$TEST_HOME/projects/C--tl-nosec/memory/project.md"
  printf '# Project: nosec\n\n## Brief\n\n- a fact' > "$pf"   # no final newline
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  grep -qx -- '- a fact' "$pf"
  grep -qx '## Timeline' "$pf"
  tail -n1 "$pf" | grep -q 'Teach the parser nested lists'
}

@test "vault-doctor without --fix writes no Timeline line" {
  mk_goal_session "C--tl-dry" "$(iso_ago $((40*86400)))" >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ ! -e "$TEST_HOME/projects/C--tl-dry/memory/project.md" ]
}

@test "vault-doctor --fix writes the Timeline line to the remote-keyed project.md the hooks read" {
  repo="$WORK_DIR/widget"
  git init -q "$repo"
  git -C "$repo" remote add origin https://example.com/acme/widget.git
  rd="$TEST_HOME/projects/git-example-com--acme--widget/memory"
  mkdir -p "$rd"
  printf '# Project: widget\n\n## Timeline\n\n- 2026-01-01: older work\n' > "$rd/project.md"
  mk_goal_session "C--tl-remote" "$(iso_ago $((40*86400)))" "$repo" >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  tail -n1 "$rd/project.md" | grep -q 'Teach the parser nested lists'
  [ ! -e "$TEST_HOME/projects/C--tl-remote/memory/project.md" ]
}

# --- a session whose project folder is gone ---

mk_cwd_session() {  # $1 = slug, $2 = cwd, $3 = status
  local d="$TEST_HOME/projects/$1/memory"
  mkdir -p "$d"
  printf -- '---\nlast_updated: %s\ncwd: %s\nstatus: %s\n---\n# Goal\nx\n' "$(iso_ago 3600)" "$2" "$3" > "$d/SESSION.md"
}

@test "vault-doctor reports a session whose project folder is not there, closed or not" {
  mk_cwd_session "C--gone-active" "$WORK_DIR/removed-worktree" active
  mk_cwd_session "C--gone-closed" "$WORK_DIR/deleted-project" done
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [ "$status" -eq 0 ]
  [[ "$output" == *"C--gone-active: project folder not found"* ]]
  [[ "$output" == *"C--gone-closed: project folder not found"* ]]
  # reported, never removed: --fix leaves both files as they are
  grep -q 'removed-worktree' "$TEST_HOME/projects/C--gone-active/memory/SESSION.md"
  ! ls "$TEST_HOME/projects/C--gone-active/memory"/SESSION.md.bak-* >/dev/null 2>&1
}

@test "vault-doctor is quiet about a project folder that exists or a cwd it cannot check" {
  mk_cwd_session "C--here" "$WORK_DIR" active
  mk_cwd_session "C--unknown" "(unknown)" active
  mk_cwd_session "C--relative" "some/relative/path" active
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *"project folder not found"* ]]
}

@test "vault-doctor fails on a dead link in the repo CLAUDE.md doc index" {
  mkdir -p "$WORK_DIR/.claude-docs"
  printf -- '---\ndescription: g\n---\n# Gotchas\n' > "$WORK_DIR/.claude-docs/gotchas.md"
  printf '# Repo\n\n| Task | Read |\n|---|---|\n| a | [g](.claude-docs/gotchas.md) |\n| b | [x](.claude-docs/architecture.md) |\n' \
    > "$WORK_DIR/CLAUDE.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"CLAUDE.md: broken link"*"architecture.md"* ]]
  [[ "$output" != *"gotchas.md (target file missing)"* ]]
}

@test "vault-doctor passes when every CLAUDE.md doc-index link resolves" {
  mkdir -p "$WORK_DIR/.claude-docs"
  printf -- '---\ndescription: g\n---\n# Gotchas\n' > "$WORK_DIR/.claude-docs/gotchas.md"
  printf '# Repo\n\n[g](.claude-docs/gotchas.md) and [site](https://example.invalid/x.md)\n' > "$WORK_DIR/CLAUDE.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"All relative links resolve"* ]]
}

# --- citations (src: path#symbol @ sha) ---

# A git repo in WORK_DIR with src/a.sh committed; prints the commit's short sha.
make_repo_with_code() {
  git init -q . 2>/dev/null
  mkdir -p src .claude-docs
  printf 'retry_window() { echo 250; }\n' > src/a.sh
  git add src/a.sh
  git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "add a.sh"
  git rev-parse --short HEAD
}

touch_code() {  # $1 = how many more commits change src/a.sh
  local i
  for i in $(seq 1 "$1"); do
    printf '# change %s\n' "$i" >> src/a.sh
    git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -am "change $i"
  done
}

gotcha_with() {  # $1 = the src: line
  printf -- '---\ndescription: g\n---\n# Gotchas\n\n## Retry window\nconfidence: verified\n%s\n\nThe window is 250 ms.\n' "$1" \
    > .claude-docs/gotchas.md
}

@test "citation: existing file + symbol at a recent commit is current" {
  sha="$(make_repo_with_code)"
  gotcha_with "src: src/a.sh#retry_window @ $sha"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Citations: 1 checked, all current"* ]]
}

@test "citation: a cited file that is gone is flagged" {
  sha="$(make_repo_with_code)"
  gotcha_with "src: src/removed.sh#thing @ $sha"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"cited file is gone"*"src/removed.sh"* ]]
  [[ "$output" == *"1 of 1 need re-verification"* ]]
}

@test "citation: a cited symbol that is no longer in the file is flagged" {
  sha="$(make_repo_with_code)"
  gotcha_with "src: src/a.sh#old_function_name @ $sha"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"cited symbol 'old_function_name' is no longer in src/a.sh"* ]]
}

@test "citation: file changed in N commits since the cited one is flagged" {
  sha="$(make_repo_with_code)"
  touch_code 3
  gotcha_with "src: src/a.sh#retry_window @ $sha"
  run env CLAUDE_HOME="$TEST_HOME" VAULT_CITE_COMMITS=3 bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"src/a.sh changed in 3 commits since $sha"* ]]
  # Below the threshold it is still current.
  run env CLAUDE_HOME="$TEST_HOME" VAULT_CITE_COMMITS=4 bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"Citations: 1 checked, all current"* ]]
}

@test "citation: several per line, backticks tolerated, file-only form accepted" {
  sha="$(make_repo_with_code)"
  gotcha_with "src: \`src/a.sh#retry_window\` @ $sha, src/a.sh"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"Citations: 2 checked, all current"* ]]
}

@test "citation: an unknown commit is flagged" {
  make_repo_with_code >/dev/null
  gotcha_with "src: src/a.sh @ deadbee"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"cited commit deadbee is not in this repository"* ]]
}

@test "citation: src: lines inside a fenced code block are examples, not citations" {
  make_repo_with_code >/dev/null
  printf -- '---\ndescription: g\n---\n# Format\n\n```\nsrc: no/such/file.sh#x @ abc1234\n```\n' > .claude-docs/gotchas.md
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *"cited file is gone"* ]]
  [[ "$output" != *"Citations:"* ]]
}

# --- L1a diet ---

@test "diet: an over-long CLAUDE.md is flagged" {
  mkdir -p .claude-docs
  printf -- '---\ndescription: g\n---\n# G\n' > .claude-docs/gotchas.md
  { printf '# Repo\n'; seq 1 250 | sed 's/^/- rule /'; } > CLAUDE.md
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CLAUDE.md is 251 lines"* ]]
}

@test "diet: README prose copied into CLAUDE.md is flagged" {
  mkdir -p .claude-docs
  printf -- '---\ndescription: g\n---\n# G\n' > .claude-docs/gotchas.md
  for i in 1 2 3 4 5 6; do
    printf 'This is overview sentence number %s and it is comfortably longer than sixty characters.\n' "$i"
  done > README.md
  { printf '# Repo\n'; cat README.md; } > CLAUDE.md
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"CLAUDE.md repeats 6 long lines of README.md"* ]]
}

@test "diet: a thin CLAUDE.md raises nothing" {
  mkdir -p .claude-docs
  printf -- '---\ndescription: g\n---\n# G\n' > .claude-docs/gotchas.md
  printf '# Repo\n- run make test\n' > CLAUDE.md
  printf '# Project\nA completely different and reasonably long sentence about the project lives in here.\n' > README.md
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" != *"CLAUDE.md is"* ]]
  [[ "$output" != *"CLAUDE.md repeats"* ]]
}

@test "vault-doctor warns on oversize SESSION.md" {
  mk_session "C--big" "$(iso_ago 3600)" 9000 >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"SESSION.md"*"prune"* ]]
}

# --- project.md: the Brief (v6.25.0) ---

@test "vault-doctor flags a Brief over the cap and a large project.md with no Brief" {
  mkdir -p "$TEST_HOME/projects/C--dev-fat/memory" "$TEST_HOME/projects/C--dev-plain/memory" \
           "$TEST_HOME/projects/C--dev-good/memory"
  { printf '## Brief\n'; for i in $(seq 1 80); do printf 'line %03d of a brief that is much too long for a start load\n' "$i"; done; } \
    > "$TEST_HOME/projects/C--dev-fat/memory/project.md"
  { printf '# Notes\n'; for i in $(seq 1 200); do printf 'a long line of project notes number %03d, padding padding\n' "$i"; done; } \
    > "$TEST_HOME/projects/C--dev-plain/memory/project.md"
  printf '## Brief\nshort and useful\n## Rest\nx\n' > "$TEST_HOME/projects/C--dev-good/memory/project.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"C--dev-fat: Brief is"*"(cap 3000)"* ]]
  [[ "$output" == *"C--dev-plain: project.md"*"with no Brief section"* ]]
  [[ "$output" != *"C--dev-good:"* ]]
}

@test "vault-doctor is quiet about project notes that are in order" {
  mkdir -p "$TEST_HOME/projects/C--dev-good/memory"
  printf '## Brief\nshort and useful\n' > "$TEST_HOME/projects/C--dev-good/memory/project.md"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"1 project.md file(s): Brief sections within the cap"* ]]
  [[ "$output" == *"none missing"* ]]
  [[ "$output" == *"No secrets found"* ]]
}

@test "vault-doctor measures a Brief in characters: Cyrillic under the cap is not flagged" {
  mkdir -p "$TEST_HOME/projects/C--dev-cyr/memory" "$TEST_HOME/projects/C--dev-cyrfat/memory"
  { printf '## Brief\n'; for i in $(seq 100 164); do printf 'строка номер %s: что нужно знать сразу\n' "$i"; done; } \
    > "$TEST_HOME/projects/C--dev-cyr/memory/project.md"
  { printf '## Brief\n'; for i in $(seq 100 179); do printf 'строка номер %s: что нужно знать сразу\n' "$i"; done; } \
    > "$TEST_HOME/projects/C--dev-cyrfat/memory/project.md"
  [ "$(wc -c < "$TEST_HOME/projects/C--dev-cyr/memory/project.md")" -gt 4000 ]
  run env LC_ALL=C CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" != *"C--dev-cyr: Brief is"* ]]
  [[ "$output" == *"C--dev-cyrfat: Brief is 3199 chars (cap 3000)"* ]]
}

# --- transcript exports: the cap and the window are per file (v6.25.2) ---

mk_export() {  # $1=slug  $2=name  $3=bytes
  local d="$TEST_HOME/projects/$1/memory/raw/transcripts"
  mkdir -p "$d"
  head -c "$3" /dev/zero | tr '\0' 'y' > "$d/$2.md"
  printf '%s' "$d/$2.md"
}

@test "vault-doctor: several exports under the per-file cap are not flagged, whatever their sum" {
  mk_export "C--dev-tx" s1 250000 >/dev/null
  mk_export "C--dev-tx" s2 250000 >/dev/null
  mk_export "C--dev-tx" s3 250000 >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *"C--dev-tx:"*"cap"* ]]
  [[ "$output" == *"1 project(s) with transcripts, 750000B total"* ]]
}

@test "vault-doctor flags one export over the per-file cap" {
  mk_export "C--dev-tx" s1 250000 >/dev/null
  mk_export "C--dev-tx" big 330000 >/dev/null
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"C--dev-tx: 1 transcript export(s) over the 300000B per-file cap"* ]]
}

@test "vault-doctor flags exports past the window and removes them only under --fix" {
  old=$(mk_export "C--dev-tx" old 1000)
  fresh=$(mk_export "C--dev-tx" fresh 1000)
  touch -d "2020-01-01" "$old" 2>/dev/null || touch -t 202001010000 "$old"
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh"
  [[ "$output" == *"C--dev-tx: 1 transcript export(s) past the 30d window"* ]]
  [ -f "$old" ]
  run env CLAUDE_HOME="$TEST_HOME" bash "$REPO_ROOT/bin/vault-doctor.sh" --fix
  [[ "$output" == *"C--dev-tx: removed 1 transcript export(s) past the 30d window"* ]]
  [ ! -e "$old" ]
  [ -f "$fresh" ]
}
