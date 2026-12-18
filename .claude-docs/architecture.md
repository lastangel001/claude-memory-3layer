---
tags: [memory/repo, architecture]
description: Layout, runtime flow of the five hooks, shared libs, state files, how install maps repo to ~/.claude
---

# Architecture — claude-memory-3layer

Pure bash (4+) plus one zero-dependency Node script. No build step, no daemon. The repo is the *source*; `install.sh` copies it into `~/.claude` (`$CLAUDE_HOME`), and everything runs from there.

## Repo → install mapping

| Repo | Installed as | Role |
|---|---|---|
| `PROTOCOL.md` | `~/.claude/CLAUDE.md` | the protocol itself — loads into every session |
| `hooks/*.sh` | `~/.claude/hooks/` | registered in `settings.json` (from `settings.snippet.json`) |
| `commands/*.md` | `~/.claude/commands/` | slash commands (prompt files, no code) |
| `bin/*.sh`, `bin/lib/*.sh`, `bin/mcp-recall.mjs` | `~/.claude/bin/` | tooling called by hooks, commands and the user |
| `templates/` | `~/.claude/templates/` | L1a/L1b scaffolds + on-demand protocol reference docs |
| `memory/IDENTITY.md` | `~/.claude/memory/IDENTITY.md` | L0 template — copied only if absent, never overwritten |

`install.sh` lists every file explicitly; `tests/install.bats` fails when a repo file is not mentioned. Adding a script means adding a `backup_and_install` line.

## Runtime flow

1. **SessionStart** (`hooks/session-start.sh`) — reads hook stdin, resolves the project directory, runs staleness / cwd-mismatch / size checks on SESSION.md, strips `<private>` blocks in place, and emits one JSON object whose `additionalContext` carries the protocol reminder plus the **absolute paths** of SESSION.md and project.md. Also kicks, in one background subshell (`set +e`, all three streams detached), `transcript-export.sh` for this project (its own marker per project, 15 minutes) and `qmd update` (one marker for the machine, 6 hours; writes `.qmd-last-refresh-done` on completion) — each only when its own window is open. An export that wrote a `*.md` newer than its kick-off marker outside the 6-hour window runs `qmd update` too (v6.30.2). `transcript-export.sh` skips a project whose root holds `.claude-private`, the root being `$PWD` or the `cwd:` of that project's SESSION.md. In a linked git worktree, `project.md` resolves to the main checkout's project directory.
2. **PreCompact** (`hooks/pre-compact.sh`) — calls `bin/compact-snapshot.sh` (last user turns verbatim + git position → `memory/compact-snapshot.md`) and prints plain-text instructions for the compaction summary. No JSON: Claude Code discards a PreCompact hook's `systemMessage`.
   After compaction SessionStart runs again with `source: compact` and inlines SESSION.md + the snapshot in a `<memory-record>` frame, within the 10,000-character hook-context cap (sheds the snapshot first, then falls back to a read instruction). A session compacted while idle gets no `compact` event; it is handed the same record on its next `source: resume`, once per compaction — the snapshot's `session:` + `generated:` against the `.compact-handed-back` stamp.
3. **PostToolUse** (`hooks/post-tool-use.sh`) — appends an `[auto]` line to SESSION.md for a new git commit or an edit of `CLAUDE.md` / `.claude-docs/*.md`, ending in the record stamp. Two pure-bash gates exit before any interpreter is spawned.
4. **UserPromptSubmit** (`hooks/user-prompt-submit.sh`) — counts a session's requests in `debug/turns/<session id>` and creates `debug/turns/<session id>.start` on the first one. On request N (default 3) it compares SESSION.md's mtime with that marker and, when the file is not newer, emits one `additionalContext` line. Pure bash.
5. **PreToolUse** (`hooks/pre-tool-use.sh`) — the write guard. Gate 1: a memory-file name anywhere in the raw event; gate 2: the tool name. A Bash / PowerShell command whose every part naming a memory file starts with a known reader and has no `>`, and that holds no heredoc, substitution or interpreter, exits here (`_reads_only`, v6.30.0). A `Write` / `Edit` path goes through `_json_path_field` (`bin/lib/slug.sh`), which decodes `\uXXXX`; a path it cannot decode is scanned, not skipped. Then `bin/lib/secret-patterns.sh` scans what the call would add. A finding is answered with `permissionDecision: deny` and exit 0. With no finding, `_user_lines_guard` (v6.28.0) checks the `[user YYYY-MM-DD]` lines of the target: Write compares `content`, Edit / MultiEdit apply the edits to the current file in python3 or node (event and file on stdin, split by NUL), a shell command is matched for an overwrite of `project.md` / `IDENTITY.md`; a line that would go is answered with `permissionDecision: ask`. Anything else is silence.

