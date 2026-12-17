# Ideas for future improvement

Backlog of enhancement ideas. Each entry has: priority (H/M/L), effort (S/M/L), and a brief rationale. Ordered by priority × effort (high-value / low-effort first).

---

## Already shipped (v1.x)

- [x] Privacy redaction via `<private>` tags (SessionStart hook strips in-place)
- [x] CWD mismatch detection in SESSION.md frontmatter (prevents cross-project context bleed)
- [x] SESSION.md compression protocol (PreCompact instructs caveman-style prose writing)
- [x] SESSION compression on/off toggle (`CLAUDE_SESSION_COMPRESS` env var + `~/.claude/.session-compress-disabled` flag file)
- [x] Fix hardcoded user paths in hooks and commands (all `/c/Users/greev/` → `$CLAUDE_HOME` / `~/.claude/`)
- [x] PostToolUse selective auto-capture (git commit, CLAUDE.md, .claude-docs/ writes)
- [x] SESSION.md `cwd:` auto-inject — hook injects canonical cwd into context as ready-to-paste value
- [x] BSD `date -j` fallback for macOS (staleness check now portable)
- [x] CRLF guard before privacy redaction (`tr -d '\r'` + sed in single portable pass)
- [x] `bin/doctor.sh` post-install health check (hooks, settings.json, IDENTITY.md, SESSION.md, optional tools)
- [x] Pre-flight validation in `install.sh` (JSON validity, hook syntax, executable bits)
- [x] `set -euo pipefail` + ERR traps in all hooks (strict mode; fallback JSON on error; never blocks session start)
- [x] Robust JSON parsing in `post-tool-use.sh` — `jq` fallback added; `\x01` separator (bash-safe); python3 `-c` fix (heredoc conflict); `doctor.sh` section 6 reports active parser
- [x] Slug `_` → `-` normalization in all slug computations (matches Claude Code's actual slug formula)
- [x] `.claude-private` glob exclusion in session-start hook (patterns injected into additionalContext; model skips matching paths for all memory/capture)
- [x] Obsidian `dataview` frontmatter for SESSION files (`status: active` in template; distillation sets `status: done`)
- [x] Validate JSON output of `session-start.sh` (python3 → node fallback; broken JSON uses safe error fallback instead of silent failure)
- [x] Atomic qmd marker write (`mkdir` lock prevents parallel SessionStart hooks from both triggering qmd update; marker written before spawn)
- [x] Programmatic `settings.json` merge (`bin/merge-settings.sh`; python3 → node → jq; `install.sh` calls it automatically when hooks missing)
- [x] DRY slug helper (`bin/lib/slug.sh`; sourced by session-start, post-tool-use, doctor — single source of truth for slug formula)
- [x] `${APPDATA:-}` / `${USERPROFILE:-}` guards in all `_add_path` calls (safe under `set -u` on macOS/Linux where these vars are unset)
- [x] `grep -F` for ctags symbol lookup in `bin/codemap.sh` (fixed-string prevents dots/stars in symbol names from being treated as regex)
- [x] One-step updater (`bin/update.sh`; reads `~/.claude/.memory-source`; `git pull` + re-install); version tracking (`.memory-version` + `.memory-source` written by `install.sh`); `doctor.sh` section 0 shows installed version
- [x] Sharp SESSION.md write triggers in protocol (replaced vague "meaningful action" with explicit criteria per section: Decisions / State / File map / gotchas.md; added quick test: "would future agent decide worse without this?")
- [x] `/onboard` slash command + `bin/onboard-report.sh` (bootstrap memory for existing projects: stack detection, git log, hot files, FIXME/HACK grep → creates CLAUDE.md + .claude-docs/ scaffold; does not commit)
- [x] Windows-specific section in INSTALL.md (space-in-username, backslash paths, PATH precedence, MSYS2/Cygwin coexistence, qmd PATH setup)
- [x] Harden `migrate.sh` HTML-comment regex (allow leading whitespace before `<!--`; don't require closing `-->`; pattern stored in variable to avoid bash `<` parse error)
- [x] `/onboard` full-capture on first run (`bin/onboard-report.sh`: removed docs/ regex filter + 3-file cap; README/docs/stack files read with `cat` not `head` — maximal one-time capture, later sessions run from memory)
- [x] Fix false "settings.json invalid JSON" on Windows (`install.sh` + `doctor.sh`: pipe file via `cat` to node/python stdin — Windows-native interpreters can't resolve MSYS `/c/...` path args; see gotchas.md)
- [x] Fix Windows Store `python3` alias stub breaking every JSON parser (v6.17.1): `command -v` passed the non-running stub → validation/auto-capture silently dead → SessionStart fell back to minimal context every session. New `_cmd_runs`/`_json_parser` exec-probe helpers in `validate-json.sh`; all call sites routed through them; see gotchas.md
- [x] Fix `mcp-recall.mjs` `search_memory` "qmd not found" on Windows (v6.17.1): Node `execFile("qmd")` can't spawn the npm sh/`.cmd` shim (no PATHEXT; `.cmd` needs shell). `resolveQmd()` runs qmd's JS entry with `process.execPath` — no shell, safe argv; `QMD_BIN` override + `qmd.exe` fallback; see gotchas.md
- [x] `/onboard` enrichment from Understand-Anything concepts: architecture-layer classification (API/Service/Data/UI/Utility) + dependency-ordered guided tour (reading order) + self-review validation step (`commands/onboard.md`); symbol outline via existing `codemap.sh outline` fed into `onboard-report.sh` (graceful degrade)
- [x] `/onboard` evolutionary update (incremental re-onboard, no data loss): `.claude-docs/.onboard-rev` marker + delta-aware report (commits / changed files / stale-doc hints since last onboard) → UPDATE mode patches existing docs surgically instead of overwriting; preserves hand-edits
- [x] Fix `onboard-report.sh` printf leading-dash crash (`printf -- '- %s\n'` at lines 145+179; under `set -e` aborted sections 4/6–10 on any repo with `.gitignore`; gotcha documented)
- [x] Fix `codemap.sh def`/`callees` dead lookup — `grep -F "^sym\t"` made `^` literal (matched nothing); replaced with awk exact first-field compare; `callers` rg pattern now escapes regex metachars; `.sh` added to staleness check
- [x] Multiline `<private>` stripping — perl `-0pe 's/<private>.*?<\/private>//gs'` (old single-line sed missed blocks spanning lines = privacy leak); sed fallback + trace warning when perl absent
- [x] install.sh completeness: `bin/memstat.sh` (was missing → `/memstat` broken on fresh install), `commands/migrate-legacy-memory.md`, `bin/lib/paths.sh`, `templates/` → `~/.claude/templates/` (CLAUDE.md refs fixed from phantom `~/.claude/dist/...`)
- [x] post-tool-use.sh precedence fix — `A && B || C` matched any tool writing `CLAUDE.md`; parenthesized
- [x] Stale qmd lock cleanup — crash between mkdir/rmdir would silently disable qmd refresh forever; locks >10 min now removed at SessionStart
- [x] DRY `_add_path` → `bin/lib/paths.sh` (was duplicated in session-start.sh + memstat.sh)
- [x] bats-core test suite (`tests/`: 29 cases — session-start staleness/CWD/privacy-multiline/compression/JSON-validity, post-tool-use capture patterns, onboard-report printf regression, install.sh completeness sanity) + GitHub Actions CI (ubuntu + windows Git Bash, `bash -n` + `bats tests/`)
- [x] Hook detection by command, not event name (`install.sh`: foreign tools' hooks on same events no longer cause silently-skipped registration); `update.sh --dry-run` no longer pulls (fetch + preview only); jq validator in merge-settings; INSTALL.md update-flow section (v6.15.1)
- [x] Protocol slimming + double-load dedup: `PROTOCOL.md` slim core → `~/.claude/CLAUDE.md`; fat sections → `templates/protocol/{workflows,knowledge-store,obsidian}.md` on demand; repo CLAUDE.md now thin dev entry (v6.16.0)
- [x] Verbatim transcript export: `bin/transcript-export.sh`, SessionStart-wired, incremental + rolling 30d + `<private>`-stripped + `.claude-private`-aware; `/recall` now searches past conversations (v6.16.0)
- [x] MCP wrapper for `/recall`: `bin/mcp-recall.mjs` — zero-dep stdio server, `search_memory` + `get_identity` for subagents/headless (v6.16.0)
- [x] Fact lifecycle: `confidence: verified|inferred` + SUPERSEDE + dated `## History` in gotchas/decisions; protocol rule 7 + templates + onboard (v6.16.0)
- [x] Distillation timeline line in project.md (`## Timeline`, one line per wrapped task) (v6.16.0)
- [x] shellcheck in CI (ubuntu, `-S warning`, all scripts) + cleanup; found & fixed dead `migrate.sh` Pass B (`local` at top level under `set -e`) (v6.16.0)
- [x] `bin/vault-doctor.sh` — memory content health (IDENTITY >25 lines, SESSION oversize/stale, transcript retention, `.claude-docs` missing frontmatter/orphans/broken links); `--fix` wipes stale sessions (absorbs the SESSION-cleanup-cron idea) (v6.17.0)
- [x] `bin/gen-index.sh` — regenerate `.claude-docs/index.md` from `description:` frontmatter, AUTO-INDEX markers + preserved MANUAL block; `--check` CI guard; every doc gained a `description:` (v6.17.0)
- [x] `bin/uninstall.sh` + INSTALL.md Uninstall section — strips only our hooks (foreign hooks/keys preserved), never touches IDENTITY.md/projects/ (v6.17.0)
- [x] `bin/lib/validate-json.sh` — shared python3→node→jq validator; refactored all 4 copy-paste call sites (install/doctor/merge-settings/session-start) (v6.17.0)
- [x] `doctor.sh`: duplicate hook registration check + CRLF check on installed scripts + dynamic self-test (runs installed session-start/post-tool-use in throwaway home) (v6.17.0)
- [x] `session-start.sh`: SESSION.md size warning (>4KB) + version-drift nudge (weekly debounce, `sort -V` forward-only) + strong `last_updated`-required imperative + hook-trace.log rotation (daily, last 2000 lines) (v6.17.0)
- [x] `/session-end` slash command — distil to permanent layers + `## Timeline` line + wipe SESSION.md (enforces the distillation-timeline convention) (v6.17.0)
- [x] `/onboard-memory` business-flow section — app projects trace 1–3 domain processes end-to-end; skipped for libs/CLIs (v6.17.0)
- [x] Indexer-frontmatter bug class closed by audit — only session-start/doctor read scalars (both tolerant); migrate (line-1 HTML) + memstat (no memory reads) provably unaffected; canonical answer in gotchas.md + flat/nested test matrix (v6.17.0)
- [x] `.githooks/pre-commit` (opt-in) — runs bats + nudges on missing CHANGELOG; documented in dev-workflow.md (v6.17.0)
- [x] bats coverage: `codemap.bats` (skips w/o ctags/rg), `doctor.bats`, `migrate.bats` (caught a real still-live Pass B regex bug), `gen-index.bats`, `vault-doctor.bats` — 29 → 76 cases (v6.17.0)
- [x] **Fixed (found by new tests):** `migrate.sh` Pass B regex used `\<!--` — in ERE `\<` is a word-boundary anchor, never matched the literal `<!--`; Pass B was still dead after the v6.16.0 `local` fix. Now literal `<` (v6.17.0)
- [x] Release hygiene: backfilled annotated git tags `v6.3.0`–`v6.17.1` (was only through v6.2.4) + README release/CI badges (v6.18.1)
- [x] Extend SESSION compression rule to `project.md` (L1-fallback, incl. `## Timeline`) — both hooks' compress wording, PROTOCOL.md rule 4, README, fallback template; `tests/pre-compact.bats` added (first PreCompact coverage), `session-start.bats` asserts unique `agent-only memory prose` phrase; flag names/label prefix unchanged (v6.18.0)
- [x] Project directory resolver — slug from hook-stdin `transcript_path` → corrected formula (every non-alphanumeric → `-`) → legacy-formula directory; hook injects absolute SESSION.md/project.md paths, model never derives a slug; `doctor.sh` reports twin directories (v6.19.0)
- [x] PostToolUse rework — narrow matcher + `async`, pure-bash gates before any interpreter, commit evidence from `git log -1` (sha dedupe) instead of parsing the command, `Edit`/`MultiEdit`/PowerShell/backslash paths, no duplicate capture lines (v6.19.0)
- [x] Settings migration — `merge-settings.sh` sync pass for our single-hook groups (matcher + new hook keys), exit 10 = nothing to do; `install.sh` always merges (v6.19.0)
- [x] Hook outcome journal — `bin/lib/diag.sh` → `debug/hook-diag.jsonl` (`ok`/`degraded`/`failed`), `doctor.sh` 7-day summary (v6.19.0)
- [x] Staleness exemption for closed sessions (`status: done`) in `session-start.sh` + `vault-doctor.sh` (v6.19.0)
- [x] Repo's own `.claude-docs/` tracked (architecture.md, generated index.md); `vault-doctor.sh` validates links in the repo `CLAUDE.md` (v6.19.0)
- [x] Removed `/memory auto on|off` — flag read by no hook, contradicted explicit promotion (v6.19.0)
- [x] Compaction path redesign — PreCompact writes `memory/compact-snapshot.md` (last user turns verbatim + git position) and prints plain-text summary instructions; SessionStart `source=compact` re-injects SESSION.md + snapshot within the 10,000-char cap; PROTOCOL rule 5 rewritten (v6.20.0)
- [x] `<memory-record>` frame for injected state (record of the past, not an instruction) + stripped by `transcript-export.sh` (v6.20.0)
- [x] `doctor.sh`: non-canonical memory directory without a twin (v6.20.0)
- [x] Background refresh block resurrected — `_add_path` returned 1 under `set -e`, so transcript export + `qmd update` never ran; completion stamp + `doctor`/`memstat` kick-off-vs-completion check (v6.21.0)
- [x] `bin/recall.sh` — `/recall` as a tested script: qmd or ripgrep/grep fallback (qmd optional), always searches the current repo's `.claude-docs`, `--here`, inline refresh of a stale index, `logs/recall-misses.log` (v6.21.0)
- [x] Native auto memory coexistence — `install.sh --native-memory=off`, `doctor.sh` report, INSTALL.md section (v6.21.0)
- [x] `/memory` removed (built-in name) → `/memstat --refresh`; installer retires the old installed file (v6.21.0)
- [x] Git worktrees share the main checkout's `project.md` (v6.21.0)
- [x] BSD `stat` fallback in `memstat.sh` (v6.21.0)
- [x] Citations + verify-before-use — `src: path#symbol @ sha`, `vault-doctor.sh` checks (file / symbol / commits since), protocol rule 7 (v6.22.0)
- [x] Origin gate — `origin: external` content is not promoted without the user's confirmation; an agent's own "fixed" stays `inferred` until command output shows it (v6.22.0)
- [x] Instruction diet — `vault-doctor.sh` flags an over-long `CLAUDE.md` and README prose copied into it (v6.22.0)
- [x] `# Recent turns` trimmed to ~3 first-sentence entries — verbatim text lives in the PreCompact snapshot and transcript export (v6.22.0)
- [x] Verified: qmd indexes frontmatter as text (slash-joined values are not single terms) — no change needed (v6.22.0)
- [x] Closed-book retrieval eval — `bin/memory-eval.sh`, `/memory-eval`, `.claude-docs/eval-questions.md`; this repo's own questions run in CI (v6.23.0)
- [x] `/recall --timeline` — dated `## Timeline` lines across projects, newest first (v6.23.0)
- [x] `mcp-recall.mjs` without qmd — built-in scan + current repo docs; no exit while a call is pending (v6.23.0)
- [x] `memory-researcher` subagent template — opt-in, read-only, runs `recall.sh`, returns a digest (v6.23.0)
- [x] Fixed: `grep -i -F` aborts under Git for Windows (grep 3.0) — plain-grep recall path was dead on Git Bash (v6.23.0)
- [x] Observed one live manual compaction end to end — snapshot, summary instructions honoured, `source=compact` re-injection after the summary (v6.23.2, docs)
- [x] Hand-back after an *idle* compaction — the snapshot names its session; SessionStart hands the record back on that session's next `resume`, once per compaction; `doctor.sh` counts how every compaction ended (v6.24.0)
- [x] Fixed: the snapshot's HEAD subject was cut by bytes (`cut -c`) — a Cyrillic subject broke the hand-back JSON; an invalid snapshot no longer drops SESSION.md (v6.24.2)
- [x] A bounded start: SessionStart inlines the `## Brief` of `project.md` (3,000-char cap) and the last Timeline lines instead of having the whole file read; `vault-doctor.sh` flags a Brief over the cap and a large file without one (v6.25.0)
- [x] Record stamp `rev: <sha>[+] branch: <name> session: <id>` handed over by SessionStart, put on auto-captured lines by PostToolUse, asked for on every `# Decisions` line (v6.25.0)
- [x] `[user YYYY-MM-DD]` lines: a sidecar records them; SessionStart, `vault-doctor.sh` and `bin/user-lines.sh` report one that is gone or reworded (v6.25.0)
- [x] A session that has written nothing to SESSION.md is told so once, on its third request (UserPromptSubmit hook), and PreCompact tells its summary that it is the only record (v6.25.0)
- [x] `CLAUDE_MEMORY_SCOPE` / `CLAUDE_MEMORY_IDENTITY`: a session limited to some projects, or run without the profile — `recall.sh`, `mcp-recall.mjs`, SessionStart (v6.25.0)
- [x] Task folder in the repository: `.claude-memory` names it, SessionStart resolves it from the branch name; plan and decisions there, working state in SESSION.md (v6.25.0)
- [x] `project.md` keyed by the git remote — one file for every clone, worktree and subdirectory; `bin/rekey.sh` moves existing notes and carries them over a remote change (v6.25.0)
- [x] Secret scanner (`bin/secret-scan.sh`) and a PreToolUse write guard for memory files — Write, Edit, MultiEdit, Bash and PowerShell; fails closed without a JSON parser (v6.25.0)
- [x] Protocol rule: prose that reaches a file through a shell command goes on stdin from a quoted heredoc (v6.25.0)
- [x] Start-load sizes in characters, not bytes: `_char_len` for the Brief cap, the inlined SESSION.md and the context cap; `vault-doctor.sh` measures the same way (v6.25.1)
- [x] Timeline lines for the start load: `# Timeline` as well as `## Timeline`, the five latest by date wherever they sit in the file (v6.25.1)
- [x] Transcript export on its own per-project marker (it shared the machine-wide 6h qmd marker, so most projects were never exported); a session over the cap keeps its end (v6.25.2)
- [x] `vault-doctor.sh` checks transcript exports per file — the cap and the retention window — and `--fix` removes exports past the window (v6.25.2)
- [x] The transcript window is measured from a session's last entry, not from the date of its file (v6.25.3)
- [x] A hook with a library missing leaves through its fallback instead of exit 1 with no output (v6.25.4)
- [x] `vault-doctor.sh` reports a session whose project folder is not there — memory nothing loads any more (v6.25.4)
- [x] A closed session keeps the open questions that outlive its task, under `# Carried over` (v6.26.0)
- [x] The transcript export writes a completion stamp, and `doctor.sh` flags a project whose export was kicked off and did not finish (v6.26.0)

---

## Backlog

After the 2026-11 review (hooks vs current Claude Code, [vectorize-io/hindsight](https://github.com/vectorize-io/hindsight), a survey of 2026 agent-memory work) and releases v6.19.0–v6.24.0, nothing here is waiting for "someone to get to it". Each remaining idea is either open with the thing that blocks it, or parked / rejected with the reason.

### Open — blocked on something outside the code

#### L/S — Watch the background refresh across platforms

**What:** after a few days on v6.21.0+, check `doctor.sh` → *Index refresh* on macOS and Linux.

**Blocked on:** whether Claude Code lets a hook's detached child outlive the hook on every platform is not documented. Verified on Windows Git Bash only. If a platform kills it, the doctor will say "kicked but none has ever completed" — then move the refresh to an `async` hook or run it inline in `recall.sh` only (which already self-heals).

#### L/S — PostCompact: keep the compact summary

**What:** a PostCompact hook whose input carries `compact_summary`; save it next to SESSION.md.

**Blocked on:** the hooks docs give no version for the event and are silent on how an older Claude Code treats an unknown event name in `settings.json`. The transcript already holds the summary. Ship behind a version check, or once the minimum supported Claude Code version is known to have the event.

#### M/S — `vault-doctor --fix`: leave a Timeline line before wiping

**What:** before `--fix` resets a stale SESSION.md to the template, append `- <date>: <Goal> — <State → next> (closed stale Nd)` to `## Timeline` in that project's `project.md`, creating the file or section if it is missing.

**Why:** today the wipe leaves only a `.bak` copy, which `/recall --timeline` never sees. The last goal and the planned next step drop out of the dated work log. In a 2026-12-01 housekeeping pass these lines were written by hand for four sessions before running `--fix`.

**Blocked on:** nothing. Ready for the next release.

#### M/M — Oversized SESSION.md: a guided prune instead of a bare warning

**What:** `vault-doctor.sh` only says "prune" for a SESSION.md over 8 KB. Add a helper (or a `/session-end --prune` mode) that backs the file up, keeps the current task's state in SESSION.md, and moves the rest **verbatim** to `memory/session-overflow-<date>.md`. That file stays searchable through `/recall` and is never re-injected. A line-coverage check (every line of the backup appears in one of the two files) makes the move provably lossless.

**Why:** a long-running project's SESSION.md reached 356 KB. It accumulates finished sub-tasks, and all of it gets re-read on every compaction. Done by hand on 2026-12-01 for four projects (356/49/39/17 KB → 4–7 KB, 0 lines lost).

**Blocked on:** deciding what counts as "current" needs a model. The script can do the backup, the split and the coverage check; the model chooses which lines stay.

#### L/S — shellcheck in the local loop

shellcheck is CI-only, so a lint warning costs a push and a red run: twice now it was `SC2154` on a variable set by a sourced library, and each time the tests never ran on that job. `.githooks/pre-commit` could run it when it is on PATH and say plainly when it is not, and INSTALL.md could name the one-line install per platform. Blocked on nothing but a decision whether a dev dependency is worth documenting for a repo whose users need none.

#### M/S — The write guard asks before a line the user asked to keep is removed

**What:** a line that ends in `[user YYYY-MM-DD]` is watched after the fact: the sidecar comparison reports one that disappeared. The PreToolUse guard could ask at the edit instead — an `Edit` / `MultiEdit` whose replaced text touches such a line and whose new text no longer holds it, a `Write` whose content lacks it — with `permissionDecision: "ask"`. The same for a shell command that overwrites `project.md` or `IDENTITY.md` (a single `>`, `tee` without `-a`, `Set-Content`, `Out-File`, `sed -i`); an append (`>>`, `Add-Content`, `tee -a`) passes, and `>&` is not a write to the file.
**Why:** the report comes when the line is already gone and has to be restored from a backup or from memory. A package built on 6.25.0 moved this check in front of the edit, and a review of it found the shell-command case.
**How:** the guard already reads the target path and, with a JSON parser, the new text; it needs the current file's marked lines and the replaced text. No parser → keep today's behaviour (report after the fact). Tests: an edit that drops the line asks, one that keeps it passes, an append command passes, an overwrite asks.

#### M/S — Passwords the secret patterns do not see

**What:** `assigned-secret` wants 20 or more characters from letters, digits and `+_=-` after the keyword, so a database password of ten characters with a `!` or `#` in it passes — checked: a made-up value after `PGPASSWORD=` is not flagged. Add a `password` kind: after `password`, `passwd` or a name that ends in `_pwd`, eight or more characters, special characters included; a value that starts with `$`, `%`, `<` or `{` is a reference to a variable, not a password. Also worth a look in the same pass: the newer GitLab token prefixes, and `LC_ALL=C grep -a` so the scan does not depend on the locale or stop at a stray byte.
**Why:** the guard promises that a secret nobody marked does not reach a memory file; short passwords are the commonest kind in notes about a stand or a database.
**How:** one more pattern in `bin/lib/secret-patterns.sh`, decided in bash like the existing kind; every new or loosened pattern gets a test for a made-up hit and one for a look-alike that must pass (a variable reference such as `${NAME}`, a word with no digit, a call like `Field(min_length=8)`, a path). One trap, met in the package that has this kind: the keyword is matched without regard to case, the filter "the value looks like a variable name" must not be — with `nocasematch` still on, a mixed-case password is taken for a name and passes. `_secret_scan_stream` switches it off before the filter today; the new kind must sit after that line, with a test on a mixed-case made-up value.

#### L/S — The write guard refuses a command that only reads a memory file

**What:** for `Bash` / `PowerShell` the guard scans the whole event as soon as a memory file is named anywhere in it. Checked: a command that counts lines in `SESSION.md` and, further on, echoes a token-shaped string to something else is refused. Scan only when the command writes to such a path — a redirect, `tee`, `Set-Content` / `Add-Content` / `Out-File`, `sed -i`.
**Why:** a refusal with no write behind it teaches people to switch the guard off. This narrows what the parked item "The write guard sees the command, not what the command does" describes; it does not solve it.
**How:** one `grep -E` for "a write operator followed by a memory path" before the scan; reading and searching pass untouched.

#### L/S — The write guard lets a `Write` through when its path carries a `\uXXXX` escape

**What:** `_json_path_field` returns nothing for a path with a `\uXXXX` escape (it cannot decode one in bash), and the guard reads "no path" as "not a memory file" and leaves. Checked: the same `Write` of a token-shaped string is refused with the folder name in plain letters or in raw non-Latin letters, and passes when one letter of the folder name is written as an escape.
**Why:** Claude Code sends non-Latin paths as raw UTF-8 today, so this has not been seen in real use; but the guard fails open on an input it could not read, where failing closed costs nothing — the first gate has already found a memory file name in the event.
**How:** an empty path for `Write` / `Edit` / `MultiEdit` goes on to the scan instead of `exit 0`. One test with an escaped path.

#### L/S — a fresh transcript export waits for the index; `.claude-private` is read from the current directory

**What:** since v6.25.2 a project is exported at most every 15 minutes, but `qmd update` still runs once in 6 hours for the machine, so with qmd installed a new export can be invisible to `/recall` for that long (the ripgrep path sees it at once). Separately, `transcript-export.sh <slug>` decides privacy by `.claude-private` in `$PWD`: run by hand from another directory, it exports a project that opted out.
**Why:** the first is a delay, not a loss, and running `qmd update` after every export would undo the debounce that keeps a node process from starting at each session start; the second needs a hand-typed command with a foreign slug — the hook always runs it from the project's own directory.
**How:** let the export report whether it wrote anything and run `qmd update` only then; resolve the project root from the `cwd:` of that project's SESSION.md when a slug is given.

#### L/S — `cut -c` left in display paths; recall test assumes `rg` outside `/usr/bin`

**What:** `bin/memstat.sh` (`cut -c1-58`) and `bin/recall.sh` (`cut -c1-240`) still truncate by bytes, and so do two `awk` cuts in `hooks/session-start.sh` under the hook's byte locale (a Timeline line at 240, the snapshot budget of 2,200 — Cyrillic gets half of each; `iconv -c` then drops the split letter, so the JSON stays valid); `tests/recall.bats` "works when ripgrep is absent" fails on a machine where `rg` lives in `/usr/bin` (taking that directory off PATH removes `bash` too).
**Why:** the cuts only garble the last letter of a line shown to a person — nothing validates that output — so they are cosmetic; the test failure is an environment artefact, not a product bug, but it makes `bats tests/` red locally.
**How:** truncate with `awk` under a UTF-8 locale or in the interpreter that already reads the text; in the test, shadow `rg` with a PATH-first stub that exits 127 instead of removing its directory.

### Parked — sound idea, not worth its cost today

#### L/L — One journal per task instead of one SESSION.md

v8 replaces `SESSION.md` with an append-only journal per task, written only through a client, plus a list of closed tasks with a one-line result and a `checkpoint` record for a task too long to close. It solves real problems: parallel tasks overwriting one `# State`, finished work piling up in the file, an agent that sees no trace of a closed task and says nothing was done. The cost is a new L2 format, a client that owns it and a migration for every project. Most of the gain comes cheaper from three entries above (the task folder in the repository, the bounded start, the *Oversized SESSION.md* prune) plus the `## Timeline` that already lists closed tasks. Revisit if, with those in place, sessions still lose parallel work.

#### L/M — Ship as a Claude Code plugin

A plugin can carry hooks (`hooks/hooks.json`, `${CLAUDE_PLUGIN_ROOT}`), namespaced commands and agents — but **not** an always-loaded `CLAUDE.md`, which is the protocol itself; it would have to arrive through SessionStart `additionalContext`, capped at 10,000 characters, on every session. Every script also assumes `~/.claude/bin`. That is a second install path to keep correct on three platforms for the sake of a nicer first install. Revisit if plugins gain a way to contribute instructions.

#### L/M — `merge-settings.sh` jq-only path: no sync pass

On a machine with jq but neither python3 nor node, an upgrade keeps an old PostToolUse matcher and cannot add our hook to an event another tool already occupies. Rare configuration; the in-script gates keep the old matcher cheap. Port the dedup + sync logic to jq if a real report comes in.

#### L/S — The write guard sees the command, not what the command does

The PreToolUse guard reads the text of a Bash / PowerShell command and the content of a `Write` / `Edit`. A value that only exists at run time — read from an environment variable, a file or another command's output and redirected into a memory file — never appears in that text, so it passes. So does a write made by a tool the matcher does not list (a notebook edit, a file tool of an MCP server). Closing the first needs a check *after* the write (PostToolUse scanning the changed memory file and saying so); closing the second needs the matcher widened per tool. `vault-doctor.sh` already catches both after the fact. Worth doing if a real leak shows up in a doctor run. Cheap part that needs no code: say in INSTALL.md what a guard that reads the command text does not see — a `cd` followed by a relative path, a path held in a variable, a write made by `python` or `perl -i`, `truncate`, `cp` / `mv` over the file — so nobody takes it for protection against intent.

#### L/S — Move path-keyed notes to the remote key without being asked

v6.25.0 keys *new* `project.md` files by the git remote and leaves existing path-keyed ones where they are until `rekey.sh --move`. Moving them on upgrade would make every machine converge at once, but it moves the user's memory without being asked, and when two clones of one repository each hold notes it has to merge them — which is a judgement, not a rename. `vault-doctor.sh` points at the command instead.

#### L/S — `project.md` keyed by repo root when the repository has no remote

Since v6.25.0 a repository **with** a remote has one `project.md` wherever the session starts; what follows is left only for a repository without one. v6.21.0 shares `project.md` across linked worktrees. A session started in a *subdirectory* of a repo still gets its own project directory, because Claude Code keys transcripts by cwd and `SESSION.md` should stay with them. Resolving only `project.md` to the repo root is possible, but splits the two files across directories for little gain — most sessions start at the root.

#### M/L — An LLM-answered eval

`memory-eval.sh` measures retrieval: does recall return a file that holds the answer. Whether an agent then *answers correctly* needs a model run per question — non-deterministic, costs tokens, cannot gate CI. Worth doing by hand before changing the compression notation or the SESSION.md template: have a subagent that may read only the memory files answer the same questions, and compare.

### Rejected — with the reason

#### Lightweight vector search without qmd (ONNX embedder)

The motivation was that qmd's setup friction left many installs without any search. Since v6.21.0 `/recall` works with ripgrep or plain grep and qmd is optional, so the friction no longer costs recall — only hybrid search, which is an opt-in refinement. Bundling ONNX Runtime means native bindings and per-platform validation for a marginal gain. The survey also found plain filesystem search competitive with dedicated memory stores on published benchmarks.

#### Remote sync for IDENTITY.md / project.md

Out of scope for a tool whose promise is "plain files you own". Syncing account memory is a private git repository in `~/.claude/memory` (or any file-sync tool); encrypting and scheduling it is a separate product with its own failure modes.

#### Knowledge about code kept out of the repository (v8's `CORE.md`)

v8 moves what an agent learns about a project into personal memory and stops writing `CLAUDE.md` and `.claude-docs/`, because notes in a repository lag behind the code. Here the lag is answered differently: a fact cites the code it describes, `vault-doctor.sh` checks the citation, and the doc changes in the same commit as the code. Knowledge in personal memory is invisible to a teammate, a reviewer, CI and an agent on a fresh clone, which is the test this protocol starts from. v8's own hub contract lists shared knowledge as unsolved: with a namespace per member each agent learns the same pitfall on its own.

#### A team memory hub with a namespace per member

A shared git repository where every member's whole memory sits under their login. It gives a lead a view of what is open, at the price of publishing personal working notes with their history, no access narrower than the hub, and a search that is either an outside service or plain text over a clone. The shared part of a task already has a place the team reads and reviews (the repository, see *Point L2 at the task's folder* above), and who is working on what is the tracker's job. The earlier *Remote sync* rejection covers the one-person case.

#### Link-graph rerank for `/recall`

Needs a link-graph builder and a rerank step for stores that are, in practice, a few dozen files per project. Ranking by distinct query terms plus "curated before transcripts" already puts related docs together; no measured miss points at link structure.

#### Hindsight-style automatic memory (LLM extraction at write time, background consolidation, entity graph)

Requires a server, a database and a model call on every write, and promotes without being asked — the opposite of this project's two rules (no daemons, explicit promotion). What was worth taking from it is already in: the record-of-the-past framing, hook outcome diagnostics, commit-anchored freshness, worktree identity.

---

## Notes

### Where things stand (2026-11)

All H and M items are shipped (v6.16.0–v6.24.0). The compaction path has been observed working end to end for manual and in-use sessions (v6.23.2), and idle sessions are handed their state on resume (v6.24.0). The backlog above holds two *open* items that need a human or more platforms, two *open* ones from the 2026-12-01 housekeeping pass that are ready to build, four *parked* ones, and four *rejected* with reasons. New ideas go under **Open** with what blocks them — or straight to a release.

### 2026-12 addition

A comparison with [xchg-app/memory-3layer](https://github.com/xchg-app/memory-3layer) v8.0.5 (task journals, `CORE.md`, memory hubs; read at `923aa8e`, not run — that line and this one grew from the same v6.2.3) added nine *open* entries, one *parked* (a journal per task) and two *rejected* (knowledge kept out of the repository, a team memory hub). All nine shipped in v6.25.0 and are listed under *Already shipped*. Building them left three *parked* notes: what the write guard cannot see, why existing notes are not re-keyed on upgrade, and the subdirectory case that remains for a repository without a remote.

### Legend

- Priority (H/M/L) = user-impact × frequency of the pain point.
- Effort (S/M/L) = engineering days: S < 1d, M = 1-3d, L > 3d.
- Items tagged `H/S` are the best next moves. Start there.
- Before implementing any idea, verify it doesn't violate the core explicit-promotion philosophy: auto-capture must be scoped to high-signal events only.