The start marker is shared: PostToolUse re-touches it after its own append when the session had been silent (an auto-captured line is not the model's write), and PreCompact reads it to tell a silent session's summary that it is the only record.

What SessionStart adds to the context since v6.25.0, each as its own note: the Brief of `project.md` in a `<memory-record kind="project-brief">` frame (`_project_brief` and `_project_timeline_latest` in `slug.sh`; every size there is in characters, `_char_len`, and every display cut too, `_char_cut`), the record stamp (`_git_position` + `_record_stamp`), the task folder (`bin/lib/repo-config.sh`, from `<repo>/.claude-memory`), the session scope and profile, and marked lines that are gone (`bin/lib/user-lines.sh`). When the context does not fit the cap, the brief is shed before the snapshot.

All five fail open: `set -euo pipefail` + an ERR trap that logs and exits 0 with fallback JSON. A hook must never block a session or a tool call.

## Shared libraries (`bin/lib/`, sourced)

- `slug.sh` — `_resolve_project`: which `~/.claude/projects/<slug>` belongs to this session. Order: `transcript_path` from hook stdin → formula → legacy-formula directory. **Single source of truth** — hooks, `doctor.sh` and `/session-end` all go through it.
  Since v6.25.0 the same file answers *where `project.md` lives* (`_resolve_project_file`: the remote-keyed file if it exists, else an existing path-keyed one, else the remote key for a new file) and holds `_remote_key` / `_remote_slug` / `_remote_alias`, the stamp helpers, `_project_brief` and the scope parser.
- `user-lines.sh` — `_user_lines_check file [accept]`: compares the `[user YYYY-MM-DD]` lines of a file with the sidecar `.<name>.user-lines` next to it.
- `repo-config.sh` — `_task_folder repo-root branch`: reads `<repo>/.claude-memory`; rejects absolute paths, `..` and backslashes.
- `secret-patterns.sh` — the pattern table and `_secret_scan_stream label [private_ok]`; prints `label:line: kind`, never the matched text. One `LC_ALL=C grep -a -i -E` preselects lines; the kind is decided in bash: shaped kinds first, then `assigned-secret`, then `password` (`_secret_password_value` judges the value with `nocasematch` off).
- `diag.sh` — `_diag hook outcome note` → `debug/hook-diag.jsonl`. Summarized by `doctor.sh`.
- `validate-json.sh` — `_cmd_runs` / `_json_parser` (python3 → node → jq, probing that the interpreter actually executes) + JSON validation via stdin.
- `paths.sh` — PATH augmentation for Node/npm tools under Git Bash. Every function here must return 0: it is sourced by `set -e` scripts.

## Search

`commands/recall.md` only tells the model to run `bin/recall.sh` — all logic lives in the script so it can be tested. Memory section: qmd (`search` / `query`, `-n`, `-c`) when installed, otherwise ripgrep/grep ranking; `--here` always goes through ripgrep. Repo-docs section: ripgrep/grep over `<repo>/.claude-docs`, `CLAUDE.md`, `AGENTS.md`, every time. `MEMORY_QMD_CMD` overrides the qmd command (tests point it at a stub — PATH is augmented inside the script, so a stub on PATH would lose to a real install). `--timeline` skips searching and prints dated `## Timeline` lines from every `project.md`; `--no-memory` restricts a search to repo docs. `bin/mcp-recall.mjs` is the MCP path for subagents: qmd when it can be started, otherwise its own literal scan, plus the cwd's repo docs. Never write `grep -i -F` anywhere in this path (see gotchas.md).

## State under `~/.claude` (none of it in git)

- `projects/<slug>/memory/{SESSION.md,project.md}` — L2 / L1-fallback; `compact-snapshot.md` — machine-written at every compaction, replaced each time; `.compact-handed-back` — `<session id> <snapshot time>` of the last compaction whose record was handed back; `.auto-last-commit` — sha of the last auto-captured commit; `raw/transcripts/` — exported transcripts.
- `projects/git-<host>--<owner>--<repo>/memory/project.md` — project notes keyed by the git remote; `memory/.project-aliases` — `old-key new-key` lines written by `rekey.sh --from`. Sidecars `.IDENTITY.md.user-lines` / `.project.md.user-lines` sit next to the file they describe.
- `debug/hook-trace.log` (free text) and `debug/hook-diag.jsonl` (structured) — both rotated to 2000 lines once a day by SessionStart. `debug/turns/` — per-session request counters and start markers, cleared after 7 days by the same rotation.
- `.memory-version`, `.memory-source` — written by `install.sh`, read by `update.sh` and the version nudge.
- Markers: `.qmd-last-refresh` (refresh kicked), `.qmd-last-refresh-done` (refresh finished), `.version-check`; per project `memory/raw/transcripts/.last-export` (export kicked) and `.last-export-done` (export reached its end). Logs: `logs/qmd-refresh.log`, `logs/recall-misses.log`. Flags: `.session-compress-disabled`, `.transcript-export-disabled`.

## Health tooling

- `bin/doctor.sh` — the *install*: files, settings.json, duplicate registrations, CRLF, dynamic self-test of installed hooks, split memory directories, hook outcomes.
- `bin/memory-eval.sh` — the *usefulness*: canned questions in `.claude-docs/eval-questions.md`, each answered by `recall.sh --no-memory`; passes when a returned file holds the expected text. Runs in `tests/memory-eval.bats` against this repo's own docs.
- `bin/user-lines.sh`, `bin/secret-scan.sh`, `bin/rekey.sh` — the three checks above as commands; `vault-doctor.sh` runs the first two and suggests the third.
- `bin/vault-doctor.sh` — the *content*: IDENTITY size, SESSION size/staleness, `.claude-docs` frontmatter / orphans / links, including the doc index in the repo's `CLAUDE.md`; `src:` citations (file / symbol still there, commits since the cited one); CLAUDE.md diet (length, lines copied from README).

## Tests and CI

`tests/*.bats` run the **repo** copies against a throwaway `CLAUDE_HOME` (`tests/helpers.bash`). CI (`.github/workflows/ci.yml`) runs `bash -n`, shellcheck (ubuntu only) and bats on ubuntu + windows Git Bash. shellcheck is not assumed to exist locally.
