# Changelog

## v6.30.4 — 2026-12-20 — two gotcha citations moved forward

**Docs**
- `.claude-docs/gotchas.md`: the citations of "Project slug: never let the model derive it" (`bin/lib/slug.sh#_resolve_project`) and "`${#var}` in a hook counts bytes" (`slug.sh#_char_len`, `session-start.sh#_BRIEF_MAX`) moved to `d0f8401`, after re-reading the code: the slug still comes from `transcript_path`, with `_legacy_slug` as the fallback, and the Brief cap is still measured with `_char_len`. `vault-doctor.sh`: 26 of 26 citations current.

**Upgrade note**
- Nothing to run.

## v6.30.3 — 2026-12-19 — a test stub that the hook's own PATH hides

**Docs**
- `.claude-docs/gotchas.md`: `_augment_node_path` puts the npm folders, `/usr/local/bin` and `/opt/homebrew/bin` in front of PATH, so a stub `qmd` a test puts first on PATH loses to a real one installed there. The test fails only on a machine that has the tool, and the real tool runs. Until now this was only a comment in `tests/session-start.bats`.

**Upgrade note**
- Nothing to run.

## v6.30.2 — 2026-12-19 — a fresh export reaches the index, and a private project stays private by hand

**Fixed**
- **A fresh transcript export waited up to 6 hours for the index.** Since v6.25.2 a project is exported at most every 15 minutes, but `qmd update` ran only in the machine-wide 6-hour window, so with qmd installed a new export was invisible to `/recall` until then (the ripgrep path saw it at once). The SessionStart background block now runs `qmd update` after an export that wrote at least one file outside that window: at most one per project per export interval, none when the export found nothing new. The hook journal notes it as `qmd-update-after-export=rc…`.
- **`transcript-export.sh <slug>` run by hand from another folder exported a project that had opted out.** It looked for `.claude-private` in `$PWD` only, which is the project root when the hook runs it and anything at all by hand. It now also asks the folder recorded as `cwd:` in that project's `SESSION.md`; either one opting out is enough.

**Tests**
- 2 new (386 in all): an export inside the 6-hour window updates the index and a start that exports nothing does not (a stub `qmd`, with the npm folders kept off PATH so a real one is not called); `.claude-private` in the recorded `cwd` skips an export started from another folder.

**Upgrade note**
- Nothing to run. With qmd installed, expect a `qmd update` in `~/.claude/logs/qmd-refresh.log` after each export that wrote something.

## v6.30.1 — 2026-12-19 — lines are cut at characters, not bytes

**Fixed**
- **Cyrillic got half the room wherever a line was cut for display.** `bin/memstat.sh` (`cut -c1-58`), `bin/recall.sh` (`cut -c1-240`) and two `awk` cuts in `hooks/session-start.sh` (a Timeline line at 240, the compaction snapshot budget of 2,200) counted bytes under the hook's byte locale, so a Cyrillic line was cut at half its length and the last letter was split (and then dropped by `iconv -c`). A new `_char_cut` in `bin/lib/slug.sh`, next to `_char_len`, cuts at characters under any locale and never splits a letter; the snapshot budget counts characters the same way.
- **`tests/recall.bats` "works when ripgrep is absent" failed where `rg` lives in `/usr/bin`.** The test dropped every PATH directory that held `rg`, and with it `bash`. A directory that holds `rg` is now replaced by a shadow of links to everything else in it.

**Tests**
- 2 new (384 in all): `_char_cut` with Cyrillic and a CJK letter, under `LC_ALL=C` too; a Timeline line of 229 Cyrillic characters inlined whole and one of 300 cut at 240 characters with `[...]`.

**Upgrade note**
- Nothing to run.

## v6.30.0 — 2026-12-19 — the write guard stops refusing reads and stops passing escaped paths

**Changed**
- **A shell command that only reads memory files passes unscanned.** The guard scanned a whole Bash / PowerShell event as soon as a memory file was named anywhere in it, so `wc -l SESSION.md; echo <token> > /tmp/x` was refused for a value that never reaches memory. The command is now cut into parts at `|`, `;`, `&` and line ends; when every part that names a memory file starts with a known reader (`cat`, `head`, `tail`, `wc`, `grep`, `rg`, `ls`, `diff`, `echo`, `sed` / `awk` without `-i` or a `w` command, `git status` / `diff` / `log` / `show` / `blame` / `add` / `commit`, `Get-Content`, `Select-String`, `Test-Path`, `Measure-Object` and a few more) and holds no `>` other than `2>/dev/null`, `>$null` or `2>&1` and no `$(…)`, the call passes. A heredoc, a process substitution, a backtick or an interpreter (`python`, `node`, `perl`, `bash`, `pwsh` and the like) anywhere in the command sends the whole call to the scan, since its lines are then not plain commands. Anything else is scanned as before, an unknown command, a `cd` into a memory folder and `git config -f` included.

**Fixed**
- **A `Write` whose path carried a `\uXXXX` escape passed unscanned.** `_json_path_field` could not decode the escape and returned nothing, and the guard read "no path" as "not a memory file". It now decodes `\uXXXX` to UTF-8 by hand (printf's own `\u` depends on the locale, and hooks run under a byte one), so such a `SESSION.md` keeps its `<private>` allowance and its marked-line check. An escape it cannot take (a surrogate pair, a control character) gives no path, and then the text is scanned instead of let through. `transcript_path` goes through the same function, so a transcript under a non-Latin folder now yields its slug instead of the formula fallback.

**Docs**
- README: what the guard does not see — a `cd` and a relative path, a path in a variable, a write by `python` / `perl -i` / `cp` / `mv`, a value that exists only at run time, tools outside the matcher — and that the doctor scans for these after the fact.
- IDEAS: shellcheck in the local loop moved to *Rejected* (a dev dependency for a repository whose users need none; CI runs it).

**Tests**
- 5 new (382 in all): reads that pass with a token elsewhere in the command; writes that are still refused (a redirect, a `cd` into a memory folder, a heredoc, `$(python …)` inside a read, `sed -i` and `sed … w`, `git config -f`, an unknown command); a `Write` to an escaped path judged by the decoded one; one it cannot decode refused; the decoder under `LC_ALL=C`. One changed: a `\uXXXX` in `transcript_path` now gives the transcript slug.

**Upgrade note**
- Nothing to run.

## v6.29.0 — 2026-12-18 — the secret scan sees short passwords

**Added**
- **A `password` kind.** `assigned-secret` wants 20 or more characters from letters, digits and `+_=-`, so a ten-character database password with a `!` or `#` in it reached memory unflagged — the commonest secret in notes about a stand or a database. The new kind takes `password`, `passwd`, a name that ends in `_pwd` (`PGPASSWORD=`, `DB_PWD=`) or `пароль` / `Пароль`, then `:` or `=` and a value of eight or more characters with no space or quote, special characters included; quotes and backticks around it are allowed. Not a password: a reference (`$`, `%`, `<`, `{` first), a path (`/` first), a call or an index (`(` or `[` in it), a mask (`****`), a variable name (`MY_DB_PASS_2`), a word with neither a digit nor one of `! @ # % ^ & * ? ~`. The keyword is matched without regard to case and the value is judged with `nocasematch` off, so a mixed-case password is not taken for a variable name. The write guard refuses such a write, and `secret-scan.sh` and `vault-doctor.sh` report it, by kind only.
- **GitLab tokens by every documented prefix.** `gitlab-token` knew `glpat-` only; it now takes the prefixes in GitLab's token overview: `gloas-`, `gldt-`, `glrt-`, `glrtr-`, `glcbt-`, `gljsrt-`, `glptt-`, `glft-`, `glimt-`, `glagent-`, `glwt-`, `glsoat-`, `glffct-`.

**Fixed**
- **A stray NUL byte stopped the scan.** grep took such text for binary and answered "Binary file matches" instead of lines, so nothing on it was reported. The preselect runs as `LC_ALL=C grep -a`, the same under any locale.

**Tests**
- 6 new (377 in all): short passwords under each keyword, Cyrillic included; a mixed-case password; twelve look-alikes that must pass; the GitLab prefixes; a NUL byte; the guard refusing a short password by kind.

**Upgrade note**
- Nothing to run. `vault-doctor.sh` and `secret-scan.sh --memory` may now report passwords already in memory files: replace the value with the name of the variable or the path of the file that holds it, or end a reviewed false positive with `secret-scan:allow`.

## v6.28.0 — 2026-12-18 — the write guard asks before a line the user asked to keep is dropped

**Added**
- **The PreToolUse guard asks before a call removes a `[user YYYY-MM-DD]` line.** Such a line was watched only after the fact: the sidecar comparison at session start reported it once it was gone, and it had to be put back from a backup or from memory. The guard now answers `permissionDecision: ask` — the user sees the lines that would go and decides — for a `Write` whose content lacks a marked line of the current file, an `Edit` or `MultiEdit` after which one is gone (the edits, `replace_all` included, are applied to the current file first, in python3 or node, with the event and the file on stdin), and a Bash or PowerShell command that overwrites `project.md` or `IDENTITY.md` (`>`, `tee` without `-a`, `sed -i`, `Set-Content`, `Out-File` without `-Append`). An append (`>>`, `tee -a`, `Add-Content`, `Out-File -Append`) passes, and so does a file named only in the command's description. The question names the lines (three at most) and the `bash ~/.claude/bin/user-lines.sh --accept <file>` to run when the user agrees, so the next session start does not report the line again. A secret is still refused outright, before this check. With jq only, `Write` is checked and `Edit` passes; with no JSON parser everything passes as before, and the after-the-fact report stays. A question is journaled as `asked tool=… user-lines=N` or `overwrite`.

**Docs**
- `.claude-docs/gotchas.md`: a backslash held in a variable must be quoted inside `${var//…}` — the entry on backslash patterns gets the case it did not cover; and a python patch that fails at `open(…, "w")` leaves an empty file.

**Tests**
- 9 new (371 in all): an Edit that drops a marked line asks and names it, one that keeps them or would not apply passes; `replace_all` and MultiEdit applied in full; Write with and without the lines; the node path; no JSON parser; a secret refused rather than asked about; shell overwrites ask, appends and reads pass; a name in the description only.

**Upgrade note**
- Nothing to run. A command that overwrites `project.md` or `IDENTITY.md` now stops for a question even when the file has no marked lines — the path cannot be resolved from the command text.

## v6.27.0 — 2026-12-18 — the doctor leaves a Timeline line before it wipes a stale session

**Added**
- **`vault-doctor.sh --fix` writes the stale session's goal and next step to `## Timeline` before the wipe.** The wipe kept only a `.bak` copy, which `/recall --timeline` never reads, so the last goal and the step planned next dropped out of the dated work log, and a housekeeping pass had to write those lines by hand first. Now `--fix` appends `- <date>: <goal> — next: <next step> (closed stale Nd)` to the Timeline of that project's `project.md`: the date is the session's `last_updated`, the goal is the first line under `# Goal`, the next step is the `next:` line under `# State` (left out when there is none). The file is the one the hooks would read for the session's `cwd:` — the remote-keyed one first — or the one next to SESSION.md when the folder is gone or has no remote; a missing file or section is created, and the line goes after the last line of the section, before the next heading. If the line cannot be written, the session is not wiped and the doctor says so. Without `--fix` nothing is written.

**Tests**
- 5 new (362 in all): the line with goal, next step and age in a new file; at the end of an existing Timeline, before the next section; a section added to a file that has none; nothing written without `--fix`; the remote-keyed `project.md` chosen over the path-keyed one.

**Upgrade note**
- Nothing to run. The next `vault-doctor.sh --fix` writes the Timeline lines; a session wiped earlier keeps only its `.bak`.

## v6.26.0 — 2026-12-17 — a closed session keeps what outlives its task, and the doctor sees an export that does not finish

**Added**
- **`# Carried over` in the closed SESSION.md.** The wrap-up wiped SESSION.md to a template with a place for the finished task's name and nothing else, so a question the task left open either vanished or was kept under `# Open questions` of a session marked `status: done`, where nothing says whether it is live. `/session-end` now puts the open questions and follow-ups that outlive the task under `# Carried over`, one line each; a question the task answered is not carried. The next task in that project reads the section first: a line that belongs to it moves to its `# Open questions`, a line that no longer matters is dropped with a word to the user. Rule 6 of the protocol and `workflows.md` say the same.
- **The transcript export records that it finished, and `doctor.sh` checks it.** SessionStart writes `memory/raw/transcripts/.last-export` when it kicks the export off in the background; nothing recorded whether the export reached its end, so one that died every time — no working interpreter, a crash — looked healthy from the marker. `transcript-export.sh` writes `.last-export-done` when it reaches its end, and `doctor.sh` has a "Transcript export" section: a project whose kick-off is more than ten minutes old with no later completion is flagged, with the command to run it by hand. A kick-off older than the installed script is left out — that script may have written no stamp.

**Docs**
- IDEAS.md: four open items for the write guard, from a comparison with a package built on 6.25.0 — ask before a line the user asked to keep is removed, a `password` kind for short passwords with special characters, no refusal for a command that only reads a memory file, and a `Write` that passes when its path carries a `\uXXXX` escape. The parked item on the guard's limits names what to document.

**Tests**
- 4 new (357 in all): the export leaves a completion stamp when it finishes and none when it is switched off; the health check on an export that did not finish, on one that did, and on a kick-off it cannot judge (older than the script, or minutes old).

**Upgrade note**
- Nothing to run. A SESSION.md closed before this version keeps its shape; the section appears at the next `/session-end`. `PROTOCOL.md` changes by one clause in rule 6 (131 lines, as before) — `install.sh` copies it to `~/.claude/CLAUDE.md`.

## v6.25.4 — 2026-12-17 — hooks survive a missing library, and the doctor names memory with no project folder

**Fixed**
- **A hook with one library missing exited 1 with no output.** SessionStart, PreCompact and PostToolUse `source` files from `bin/lib/` and rely on their ERR trap to print the fallback and exit 0. Under `set -e` bash ends the script on a `source` of a file that is not there without running that trap, so a partial install — `slug.sh` or `validate-json.sh` missing — failed the hook outright. Each of the three checks the file first and leaves through the same handler as any other failure: SessionStart prints its fallback JSON and names the missing file, PreCompact still gives the summarizer the essentials, PostToolUse exits 0 in silence; the file is named in `hook-trace.log` and in the outcome journal. UserPromptSubmit and PreToolUse already checked.

**Added**
- **`vault-doctor.sh` reports a session whose project folder is not there.** A SESSION.md whose `cwd:` no longer exists is loaded by no session: nothing resolves to that memory directory any more (a removed worktree, a deleted or moved project). The doctor names it, closed sessions too. It only reports — `--fix` does not touch such a directory; what to keep from it is the user's call. A `C:/…` path is checked only under Git Bash / MSYS / Cygwin, and a `cwd:` that is not an absolute path is left alone.

**Docs**
- `.claude-docs/gotchas.md`: the entry on Claude Code re-nesting a memory file's header under `metadata:` now says what does it — the `Write` and `Edit` tools, at the call, for a markdown file inside a project's memory folder, with auto memory switched off too — as reproduced; the earlier attribution is kept as a History line. One new entry: a failed `source` under `set -e` leaves without running the ERR trap.

**Tests**
- 7 new (353 in all): each of the three hooks with a library removed; the doctor on a missing project folder (reported, not removed under `--fix`), on a folder that exists and on a `cwd:` it cannot check; the doctor reading a closed and a stale session whose header is nested under `metadata:`.

**Upgrade note**
- Nothing to run. `vault-doctor.sh` may show new warnings for memory of projects or worktrees that were removed long ago.

## v6.25.3 — 2026-12-17 — the transcript window is measured from a session's last entry

**Fixed**
- **Sessions that ended long ago were exported as recent.** `transcript-export.sh` took the age of a session from the date of its `.jsonl`. Claude Code appends lines to a session file after the session is over (cost totals, the title, the mode, the last prompt), with no timestamp in them and for sessions of any age, so a conversation that ended months ago had a file changed this week and was exported into the 30-day window. The window is now measured from the newest `timestamp` in the file's last 256 KB. A file older than the window is still skipped by its date, as before, and a file with no timestamp to read is still judged by its date.

**Docs**
- `.claude-docs/gotchas.md`: three entries about `hooks/session-start.sh` re-verified against the code and their citations moved forward — the context cap (what is shed first, lengths in characters), the background refresh stamp (written only when the index part ran), the compaction observations. The statements that v6.25.0–v6.25.2 made obsolete are kept as dated History lines. One new entry: the date of a session file is not when the session last spoke.
- IDEAS.md: one open item — the transcript export has a kick-off marker and no completion check.

**Tests**
- 3 new (346 in all): a session that ended before the window is not exported though its file changed today, while a recent one beside it is; `TRANSCRIPT_KEEP_DAYS` moves the window for the last entry; an older timestamp inside a later line does not age a recent session.

**Upgrade note**
- Nothing to run. An export already written for a session that ended before the window is not rewritten and leaves with the rotation, at most `TRANSCRIPT_KEEP_DAYS` after it was written; delete the file to remove it sooner.

## v6.25.2 — 2026-12-17 — transcripts are exported for every project, and a long one keeps its end

`vault-doctor.sh` reported transcript exports "over the cap" in several projects. The report was wrong, and the look behind it found that most sessions were not exported at all.

**Fixed**
- **Transcripts were exported for one project per six hours, machine-wide.** SessionStart ran `transcript-export.sh` only inside the background `qmd update` block, and that block is debounced by one marker for the whole machine (`~/.claude/.qmd-last-refresh`). Of all the projects opened in a six-hour window only the one whose session opened it was exported; a project used less often than its neighbours could go weeks with no export, and `/recall` could not quote its conversations. The export has its own marker now, one per project (`memory/raw/transcripts/.last-export`), and a window that only keeps a burst of starts (resume, compact, clear) from converting the same files again: 15 minutes, `TRANSCRIPT_EXPORT_INTERVAL` in seconds. `qmd update` keeps its six-hour window, so an export made outside it reaches the index with the next refresh.
- **`vault-doctor.sh` compared a project's whole transcript directory with the per-file cap.** `transcript-export.sh` truncates each export to `TRANSCRIPT_MAX_BYTES`; the doctor summed every export of a project and held the sum against the same number (and against 307,200 where the export uses 300,000), so any project with a few long sessions was "over the cap — rolling window may be misconfigured". It now checks each file against the cap, with room for the header, and separately names exports past `TRANSCRIPT_KEEP_DAYS`.
- **On Windows an export came out with CRLF line ends and over its cap.** The python converter opened the target in text mode, which turns every `\n` into `\r\n` after the cap has been applied: a capped export was a percent or so larger than the cap. It is written with `\n` now. (The node converter was not affected.)

**Changed**
- **A session over the per-file cap keeps its end, not its start.** The export kept the first 300,000 bytes and dropped the latest turns — the part a search after a compaction is for. It now keeps the last 300,000, starting at a whole message, under a line that says the earlier part is left out.
- **`vault-doctor.sh --fix` removes transcript exports past the retention window.** The export deletes them only when that project is next exported, so a project nobody opens kept its old exports; the doctor reports them, and `--fix` deletes them.

**Tests**
- 9 new (343 in all): the kept end of a long session (and no CRLF in it), a whole short one, one message longer than the cap (still valid UTF-8); the doctor on several files under the cap, one file over it, and exports past the window with and without `--fix`; the hook exporting inside the six-hour qmd window, not exporting inside the project's own window, and writing no marker for an opted-out machine or a private project.

**Upgrade note**
- Nothing to run. Sessions of the last 30 days that were never exported are exported at their project's next session start. An export already written with its start kept stays as it is until its session file changes or the window removes it.

## v6.25.1 — 2026-12-17 — the start load counts characters and picks Timeline lines by date

Three defects in the bounded start load of v6.25.0, found on the first project notes written in Russian.

**Fixed**
- **The 3,000-character cap of a Brief was a 3,000-byte cap on Windows.** Claude Code starts a hook with no `LANG` / `LC_ALL` there, and under that locale bash's `${#var}` counts bytes. A Cyrillic Brief got half the documented room (a 2,000-character one is about 3,700 bytes and was refused), CJK a third; the "over the cap" message reported bytes as characters. `_char_len` in `bin/lib/slug.sh` counts characters under any locale (it drops the UTF-8 continuation bytes), and SessionStart uses it for the Brief cap, for the 5,000-character limit on an inlined SESSION.md and for the fit under the context cap — measured in bytes, a Brief that passed its own cap could still be shed there. `vault-doctor.sh` measures a Brief the same way.
- **Timeline lines under a first-level heading were not inlined.** The Brief was accepted as `# Brief` or `## Brief`, the Timeline only as `## Timeline`; a file with `# Timeline` got its Brief and no history. Both levels work now, the section ends at the next heading of the same or a higher level, and a fenced code block does not end it.
- **"The latest five" were the bottom five.** That is right for a file that is appended to and wrong for one that grows from the top, where the hook showed the five oldest lines; a file in no order got whatever came last. `_project_timeline_latest` picks by the date a line starts with (`- YYYY-MM-DD`), keeps an undated line next to its neighbour and the lines of one day in the order they were written, and prints the five oldest-first.

**Tests**
- 10 new (334 in all): `_char_len` under `C` and a UTF-8 locale, the four shapes of a Timeline section, a Cyrillic Brief under and over the cap in the hook and in `vault-doctor.sh`, a first-level Timeline heading that grows from the top.

## v6.25.0 — 2026-12-16 — memory for a team: bounded start, checkable records, a write guard

Nine changes that came out of comparing this line with [xchg-app/memory-3layer](https://github.com/xchg-app/memory-3layer) v8 (same root, v6.2.3). The question was what a team needs when every member runs agents with the same memory version: a start that costs the same on every machine, records that can be checked against a revision, notes that do not split by clone, and rules that are enforced by a hook where they used to be advice to the model. A journal per task and a shared memory hub were not taken — see IDEAS.md → Parked / Rejected.

**Added**
- **Bounded start load for `project.md`.** SessionStart inlines the file's `## Brief` section (hard cap 3,000 characters) and the last five `## Timeline` lines in a `<memory-record kind="project-brief">` frame, and tells the agent not to read the whole file. Over the cap the Brief is not inlined and the agent is told to trim it; a file over 8 KB with no Brief gets a proposal to add one; a file with no Brief is read as before. After a compaction the brief is the first thing shed, before the snapshot and SESSION.md. `vault-doctor.sh` flags both size cases. The fallback template has a `## Brief` section.
- **Record stamp.** SessionStart hands over `rev: <sha>[+] branch: <name> session: <id>` (`+` for uncommitted changes to tracked files). The protocol asks for it at the end of every `# Decisions` line and as the `@ <sha>` of a `src:` citation; PostToolUse appends it to the lines it captures on its own.
- **`[user YYYY-MM-DD]` lines are checked.** A line saved on the user's request ends in that marker. A sidecar next to `IDENTITY.md` and each `project.md` records the marked lines verbatim; SessionStart, `vault-doctor.sh` and the new `bin/user-lines.sh` report one that has disappeared or been reworded, until it is restored or `--accept` takes the change.
- **`hooks/user-prompt-submit.sh` — a session that saved nothing is told once.** On the third request (`CLAUDE_MEMORY_NUDGE_TURNS`, `0` = off) the hook checks whether SESSION.md was written since the session began and, if not, adds one line of context. Pure bash. PreCompact adds an instruction for the summary of such a session — it is the only record, and the resumed session must write SESSION.md first — and journals `silent=1`.
- **`CLAUDE_MEMORY_SCOPE` and `CLAUDE_MEMORY_IDENTITY`.** The first limits `/recall` and the MCP `search_memory` tool to this project (`self`) or to it plus a list (project directory names or `host/owner/repo` keys); the second withholds `IDENTITY.md` (`off`) or names another profile. SessionStart announces both. A limited session never searches through qmd, whose index covers every project. This keeps memory out of a context; it is not an access control, and the docs say so.
- **Task folder in the repository.** A `.claude-memory` file at the repository root (`task_dir: docs/tasks/<KEY>`, optional `task_key:` pattern) lets SessionStart name the folder of the task the current branch belongs to. Plan, acceptance criteria, contracts and decisions go there, where reviewers and the agents of neighbouring roles read them; SESSION.md keeps progress and gets a `task:` field. `/session-end` reminds to promote what outlives the task and to fold or remove the folder at merge. Repositories without the file see no change.
- **`project.md` keyed by the git remote.** New notes live under `projects/git-<host>--<owner>--<repo>/memory/` — the same file for a second clone, a moved folder, a linked worktree and a session started in a subdirectory. SESSION.md stays with the working copy. Existing path-keyed notes are **not** moved on upgrade: they stay in use until `bin/rekey.sh --move`; `rekey.sh --from <old remote>` carries notes over a remote change and records an alias. `CLAUDE_MEMORY_REMOTE_KEY=0` turns the feature off.
- **Secret scanner and write guard.** `bin/secret-scan.sh` (`--memory`, files, directories or stdin) reports `file:line: kind` and never prints the value. `hooks/pre-tool-use.sh` refuses a `Write` / `Edit` / `MultiEdit`, or a Bash / PowerShell command, that would put a secret into `SESSION.md`, `project.md`, `IDENTITY.md`, `CLAUDE.md` or `.claude-docs/*.md`. An Edit is judged by what it adds; `<private>` spans pass in SESSION.md only; `secret-scan:allow` silences a line; `CLAUDE_MEMORY_GUARD=off` disables it. Without a JSON parser an Edit is scanned whole — it fails closed and says why. The hook's own errors let the call through.
- **Protocol rule: text through the shell.** Prose that reaches a file or a script in a shell command goes on stdin from a quoted heredoc, never inside double quotes, where the shell runs backticks and expands `$` without an error.

**Changed**
- `settings.snippet.json` registers five hooks. `install.sh` adds `UserPromptSubmit` and `PreToolUse` to an existing `settings.json` on upgrade (other tools' hooks on those events are kept); `uninstall.sh` removes them. The write guard is never `async` — an async hook cannot refuse.
- `bin/doctor.sh` checks the two new hook files and registrations, exercises the write guard in a throwaway home (a clean write passes, a token-shaped value assembled at run time is refused) and warns when `CLAUDE_MEMORY_GUARD=off` is set.
- `bin/vault-doctor.sh`: three new sections — project notes (Brief size, missing Brief, path-keyed notes in a repository with a remote), lines the user asked to keep, secrets in account memory and the current repository's docs.
- `bin/lib/slug.sh`: `_json_path_field` (the generalised `transcript_path` reader), `_git_position`, `_record_stamp`, `_remote_key`, `_remote_slug`, `_resolve_project_file`, `_project_brief`, `_memory_scope_list`. `_resolve_project_file` resolves the project itself when the caller has not.
- `/session-end` resolves `project.md` through the same function as the hook, so the Timeline line lands in the file the next session will be shown.
- PROTOCOL.md 127 → 131 lines; the details live in `templates/protocol/workflows.md` (task folder, record stamp) and `knowledge-store.md` (the Brief, where `project.md` lives, marked lines).
- SessionStart's daily rotation also clears per-session turn counters older than 7 days.
- Tests: 224 → 324 (five new files — the reminder hook, the write guard, the scanner, marked lines, the remote key — plus cases for the brief, stamp, task folder, scope, install migration and the protocol's line budget).

**Known limits**
- The write guard reads the text of a command. A value that exists only at run time (read from a variable or a file and redirected into a memory file), or a write made by a tool outside the matcher, is not seen; `vault-doctor.sh` catches both afterwards. IDEAS.md → Parked.
- `shellcheck` is not installed on the machine this release was built on, so its first run was the pull request's CI. It found four `SC2154` warnings in `bin/recall.sh`, `bin/rekey.sh` and `bin/user-lines.sh` — variables set by a sourced library and read in more than one command, where a `disable` directive covers only one. The scripts now name those variables before the call that fills them. No behaviour change.

## v6.24.2 — 2026-12-11 — a Cyrillic commit subject no longer costs the hand-back

On a real install `doctor.sh` showed 15 `SessionStart degraded … inject=invalid-json` after compactions in one week, across three projects. Each time the session got no `<memory-record>` at all — neither the snapshot nor SESSION.md — only the "read these files" line.

**Fixed**
- **`bin/compact-snapshot.sh` cut the HEAD subject in the middle of a character.** The git position line was `git log -1 --format='%h %s' | cut -c1-100`, and GNU `cut -c` counts bytes. A subject in Cyrillic (2 bytes a letter) longer than ~45 letters was split inside a letter; the invalid UTF-8 made the SessionStart envelope fail JSON validation, and the hook dropped the whole record. Every repository that failed had such subjects in its recent history. Git now truncates: `%<(100,trunc)%s` counts characters in any locale (trailing padding stripped).
- **Invalid UTF-8 can no longer cost the record.** `session-start.sh` passes SESSION.md and the snapshot through `iconv -c` before building the envelope, so a stray byte is dropped and the rest is inlined. Cleaning, not validating: whether the validator rejects invalid UTF-8 depends on the parser and the locale — `python3` does under `en_US.UTF-8`, not under `C` / `C.UTF-8`; `node` and `jq` never do — which is also why the failure showed on some machines only. Without `iconv` the text passes unchanged.
- **A broken snapshot no longer takes SESSION.md down with it.** If the envelope still fails validation, `session-start.sh` retries with SESSION.md alone before falling back to "read the files"; the journal says `snapshot=invalid` and `inject-snapshot-invalid`.

**Changed**
- gotchas.md: `cut -c` counts bytes.
- Tests: 222 → 224 (a long Cyrillic subject through PreCompact → SessionStart under `LC_ALL=C`; a stray `\xd0` byte in SESSION.md and in the snapshot is cleaned and both are handed back — checked with a strict decoder, not the locale-dependent validator).

## v6.24.1 — 2026-12-01 — docs: conventions.md joins the repo docs

No code change.

**Added**
- **`.claude-docs/conventions.md`** — code style for the Bash and Markdown sources: strict mode, naming, indentation, markdown rules. It was written by an `/onboard-memory` run in July and never committed, so `vault-doctor.sh` flagged it as orphaned. It is now tracked and listed in `.claude-docs/index.md` (regenerated by `bin/gen-index.sh`).

**Changed**
- README → Repo layout lists this repo's own `.claude-docs/`.
- IDEAS.md: two open items from a housekeeping pass on a real install, about `vault-doctor.sh` closing stale sessions and handling oversized ones.

## v6.24.0 — 2026-11-18 — idle compactions get their state back

Claude Code compacts a session nobody is using in the background. PreCompact fires — the snapshot is written — but no SessionStart `compact` event follows, so the `<memory-record>` hand-back added in v6.20.0 never ran for such a session; it was left with the standing "read SESSION.md first" line. This release closes that gap, which was the last open item about compaction.

**Added**
- **Hand-back on resume.** `compact-snapshot.md` now records `session: <id>` next to `generated:`. On `source: resume`, `session-start.sh` inlines SESSION.md + the snapshot in the `<memory-record>` frame when the snapshot belongs to the resuming session and that compaction has not been handed back yet. A stamp, `memory/.compact-handed-back`, makes it once per compaction: resuming the same session again adds nothing, and a session that already received its record through `source: compact` is not given it twice. The frame on this path says the context *may* have been compacted — the hook cannot see whether the background result was applied.
- **`doctor.sh` → Compactions (last 7 days).** Both hooks now journal a short session id (`sid=`). The doctor pairs each `PreCompact` with the hand-back that followed and prints how many were handed back at once, picked up on resume, or are still waiting for their session to be opened.

**Fixed**
- **A snapshot from another session is no longer inlined.** One project directory can serve several sessions and holds a single snapshot file; after a compaction, a session could be shown another session's last user turns as its own. The snapshot part is now included only when it names the current session (or names none — snapshots written before this release).

**Changed**
- `bin/compact-snapshot.sh` takes the session id as an optional fifth argument; without it the snapshot says `session: unknown`.
- gotchas.md: a third live observation — an auto-compaction of a session *in use* runs the full chain, like a manual one — and the idle-path entry is rewritten around the new behaviour, with the superseded statement kept under History.
- Tests: 209 → 222.

## v6.23.2 — 2026-11-18 — docs: the manual compaction path, observed end to end

No code change.

**Changed**
- **gotchas.md**: a manual `/compact` on v6.23.x ran the whole chain as designed — `PreCompact ok snapshot=ok turns=5 trigger=manual`; the summary ended with the working-state line the hook's stdout had asked for (plain stdout does reach the summarizer); `SessionStart … source=compact inject=session snapshot=yes` two seconds later, with the `<memory-record>` block placed after the summary, complete and inline. The compaction entries move from `inferred` to `verified` for everything that was seen.
- The one gap is now stated precisely: after an **idle** auto-compaction only the snapshot step runs — no SessionStart `source: compact` follows. README says so; IDEAS.md carries it as the remaining open item.
- `.claude-docs/eval-questions.md`: one more question, so the idle-path caveat stays findable.

## v6.23.1 — 2026-11-18 — docs: what a live auto-compaction showed

No code change.

**Changed**
- **gotchas.md** records the first real compaction seen on the v6.20.0+ path. An idle session was auto-compacted (`trigger: auto`): `pre-compact.sh` ran and `compact-snapshot.md` held exactly the last five user turns — the hook side of the design is now `confidence: verified`. What did **not** happen: no SessionStart `source: compact` followed; the session's next SessionStart was `resume`. So the `<memory-record>` re-injection remains unobserved in production, and the fallback that certainly runs is the plain "read SESSION.md FIRST" instruction.
- **IDEAS.md**: the open item is narrowed to what is still unseen — a manual `/compact` — with the note that it cannot be triggered from another session (a cross-session message is a user turn, not the command).

## v6.23.0 — 2026-11-18 — backlog tail: eval, timeline, recall for subagents

**Fixed**
- **`grep -i -F` aborts under Git for Windows.** GNU grep 3.0 crashes (exit 134) on a case-insensitive fixed-string search. `recall.sh`'s plain-grep path — the one used when ripgrep is missing — therefore returned nothing on Git Bash, and the abort looked like "no matches". All three call sites now escape the literal and use `grep -i -e`; a test runs the grep path with ripgrep removed from PATH.
- `mcp-recall.mjs` exited as soon as stdin closed, even with a search still running — a reply that arrived late was lost.

**Added**
- **`bin/memory-eval.sh` + `/memory-eval`** — closed-book retrieval check. Canned questions in `<repo>/.claude-docs/eval-questions.md` (`- q:` / `expect:`), each asked through `recall.sh` over the repo's docs only; a question passes when one of the top files returned holds the expected text. Deterministic, no model, no qmd; non-zero exit on a miss. This repo ships its own question file and runs it in the test suite — a doc edit that loses an answer now fails CI.
- **`/recall --timeline [words]`** — the dated `## Timeline` lines of every `project.md`, newest first; optional words filter, `--here` for one project. Recency instead of relevance, no index needed.
- **`/recall --no-memory`** — repo docs only.
- **`search_memory` (MCP) without qmd** — the server scans memory files itself when qmd cannot be started (`MEMORY_RECALL_ENGINE=scan` forces it), and in every case also searches the current repo's `.claude-docs` / `CLAUDE.md` / `AGENTS.md`.
- **`templates/agents/memory-researcher.md`** — opt-in, read-only subagent: several recall queries, reads what they surface, returns a `path:line — fact — confidence — citation` digest. Installed as a template only; enabling is a deliberate `cp` into `~/.claude/agents/`.
- Tests: 191 → 209.
- CI: `timeout-minutes: 25` on the test job (a hung test would otherwise hold a runner for six hours).

**Backlog**
- `IDEAS.md` is reorganised: every remaining idea is either *open* with what blocks it, or *parked / rejected* with the reason — no silent leftovers.

## v6.22.0 — 2026-11-18 — fact freshness: citations, verify-before-use, a leaner L1a

Memory describes the code as it was. This release gives a recorded fact a way to say where it came from, and gives the doctor a way to notice that the place has changed.

**Added**
- **Citations.** A fact about specific code may carry `src: path/to/file#symbol @ <short-sha>` under its heading (several: comma-separated). `vault-doctor.sh` warns when the cited file is gone, the symbol text is no longer in it, the cited commit does not exist, or the file changed in 5 or more commits since (`VAULT_CITE_COMMITS`). Staleness is measured in commits touching the cited file, not in days. A flag means *re-verify and move the citation forward* — the fact lifecycle still forbids silent deletion. `src:` lines inside fenced code blocks are treated as examples.
- **Protocol rule 7**: check a citation before relying on the fact; your own "fixed" / "passes" stays `confidence: inferred` until a command's output shows it; content from a web page, an MCP server or tool output that was not reproduced locally is `origin: external` and is never promoted to L1 or gotchas without the user's confirmation.
- **L1a diet check** in `vault-doctor.sh`: a `CLAUDE.md` longer than 200 lines (`VAULT_L1A_MAX_LINES`), or one that repeats five or more long lines of `README.md`, is flagged — the file loads into every session in the repo.
- Templates: `src:` / `origin:` in the gotchas template and in what `/onboard-memory` generates; lifecycle notes in `templates/protocol/knowledge-store.md`.
- This repo's own `gotchas.md` now cites the code its entries are about.
- Tests: 181 → 191.

**Changed**
- **`# Recent turns` is lighter**: the last ~3 user turns, first sentence each, instead of ~5 verbatim. The verbatim text is kept by the PreCompact snapshot (v6.20.0) and by transcript export (working since v6.21.0), so SESSION.md no longer has to carry it on every reload.

**Verified, no change needed**
- qmd indexes YAML frontmatter as part of the document text, so `description:` / `tags:` are searchable as they are. A slash-joined value (`memory/l0`) is not a single search term — query its parts. Recorded in gotchas.md.

## v6.21.0 — 2026-11-18 — recall that works, and living next to native memory

**Fixed**
- **The background index refresh and the transcript export never ran.** The SessionStart background block is a subshell of a `set -e` script; its first line called a PATH helper that returned 1 for any directory missing on the current OS — which is always some of them — so the block died before `transcript-export.sh` and before `qmd update`. The kick-off marker was written anyway. On a long-lived install the index turned out to be months old and to hold a small fraction of the memory files, and no transcript had ever been exported. `_add_path` now returns 0; the block runs with `set +e`, detaches all three standard streams, records completion in `~/.claude/.qmd-last-refresh-done` and writes a `SessionStartBg` line to the outcome journal. Verified live: the first run after the fix re-indexed the whole memory store and the hook still returned in about a second.
- **`/recall` used flags qmd does not have.** `-k` (the real flag is `-n`; unknown flags are ignored, so the limit never applied — also in `bin/mcp-recall.mjs`), and `--filter` for `--here` (does not exist). The PATH export the command file prescribed broke qmd outright on Git Bash (`$APPDATA` is a backslash path).
- **`/recall` never searched the current repo's `.claude-docs/`** unless a per-repo qmd collection had been registered by hand — yet the protocol sends "which doc has this gotcha?" to `/recall`.

**Added**
- **`bin/recall.sh`** — the whole of `/recall`, as a tested script. Memory section through qmd when installed (BM25, `--hybrid`, `-c`), otherwise through ripgrep or plain grep with a ranking (files matching more query words first; curated memory before verbatim transcripts). Repo-docs section — `.claude-docs/`, `CLAUDE.md`, `AGENTS.md` — every time. `--here` scopes memory to the current project. A stale index (last completed refresh older than 6 h) is refreshed inline. **qmd is now optional.**
- **`logs/recall-misses.log`** — every query that found nothing anywhere: what memory was asked for and did not have. Also journaled as `Recall empty` (shown by `doctor.sh` as information, not as a fault).
- **`./install.sh --native-memory=off`** — writes `"autoMemoryEnabled": false` to `settings.json` (backup kept). Claude Code's built-in auto memory shares `projects/<slug>/memory/` with this protocol and loads its own index and instructions; the installer never touches the switch without the flag, and prints the state either way. New INSTALL.md section explains the trade-off (subagent `memory:` stops working when it is off).
- **`doctor.sh`**: *Index refresh* (a kick-off that never completed) and *Native auto memory* (on/off) sections.
- **`/memstat --refresh`** — rebuilds the BM25 index and the vectors; REFRESH now shows kick-off *and* completion.
- **Git worktrees**: in a linked worktree `project.md` resolves to the main checkout's project directory (project knowledge belongs to the repository); `SESSION.md` stays per worktree.
- Tests: 148 → 181. New `tests/recall.bats` and `tests/memstat.bats`; the background block is tested against a qmd stub, waiting for its completion stamp.

**Removed**
- **`/memory` command.** The name is a Claude Code built-in (edit CLAUDE.md files, toggle native auto memory). Its remaining job — index refresh — moved to `/memstat --refresh`. On upgrade the installer moves our old `~/.claude/commands/memory.md` to a `.bak-<timestamp>` file (only if it carries our heading; a user's own file of that name is left alone).

**Changed**
- `memstat.sh`: BSD/macOS `stat` fallback for log ages. `commands/memstat.md` no longer describes one particular machine's GPU.
- Unknown `install.sh` arguments are rejected (exit 2) instead of ignored.
- `recall.sh`: unused loop variable removed (shellcheck SC2034 — the first CI run of this release stopped there, before the tests).

**Upgrade notes**
- `bash ~/.claude/bin/update.sh`, then `bash ~/.claude/bin/doctor.sh`. The first session start (or the first `/recall`) after upgrading rebuilds the index; expect one slower call.
- Transcript export now actually runs: `memory/raw/transcripts/` will start filling (30-day rolling window; opt out with `touch ~/.claude/.transcript-export-disabled`).

## v6.20.0 — 2026-11-18 — compaction path: deterministic checkpoint + re-injection

The compaction story in the README described a sequence Claude Code does not provide. This release replaces it with one that needs no cooperation from the model.

**Fixed**
- **The PreCompact "flush reminder" reached nobody.** The hook printed a JSON `systemMessage` asking the model to update SESSION.md before compaction. Per the hooks reference, compaction starts as soon as the hook returns (the model gets no turn), and Claude Code *discards* a PreCompact hook's `systemMessage`; the only output channel is plain stdout, which goes to the summarizer. `pre-compact.sh` now does what it can actually do: it writes a checkpoint and prints plain-text instructions for the summary (keep recent user messages, identifiers, decisions with rationale and the next step verbatim; never reproduce `<private>` content).
- **PROTOCOL rule 5 ("PreCompact = mandatory flush") was unfulfillable** and is rewritten: compaction gives no warning, so SESSION.md must already be current; the announced-compact checkpoint ritual stays for the one case where the model does get a turn.

**Added**
- **`bin/compact-snapshot.sh`** → `memory/compact-snapshot.md`, written by PreCompact and replaced at every compaction: the last 5 user turns **verbatim** (tool results, meta lines, subagent prompts and system reminders skipped; `<private>` stripped; nothing captured for a `.claude-private` project) plus branch / HEAD / uncommitted count. Only for projects that already keep a SESSION.md. Tunable via `COMPACT_SNAPSHOT_TURNS` / `COMPACT_SNAPSHOT_TURN_CHARS`.
- **Post-compaction re-injection.** SessionStart runs again after compaction (`source: compact`); the hook now inlines SESSION.md (up to 5,000 chars) and the snapshot (up to 2,200) so state returns without a tool call. Budgeted against Claude Code's 10,000-character hook-context cap: the snapshot is shed first, and when even SESSION.md does not fit the model is told to read both files — never an overflow that Claude Code would cut to a 2,000-character preview.
- **`<memory-record>` frame** around everything re-injected: it states that this is a record of past work to verify against the code, not a new instruction, and that only `# State → next` says what was planned. `transcript-export.sh` strips the frame, so injected state is never indexed by `/recall` as conversation.
- **`doctor.sh`** reports a non-canonical memory directory that has no twin (a name Claude Code would never produce), with the name to rename it to.
- Outcome journal: PreCompact records `snapshot=ok turns=N`; "zero turns with a transcript on hand" is `degraded` (this is how transcript-format drift will surface). SessionStart records `source=` and `inject=`.
- Tests: 127 → 148.

**Changed**
- If the inlined record breaks the JSON envelope (invalid UTF-8, stray control characters), the hook re-emits without it instead of falling back to the bare error message — the protocol context is never traded for the record.
- `pre-compact.sh` no longer carries the compression rule (it was addressed to a reader that never saw it); `session-start.sh` still injects it.

**Not done, on purpose**
- A PostCompact hook that saves `compact_summary`: the docs give no version for the event and do not say how an unknown event name in `settings.json` is treated by older Claude Code — registering it for everyone is not worth the risk for a file the transcript already contains. Tracked in IDEAS.md.

**Known limits**
- The transcript `.jsonl` format is internal to Claude Code and written asynchronously: the snapshot may miss the very last turn, and a format change would empty it (visible as `degraded` in `doctor.sh`).
- The PreCompact / SessionStart contracts are taken from the documentation; this repo's tests cover our side, not a live compaction.

## v6.19.0 — 2026-11-18 — reliability: project directory, PostToolUse, hook outcomes

A review of the hooks against a long-lived install: several mechanisms were working differently from what the README described, and none of it showed up as an error.

**Fixed**
- **One project, two memory directories.** The SessionStart context told the model to *derive* the project slug from a prose rule. Models get it wrong (keep an underscore, drop a dash), so SESSION.md ended up in a directory the hooks never read — staleness, cwd-mismatch and size checks and auto-capture silently saw nothing. Separately, `bin/lib/slug.sh` mapped only `/` and `_`, while Claude Code replaces **every** non-alphanumeric character of the native cwd with `-` (spaces, dots, non-ASCII) and keeps the leading `-` of a unix path — so on Linux/macOS, and on any Windows path with a dot or a space, the computed directory was not Claude Code's; transcript export found nothing there. New `_resolve_project`: the slug is the parent directory of `transcript_path` from hook stdin (exact), then the corrected formula, then the old formula's directory if it is the only one holding a SESSION.md (an upgrade never hides existing memory). The hook now injects the **absolute paths** of SESSION.md and project.md; PROTOCOL.md, `/session-end`, `/recall --here` and INSTALL.md no longer ask anyone to compute a slug.
- **PostToolUse never captured a commit message.** The subject was parsed out of the command text with `grep -oP`; under the hook's locale `grep -P` exits with an error, stderr was discarded, and every line fell back to `(see git log)`. Heredoc-style commits would have yielded `$(cat <<` anyway. The command text is now only a trigger — the evidence is `git log -1`: a commit made minutes ago whose sha was not captured before. A command that merely mentions `git commit` (`grep "git commit" docs/`) no longer produces a false entry.
- **PostToolUse ran a JSON parser on every tool call.** Matcher was `*`, and the script probed python3/node before looking at the event. Now: matcher `Bash|PowerShell|Write|Edit|MultiEdit` + `async: true` in `settings.snippet.json`, and two pure-bash gates inside the script that exit before any interpreter starts (so installs still on the old matcher benefit too).
- **Doc edits on Windows, and all `Edit`s, were not captured.** Only `Write` was matched, and only forward-slash paths. `Edit` / `MultiEdit` are now included, backslash paths are normalized, the PowerShell tool is recognized for commits, and an identical capture line is never appended twice.
- **A closed session raised "SESSION.md is stale — continue or reset?".** `status: done` sessions are old by design. `session-start.sh` and `vault-doctor.sh` (incl. `--fix`) now skip them; flat and metadata-nested frontmatter both tested.
- **This repo's own doc index was dead.** `CLAUDE.md` linked to three `.claude-docs` files that did not exist, the directory sat in `.gitignore`, and `vault-doctor` reported "All relative links resolve" because it never looked at `CLAUDE.md`. `.claude-docs/` is now tracked (`architecture.md` written, `index.md` generated by `gen-index.sh`), and `vault-doctor.sh` validates the links in the repo's `CLAUDE.md` — a dead row is a hard failure.

**Added**
- **Hook outcome journal** — `bin/lib/diag.sh` → `~/.claude/debug/hook-diag.jsonl`, one line per meaningful hook run: `ok` / `degraded` / `failed` + a short note (`slug=transcript`, `legacy-slug-dir`, `grep-fallback-parser`, `json-fallback`, …). Rotated with `hook-trace.log`. Hooks fail open, so until now a feature that fell back on every run was invisible.
- **`doctor.sh`: two new sections** — *Memory directories* (twin directories: a `memory/` folder without transcripts whose name normalizes to another project directory; report only, never merged automatically) and *Hook outcomes (last 7 days)*.
- **Settings migration** — `merge-settings.sh` gained a sync pass: a hook group holding exactly one hook, ours, takes `matcher` and missing hook keys from the snippet (dedup is by command, so a changed matcher would otherwise never reach an existing install). Groups combined with other hooks are untouched. Exit code 10 = already up to date, nothing written, no backup. `install.sh` now always runs the merge.
- **Tests: 87 → 127.** New `tests/slug.bats`; commit capture is tested against a real repository and asserts the captured subject; settings migration from the previous shape; twin detection; `status: done`; CLAUDE.md link check; journal lines.

**Removed**
- **`/memory auto on|off`.** The toggle wrote `~/.claude/.memory-auto`, a global flag no hook read — it held only while the command text was still in context — and the mode contradicted explicit promotion. `/memory` keeps `status` and `refresh`. A leftover flag file is harmless and can be deleted.

**Changed**
- `/recall` examples in README and `commands/recall.md` replaced with invented ones.
- Session-start reads hook stdin without blocking (`read -t`, skipped on a terminal); `doctor.sh` runs its self-test with `</dev/null`.
- `doctor.sh`: shellcheck `disable` directive placed on the command that actually references the sourced variable (the first CI run of this release failed on SC2154 before reaching the tests).

**Upgrade notes**
- Run `bash ~/.claude/bin/update.sh` (or `./install.sh`): the PostToolUse matcher is migrated in `settings.json` with a backup.
- Then `bash ~/.claude/bin/doctor.sh` → *Memory directories*. Twins are reported, not merged — when both directories hold a SESSION.md, compare them and keep one.

## v6.18.1 — 2026-07-07 — release badges + backfilled git tags

**Added**
- **README release + CI badges** — `shields.io` latest-release badge (links to `/releases/latest`) and the GitHub Actions CI status badge, at the top of README.

**Changed**
- **Backfilled annotated git tags `v6.3.0`–`v6.17.1`** (20 tags) at their historical version commits, tagger date set to each commit's date. The repo previously tagged only through `v6.2.4`; every CHANGELOG version now has a matching tag on the remote. No code change.

## v6.18.0 — 2026-07-07 — compression rule covers project.md

**Changed**
- **Compression instruction widened from SESSION.md to all agent-only memory.** `project.md` (L1-fallback, incl. `## Timeline` lines) loads on every session start for slug-matched projects — same "read by agents, not humans" economics as SESSION.md, but the caveman-notation rule never covered it. Both hooks now say so: `session-start.sh` compress note (enabled + disabled branches) and `pre-compact.sh` rule 2; PROTOCOL.md rule 4 scopes the default prose accordingly (still within the ≤150-line cap); the fallback template's header comment states the prose style. Flag names (`CLAUDE_SESSION_COMPRESS`, `.session-compress-disabled`) and the `SESSION COMPRESSION:` label prefix are unchanged — existing installs and toggles keep working. Wording-only change: no flags, JSON shape, or exit codes touched.

**Added**
- **`tests/pre-compact.bats`** — first coverage for the PreCompact hook: enabled/disabled rule wording + valid-JSON output. `session-start.bats` compression tests now also assert the unique phrase `agent-only memory prose` (a bare `project.md` substring would false-pass — the hook's base context already mentions the file).

## v6.17.1 — 2026-07-06 — Windows JSON-parser + MCP-recall footguns

**Fixed**
- **CI was red on both OS since v6.17.0 — a bats teardown footgun, not product code.** `tests/codemap.bats` skips when `ctags`/`ripgrep` are absent (the case on GitHub runners), but its `teardown` ended with `[[ -n "${FIX:-}" ]] && rm -rf "$FIX"` — with `FIX` unset on a skipped test the `&&` chain's exit status is 1, and bats fails any test whose teardown returns non-zero. So every skipped codemap test reported `not ok`. Local runs passed because the maintainer's machine has ctags (tests ran, `FIX` set). Fixed with an explicit `return 0` in teardown (same guard added to the new `tests/mcp-recall.bats`). Lesson filed in gotchas.md.
- **`bin/mcp-recall.mjs` `search_memory` always failed on Windows with "qmd not found on PATH".** The npm-installed `qmd` on PATH is a shim (`qmd` + `qmd.cmd`), not a real exe; Node's `execFile("qmd", …)` can't spawn it (no PATHEXT resolution, and a `.cmd` needs a shell — unsafe with a free-text query), so it `ENOENT`ed and the tool misreported qmd as absent even though `command -v qmd` succeeded. New `resolveQmd()` locates qmd's JS entry (`node_modules/@tobilu/qmd/bin/qmd`) beside the shim and runs it with the server's own `node` — no shell, argv stays safe. Honors a `QMD_BIN` override; falls back to a real `qmd.exe` on PATH; unchanged on macOS/Linux. `get_identity` was unaffected.
- **`python3` execution-alias stub on Win11 silently disabled JSON validation + auto-capture.** Windows 11 ships a `python3` stub at `%LOCALAPPDATA%\Microsoft\WindowsApps\python3` (enabled by default) that satisfies `command -v python3` but, when run, prints "Python was not found…" and exits 49. Every parser chain in the repo selected its interpreter with `command -v <tool> >/dev/null` — presence, not function — so on a stock Win11 box it picked the stub, ran it, got rc 49, and declared valid JSON invalid. Fallout: `doctor.sh` self-test FAILED, `settings.json` reported "not validated", and **every SessionStart discarded its rich memory-protocol context for a minimal safe fallback** (logged as `JSON validation failed, using safe fallback` in `hook-trace.log`) — `node`, which works, was never reached because it sat in an `elif`. This was live on the maintainer's machine, caught by the v6.17.0 dynamic self-test.
- **Detection now probes that the interpreter actually runs.** New `_cmd_runs` (present *and* executes a no-op) + `_json_parser` (first working parser) helpers in `bin/lib/validate-json.sh`; all call sites routed through them: `validate-json.sh`, `hooks/post-tool-use.sh`, `bin/merge-settings.sh`, `bin/doctor.sh`, `bin/transcript-export.sh`, `bin/uninstall.sh` (`install.sh` inherits it via `_validate_json_file`). `doctor.sh` also now flags an on-PATH-but-non-running `python3` explicitly instead of mislabeling it "no parser found".

## v6.17.0 — 2026-07-05 — content-health tooling, uninstall, install hygiene

All eighteen M-priority backlog items shipped in one sweep (the sole M/L item —
a bundled ONNX embedder to replace `qmd` — stays deferred; it needs native
bindings + cross-platform validation and doesn't belong in a batch). One real,
still-live bug surfaced and was fixed along the way (see **Fixed**).

**Added**
- **`bin/vault-doctor.sh` — memory content health** (complements `doctor.sh`, which checks the *install*): mechanical, no-LLM checks over memory *content* — IDENTITY.md over the 25-line cap, oversize SESSION.md, stale sessions (`--stale-days`, default 30), transcript-export retention, and — when run inside a repo — `.claude-docs/` missing frontmatter, orphaned docs, and broken relative links. `--fix` wipes stale SESSION.md files to a blank template (preserving `cwd:`, backup kept). Absorbs the old "SESSION cleanup cron" idea as its stale-session check.
- **`bin/gen-index.sh` — routing-table generator**: regenerates `.claude-docs/index.md` from each doc's `description:` frontmatter (falls back to first heading, then filename). Only the region between `AUTO-INDEX` markers is rewritten; a MANUAL block of hand-written notes is preserved. An existing markerless `index.md` is **never clobbered** — the script refuses and prints the two marker lines to add (or `--force` to scaffold). `--check` exits non-zero when a doc was added/removed without regenerating (wire it into a project's CI). Every shipped `.claude-docs/*.md` template gained a `description:` field.
- **`bin/uninstall.sh` — clean removal**: strips *only our* hook commands from `settings.json` (foreign tools' hooks + other keys preserved), removes hooks/commands/bin/libs/templates/protocol/markers, and **never touches** `memory/IDENTITY.md` or `projects/` (your data). `--dry-run` + `--yes`. Backs up `settings.json` first. New **Uninstall** section in INSTALL.md.
- **`/session-end` slash command**: enforces the task-wrap-up ritual — distil high-signal SESSION.md content to its permanent layer (gotchas/architecture/conventions/CLAUDE.md/IDENTITY/project.md, in-repo beats account-local), append one `## Timeline` line to project.md, confirm what was promoted, then wipe SESSION.md to a clean template. Never commits; repo-file promotions are proposed for the user to commit.
- **`bin/lib/validate-json.sh` — shared JSON validator** (`python3 → node → jq`): the validation chain that was copy-pasted into `install.sh`, `doctor.sh`, `merge-settings.sh`, and `session-start.sh` is now one sourced library (`_validate_json_stream` / `_validate_json_file`). All four call sites refactored onto it.
- **`doctor.sh` install-health checks**: duplicate hook registration (same command wired twice for one event = double token cost + execution), CRLF line endings in installed scripts, and a **dynamic self-test** that runs the *installed* `session-start.sh` + `post-tool-use.sh` in a throwaway home and asserts exit 0 + valid JSON — catches a broken runtime copy (bad merge, partial install) that static checks miss.
- **`session-start.sh` nudges**: SESSION.md size warning (>4 KB — it re-loads in full on every compact), version-drift nudge (weekly-debounced; compares `.memory-version` against the source CHANGELOG head, `sort -V` forward-only so dev machines aren't nudged backwards), and a stronger "add `last_updated:` NOW" imperative when the marker is missing. `hook-trace.log` now self-rotates (daily-debounced, last 2000 lines) so it stops growing unbounded.
- **`/onboard-memory` business-flow section**: app projects now get a `## Business flows` block tracing 1–3 primary domain processes end-to-end (e.g. `checkout: cart → payment → order → fulfillment`) — *what the product does*, beyond the technical layer view. Skipped for libraries / CLIs / tooling.
- **Test suite grew 29 → 78 bats cases**: new `codemap.bats` (skips without ctags/rg), `doctor.bats` (dup-hook, CRLF, self-test, broken-runtime), `migrate.bats` (Pass A + Pass B), `gen-index.bats`, `vault-doctor.bats`, plus session-start coverage for the new nudges and a metadata-nested `last_updated` case (completes the flat + nested frontmatter matrix). Repo-local `.githooks/pre-commit` (opt-in via `git config core.hooksPath .githooks`) runs bats + nudges on a missing CHANGELOG entry.

**Fixed**
- **`migrate.sh` Pass B was *still* dead after v6.16.0**: the marker regex used `\<!--`, but in ERE (glibc) `\<` is a **word-boundary anchor**, not a literal `<` — so it never matched an `<!-- last_updated: … -->` marker and no file was ever migrated. v6.16.0 fixed the `local`-under-`set -e` abort but not this; the new `migrate.bats` caught it immediately. Both regexes now use a literal `<`.

**Changed**
- **Indexer-frontmatter bug class closed by audit, not just patches**: confirmed only `session-start.sh` + `doctor.sh` (+ the new `vault-doctor.sh`/`gen-index.sh` via a shared `_fm_get` idiom) read frontmatter *scalars*, and all use the whitespace-tolerant `^[[:space:]]*key:` form. `migrate.sh` (line-1 HTML only) and `memstat.sh` (reads no memory files) are provably unaffected. Documented as the canonical answer in `gotchas.md`, with the both-formats test matrix locking it in.

## v6.16.0 — 2026-07-05 — token-budget split, verbatim recall layer, MCP, fact lifecycle

All five H-priority backlog items shipped (from the analysis session vs smixs/iva memory architecture).

**Added**
- **`PROTOCOL.md` — slim always-loaded protocol core (~150 lines)**: the ~320-line protocol cost ~9k tokens in *every* session of *every* project, and loaded **twice** (~18k) inside this repo because the repo's `CLAUDE.md` was a full copy. The core (layers, rules, session-start ritual, SESSION.md template, tools) now installs to `~/.claude/CLAUDE.md`; fat reference sections moved to on-demand docs `templates/protocol/{workflows,knowledge-store,obsidian}.md` (installed to `~/.claude/templates/protocol/`). This repo's `CLAUDE.md` is now a thin dev entry point — no protocol copy.
- **Verbatim transcript export (`bin/transcript-export.sh`)**: SessionStart exports Claude Code's own `.jsonl` session transcripts to searchable markdown under `memory/raw/transcripts/` (incremental, debounced with the qmd refresh, background). Closes the biggest data-loss hole: context the model never wrote to SESSION.md used to die at compact — now `/recall` can quote past conversations verbatim. Privacy: `<private>` blocks stripped, projects with `.claude-private` skipped entirely, opt-out flag `~/.claude/.transcript-export-disabled`, 30-day rolling retention (`TRANSCRIPT_KEEP_DAYS`), 300 KB size cap (`TRANSCRIPT_MAX_BYTES`). python3 → node parser fallback; 5 bats cases.
- **MCP server `bin/mcp-recall.mjs`** (zero dependencies, stdio, no daemon): exposes `search_memory(query, limit?, collection?)` (BM25 via `qmd search`) and `get_identity()` to subagents, task runners and headless `claude -p` — contexts that cannot call slash commands. Register: `claude mcp add --scope user memory-recall -- node ~/.claude/bin/mcp-recall.mjs`.
- **Fact lifecycle for gotchas/decisions**: `confidence: verified|inferred` tag (assert vs hedge) and SUPERSEDE semantics — outdated facts get `status: superseded` + a dated `## History` line instead of silent deletion/rewrite. Top of file = current truth, History = trail. Wired into the protocol (rule 7), the gotchas template, and `/onboard-memory` (onboard-generated entries start as `inferred`).
- **Distillation timeline**: task wrap-up now appends one line `- YYYY-MM-DD: <task> — <outcome>` to `## Timeline` in `project.md` before wiping SESSION.md — answers "what did I do on this project in May" without resurrecting a journal layer.
- **shellcheck in CI** (ubuntu job, `-S warning`, all shell scripts) + full cleanup of existing findings.

**Fixed**
- **`migrate.sh` Pass B was completely dead**: `local` used at top level (outside any function) errors on every file iteration, and under `set -e` aborted the script on the first candidate file — HTML-comment → YAML frontmatter migration never ran. Found by the new shellcheck pass (SC2168).

**Changed**
- `session-start.sh`: slug computed before the background block (transcript export needs it); export runs before `qmd update` so fresh exports land in the same index refresh.
- `install.sh` "Next steps" now prints the ready-to-paste `claude mcp add` command when `memory-recall` is not yet registered in `~/.claude.json` (registration stays opt-in); same step added to README quick start.
- tests: 38 cases (+5 transcript-export); shellcheck directives documented inline where variables are set by sourced libraries.

## v6.15.1 — 2026-06-11 — install/update logic audit fixes

Re-verification of the install/update path with live scenarios in isolated environments surfaced one high-impact detection bug and several smaller issues.

**Fixed**
- **False "all hooks present" silently skipped hook registration** (`install.sh`): hook detection grepped for the event *name* (`"SessionStart"`), so a settings.json that already had *another tool's* hooks on the same events made the installer believe memory hooks were registered — they never were, and the whole protocol stayed dead with zero errors. Detection now greps for our actual hook commands (`hooks/session-start.sh` etc.); `merge-settings.sh` dedups by command, so foreign hooks and ours coexist. Regression-tested.
- **`update.sh --dry-run` mutated the source repo**: it ran `git pull` unconditionally despite promising "write nothing". Dry-run now does `fetch` + pending-commit preview only; the pull happens only on a real run. Regression-tested (HEAD and `.memory-version` asserted unchanged).
- **`merge-settings.sh` jq-only path wrote unvalidated output**: the validation chain only knew python3/node, but the jq merge path runs precisely when those are absent. jq added as a third validator.
- **Unmatched template glob could abort install**: `templates/repo/.claude-docs/*.md` loop now skips non-existent matches (broken/partial archive) instead of crashing under `set -e`.

**Changed**
- Stale descriptions fixed: `install.sh` header and INSTALL.md claimed the installer "prints merge instructions" — it auto-merges since v6.7.0. INSTALL.md gained an "Updating an existing install" section (update.sh was documented only in README) and a custom-`CLAUDE_HOME` caveat (snippet hook paths always point to `~/.claude/`). "Next steps" numbering no longer starts at "2."; quoting nit in the executable check.
- tests/: +4 cases (foreign-hooks merge regression, fresh-install hook commands, update.sh dry-run purity) — suite now 33.

## v6.15.0 — 2026-06-10 — bug-fix sweep + bats test suite + CI

Full project audit: 6 confirmed bugs fixed (two of them silently broke shipped features), installer completeness restored, docs drift cleaned, and the long-planned test suite landed.

**Fixed**
- **`onboard-report.sh` printf leading-dash crash** (lines 145/179): `printf '- %s\n'` was parsed as an option → exit 2 under `set -euo pipefail` killed sections 4/6–10 on any repo with a `.gitignore` or Makefile. Now `printf -- '- %s\n'`. Gotcha documented; regression-tested.
- **Multiline `<private>` blocks leaked past privacy redaction** (`session-start.sh`): single-line sed couldn't strip blocks spanning lines. Now perl `-0pe 's/<private>.*?<\/private>//gs'` (non-greedy, multiline); sed fallback + trace warning when perl is absent. Non-portable `grep -qP` probe removed.
- **`codemap.sh def`/`callees` returned nothing for any symbol**: v6.7.0's `grep -F "^sym\t"` made `^` a literal character — matched nothing, silently. Replaced with awk exact first-field compare (anchored AND regex-safe). `callers` now escapes regex metachars in the symbol name; `.sh` files added to the tags staleness check.
- **`install.sh` missing files**: `bin/memstat.sh` was never installed (→ `/memstat` broken on fresh installs) and `commands/migrate-legacy-memory.md` was never installed despite being documented. Both added.
- **`post-tool-use.sh` operator precedence**: `A && B || C` made any tool writing a file named `CLAUDE.md` match the L1a capture; parenthesized so only `Write` matches.
- **Stale qmd lock could disable index refresh forever**: a crash between mkdir-lock and rmdir left the lock in place and every later session silently skipped `qmd update`. Locks older than 10 minutes are now removed at SessionStart.
- **CWD mismatch detection dead on indexer-rewritten SESSION.md**: Claude Code's memory indexer re-nests frontmatter under `metadata:` (fields get indented), so the anchored `^cwd:` lookups in `session-start.sh` and `doctor.sh` stopped matching. Frontmatter lookups now allow leading whitespace. Gotcha documented; regression-tested.

**Added**
- **bats-core test suite** (`tests/`, 29 cases): session-start (staleness, CWD mismatch, privacy redaction incl. multiline + non-greedy, compression flag, JSON validity), post-tool-use (capture patterns + precedence regression), onboard-report (printf regression, full render on fixture repo), install.sh completeness sanity (every repo command/script/hook must appear in `--dry-run` output — catches the `/memstat` bug class).
- **GitHub Actions CI** (`.github/workflows/ci.yml`): ubuntu + windows (Git Bash — primary platform), `bash -n` on all scripts + `bats tests/`.
- **`bin/lib/paths.sh`** — shared `_add_path`/`_augment_node_path` (was duplicated in session-start.sh and memstat.sh).
- **Templates installed to `~/.claude/templates/`** — CLAUDE.md referenced a phantom `~/.claude/dist/claude-memory-3layer/templates/` path that nothing created; install.sh now copies `templates/` and the protocol references the real location.

**Changed**
- README: `/memstat` documented in Tools; repo layout completed (`bin/memstat.sh`, `bin/lib/paths.sh`, `migrate.sh`, `commands/migrate-legacy-memory.md`). INSTALL.md "Files in this archive" completed. IDEAS.md: shipped items deduplicated out of the backlog; new deferred items recorded (shared validate-json lib, BSD stat fallback, merge-settings dedup, codemap test coverage); post-release +7 audit-inspired items (shellcheck CI, doctor dynamic self-test, CRLF check for installed hooks, hook-trace.log rotation, version-drift nudge, indexer-frontmatter decision, repo pre-commit hook).

## v6.14.0 — 2026-06-07 — rename /onboard → /onboard-memory

The onboarding slash command is renamed to avoid collision with other tools' generic `/onboard` and to read clearly in the command list.

**Changed**
- **`/onboard` → `/onboard-memory`** — command file renamed `commands/onboard.md` → `commands/onboard-memory.md`; invocation self-references and headings updated. `install.sh` installs the new filename. Backend `bin/onboard-report.sh` and the `.onboard-rev` marker are unchanged (internal names). README + IDEAS updated to the new invocation.
- **Note for existing installs:** re-run `./install.sh`, then delete the stale `~/.claude/commands/onboard.md` (installer adds the new command but does not remove the old name).

## v6.13.0 — 2026-05-29 — /onboard: evolutionary update (incremental re-onboard, no data loss)

`/onboard` is now **idempotent-friendly**: re-running it on a project that was already onboarded patches the existing memory instead of overwriting it. Hand-edits survive. (Implements deferred idea D.)

**Added**
- **Onboard revision marker** — `/onboard` writes `.claude-docs/.onboard-rev` (git-tracked: `rev` + `date`) at the end of every run (`commands/onboard.md` Step 5).
- **Delta-aware report** (`bin/onboard-report.sh`, new section 0). If the marker exists → **UPDATE mode**: emits commits (`git log rev..HEAD`), changed files (`git diff rev --stat`), and heuristic **stale-doc hints** (changed deps → architecture.md, test files → conventions.md, CI → conventions/architecture, docs → all). No marker → **FIRST RUN** banner. Guards against rebase/shallow/non-git (falls back to full refresh but still preserves hand-edits). Safe under `set -euo pipefail`.
- **UPDATE path in `/onboard`** (`commands/onboard.md`). New "Mode" section + Step 3 update path: read existing docs first, patch only what the delta implies, additive by default, loss-aversion rule ("when unsure whether a line is a hand-edit worth keeping — keep it"). Self-review gains a "(UPDATE) no content lost" check (diff against pre-existing docs; every removal must be justified). Step 4 report becomes a changelog in update mode.

## v6.12.0 — 2026-05-29 — /onboard: layers, guided tour, symbol outline, self-review

Concepts ported from [Understand-Anything](https://github.com/Lum1104/Understand-Anything) (a heavy Tree-sitter + knowledge-graph plugin) — adapted as lightweight markdown/bash, no new infrastructure.

**Added**
- **Architecture-layer classification** (`commands/onboard.md`). Step 2 now classifies every top-level dir/module into a layer (API / Service / Data / UI / Utility); `architecture.md` gets a **Layers** table. Analog of their `architecture-analyzer`.
- **Guided tour / reading order** (`commands/onboard.md`). Step 2 derives a dependency-ordered learning path (entry point → core deps → leaf utilities, 5–10 stops); `architecture.md` gets a **Reading order (start here)** section. Analog of their `tour-builder`.
- **Symbol outline in onboard report** (`bin/onboard-report.sh`). New section 5 calls the existing `bin/codemap.sh outline` (universal-ctags + ripgrep) to feed real class/function structure into `/onboard`. Degrades gracefully to a skip note when ctags/ripgrep aren't installed (guarded against `set -euo pipefail`). Sections 5–9 renumbered to 6–10.
- **Self-review step** (`commands/onboard.md`, new Step 3.5). Before reporting, validates: doc-index links resolve, no fabricated content, sections complete, `CLAUDE.md` ≤60 lines, layers + reading order present. Analog of their `graph-reviewer`.

**Fixed**
- `commands/onboard.md` Step 1 description was stale (said docs read "up to 3 key files") — the 3-file cap was removed in v6.11.0. Now describes full-capture + symbol outline.

## v6.11.1 — 2026-05-29 — Fix false "settings.json invalid JSON" on Windows

**Fixed**
- **`install.sh` + `bin/doctor.sh` JSON validation.** Both reported `✗ settings.json invalid JSON` on Windows Git Bash even when the file was valid. Cause: validators passed the MSYS path (`/c/Users/…/settings.json`) as a string arg to Windows-native `node`/`python3`, which cannot resolve `/c/...` → `ENOENT` → false failure. Fix: pipe the file through `cat` into the interpreter's stdin (`readFileSync(0)` / `sys.stdin`) so the interpreter never touches the path; bash resolves it for `cat`. Cross-platform. Documented in `.claude-docs/gotchas.md`.

## v6.11.0 — 2026-05-29 — /onboard: full-capture, no truncation

**Changed**
- **`bin/onboard-report.sh` — maximal first-run capture.** First `/onboard` no longer truncates source material (later sessions run from memory, so the one-time token cost is worth it):
  - **docs/ files**: removed the `architect|overview|design|setup|install|…` filename regex filter — every `*.md` in docs folders is now read, not just name-matched ones (`api_public.md`, `database.md`, `parsing_vk.md` were silently skipped before).
  - **docs/ file count**: removed the 3-file cap — all matched docs are read.
  - **docs/ file body**: `head -80` → `cat` (full file).
  - **README**: `head -120` → `cat` (full file); dropped the "_(truncated at N lines)_" note.
  - **Stack files** (`package.json`, `pyproject.toml`, …): `head -60` → `cat` (full file — extras/scripts/tool-config no longer cut off).

## v6.10.1 — 2026-05-27 — /onboard: include project docs in scan

**Changed**
- **`bin/onboard-report.sh`**: new section 2 "Project documentation" — reads README (up to 120 lines), CONTRIBUTING, and up to 3 architecture/overview/setup files from `docs/` / `doc/` / `documentation/` / `wiki/` folders. Also lists all `.md`/`.rst`/`.txt` files in docs folders. Remaining sections renumbered 3–9.
- **`commands/onboard.md`**: Step 1 updated to describe that docs are now in the report (no more manual "also read"). Step 2 adds explicit instructions to use README/docs for architecture pattern and CONTRIBUTING.md for conventions.

## v6.10.0 — 2026-05-27 — /onboard command + onboard-report.sh

**Added**
- **`/onboard` slash command** (`commands/onboard.md`). Bootstraps Claude Code memory for an existing project in 4 steps: run `onboard-report.sh`, analyse output, create `CLAUDE.md` + `.claude-docs/` scaffold (architecture, conventions, gotchas, index), report gaps to user. Does not commit — user reviews first.
- **`bin/onboard-report.sh`** — collects raw repo data for `/onboard`: stack files (package.json, composer.json, pyproject.toml…), directory structure, entry points, config files, git log (last 50), most-changed files (last 6 months), FIXME/HACK/WORKAROUND inline comment grep, `@deprecated` markers. Cross-platform (macOS/Linux/Windows Git Bash); gracefully degrades when `tree` is not available.

**Changed**
- `install.sh`: installs `commands/onboard.md` and `bin/onboard-report.sh`.
- `README.md`: `/onboard` added to Tools section; repo layout entries expanded from glob to per-file.

## v6.9.1 — 2026-05-27 — README: scenarios + trigger table

**Changed**
- **README: "Memory in action" section.** Four concrete scenarios with actual file content: cross-session continuity, gotcha discovered, decision with tradeoff, compact/context reset. Includes "what does NOT get saved" list and quick test heuristic.
- **README: model write-trigger table in Hooks section.** Documents what Claude writes automatically beyond the 3 hook-captured events (Decisions, gotchas.md, File map) with explicit trigger criteria per row.

## v6.9.0 — 2026-05-27 — Sharp SESSION.md write triggers

**Changed**
- **`CLAUDE.md` — sharper write-trigger criteria for SESSION.md.** Replaced the vague "after every meaningful action" rule with explicit per-section triggers:
  - `# Decisions`: write when chose X over Y, tried X and failed, discovered constraint, rejected obvious solution intentionally. Skip trivial implementation choices.
  - `# State`: update after each task chunk, on block/unblock, on branch change. Last action + next step only.
  - `# File map`: write for non-obvious source of truth, unexpected file role, non-obvious cross-file dependency. Skip self-evident files.
  - `.claude-docs/gotchas.md`: write immediately (no "запомни") when behavior contradicts intuition/docs, silent failure, platform quirk, "looks right but breaks" / "looks wrong but intentional".
  - Added **quick test**: *"Without this fact, would a future agent make a worse decision or repeat work?"* — yes → write; no → skip.

## v6.8.0 — 2026-05-26 — One-step updater, version tracking

**Added**
- **`bin/update.sh` — one-step updater.** Reads source path from `~/.claude/.memory-source`, does `git pull`, then re-runs `install.sh`. Usage: `~/.claude/bin/update.sh` (or `--dry-run` to preview). Clients no longer need to remember where they cloned the repo.
- **Version tracking in `install.sh`.** After every install/upgrade, writes two files to `$CLAUDE_HOME/`: `.memory-version` (current semver from CHANGELOG.md) and `.memory-source` (absolute path to the source repo). These power `update.sh` and doctor version display.
- **`doctor.sh` section 0 — Version.** Shows installed version and source path. Warns if source directory has moved or either file is missing (guides user to reinstall).

**Changed**
- `install.sh`: installs `bin/update.sh`; writes `.memory-version` + `.memory-source` to `$CLAUDE_HOME/` on every run.
- `bin/doctor.sh`: section numbering shifted (new section 0 prepended); all previous sections unchanged.

## v6.7.0 — 2026-05-26 — DRY slug lib, APPDATA guards, codemap fix, Windows docs, migrate regex

**Added**
- **`bin/lib/slug.sh` — shared slug library.** Extracts the Claude Code project slug + canonical-cwd computation into a single sourced library (`_compute_slug`). All three consumers (session-start, post-tool-use, doctor) now `source "${CLAUDE_HOME}/bin/lib/slug.sh"` instead of duplicating ~12 lines each. Eliminates the drift risk that caused the v6.5.0 slug bug. Installed to `$CLAUDE_HOME/bin/lib/slug.sh`.
- **Windows-specific section in INSTALL.md.** Documents: space-in-username PATH handling, Git Bash backslash-path normalization, PATH precedence (MSVC/MINGW/Cygwin vs Git Bash), MSYS2/Cygwin coexistence, and qmd-not-found diagnositcs.
- **`doctor.sh` PATH spaces check (section 5).** Warns when any PATH entry contains an embedded space — usually caused by a Windows username with spaces. Informational only (bash handles these correctly, but other tools may not).

**Fixed**
- **`${APPDATA:-}` / `${USERPROFILE:-}` guards.** `session-start.sh` runs with `set -u`; the qmd refresh subshell inherits it. On macOS/Linux `$APPDATA` and `$USERPROFILE` are unset, causing `_add_path "$APPDATA/npm"` to throw "unbound variable" and silently kill the qmd update. Fixed with `${APPDATA:-}` / `${USERPROFILE:-}` forms in both `session-start.sh` and `memstat.sh`.
- **`grep -F` for ctags symbol lookup in `codemap.sh`.** The two `grep "^${arg}\t"` calls used ERE, so symbol names containing `.`, `*`, `[`, or other regex metacharacters would produce wrong or empty results silently. Changed to `grep -F` (fixed-string) — ctags symbol names are never regex patterns.
- **`migrate.sh` HTML-comment regex hardened.** Previous regex required no leading whitespace before `<!--` and required a closing `-->` on the same line. Files with `  <!-- last_updated: ... -->` (leading indent) or without a proper closing `-->` were silently skipped. New patterns: allow `^[[:space:]]*\<!--` prefix, require only the ISO timestamp (trailing content ignored). Pattern stored in a variable to prevent bash parser from misinterpreting bare `<` as a comparison operator.

**Changed**
- `install.sh`: creates `$CLAUDE_HOME/bin/lib/` directory; installs `slug.sh`; `chmod +x` covers lib files.
- Inline slug computation removed from `session-start.sh`, `post-tool-use.sh`, `doctor.sh` — replaced with `source + _compute_slug` call.

## v6.6.0 — 2026-05-26 — Private exclusions, JSON validation, atomic qmd, settings merge, Obsidian status

**Added**
- **`.claude-private` glob exclusion.** If `$PWD/.claude-private` exists, SessionStart hook reads it as a list of glob patterns (one per line, `#` comments and blank lines ignored, CRLF-safe) and injects them into `additionalContext`. Model is instructed to treat matching paths as non-existent for all memory and capture purposes. Logged to `hook-trace.log`.
- **Obsidian `dataview` frontmatter for SESSION files.** `status: active` added to SESSION.md YAML template. Distillation step sets `status: done` on task wrap-up. Obsidian users get free session filtering: `dataview TABLE last_updated WHERE status = "active"`.
- **JSON output validation in `session-start.sh`.** After building the final JSON payload, validates it via python3 → node before emitting. On failure, emits a safe error JSON instead of potentially broken output, logs to `hook-trace.log`. Catches exotic Unicode or control characters not handled by `json_escape`.
- **`bin/merge-settings.sh` — programmatic settings merge.** Merges `settings.snippet.json` hooks into an existing `settings.json` without clobbering other keys. Parser chain: python3 → node → jq. python3/node: full dedup (won't add duplicate hook commands within an event already present). jq fallback: adds missing event keys, preserves existing. Validates merged JSON before writing. Backs up target as `.bak-<timestamp>`. `install.sh` now calls this automatically when hooks are missing — no more manual merge instructions.

**Fixed**
- **Race condition on `.qmd-last-refresh` marker.** Replaced non-atomic read→check→spawn pattern with `mkdir`-based atomic lock. Marker is written BEFORE the background qmd process is spawned, so a second parallel SessionStart hook sees the updated marker immediately and skips the duplicate update. No external dependencies (`mkdir` is POSIX atomic on all target filesystems).

**Changed**
- `install.sh`: installs `bin/merge-settings.sh`; calls it automatically when settings.json exists but hooks are missing (replaces manual merge instructions).
- IDEAS.md: 5 shipped items moved to "Already shipped". Removed "cavemem compression" (external dependency, anti-goal) and "file locking for SESSION.md" (proposed flock approach doesn't reliably prevent errors on all platforms) from backlog.

## v6.5.0 — 2026-05-25 — Hook strict mode, jq fallback, slug normalization, capture bugfixes

**Added**
- **`set -euo pipefail` + ERR traps in all three hooks.** Each hook now runs in strict mode. Any unguarded failure emits a fallback JSON/systemMessage instead of producing silence. ERR trap logs `rc` + line number to `hook-trace.log` and exits 0 — hook never blocks session start or tool execution. Intentionally-fallible commands wrapped with `|| true`.
- **`jq` fallback in PostToolUse JSON parser chain.** Parser chain extended to `python3 → node → jq → grep`. The `jq` path handles cases where only `jq` is installed (common on minimal server environments). `doctor.sh` section 6 now reports which parser is active and fails if none of the three robust parsers are available.
- **`doctor.sh` JSON parser section.** New section 6 checks for python3/node/jq; shows which parser PostToolUse will use (highest priority first); emits a `✗` critical failure if only grep fallback is available.

**Fixed**
- **Slug `_` → `-` normalization.** Claude Code converts underscores to hyphens in project slugs (e.g., `llm_projects` → `llm-projects`). All three slug computations (session-start, post-tool-use, doctor) were preserving underscores, causing SESSION.md lookups to silently miss the file on any path containing `_`. Added `slug="${slug//_/-}"` after each slug block.
- **PostToolUse null-byte separator stripped by bash.** Python3 and node paths used `\x00` (null byte) as field separator, but bash `$(...)` command substitutions silently strip null bytes — the `IFS=$'\x00' read` split never fired, leaving all three variables empty and causing the hook to exit without capturing anything. Replaced separator with `\x01` (SOH), which bash preserves.
- **Python3 heredoc vs pipe conflict.** `python3 - <<'PYEOF'` used a heredoc for the script, which consumed stdin — `json.load(sys.stdin)` always received an empty stream and threw `JSONDecodeError`. Switched to `python3 -c '...'` so the pipe delivers `$input` to `sys.stdin` correctly.

**Improved**
- Installed hooks updated to v6.5.0 (copy `hooks/*.sh` + `bin/doctor.sh` to `~/.claude/`).

## v6.4.0 — 2026-05-25 — PostToolUse capture, cwd auto-inject, portability fixes, doctor.sh

**Added**
- **PostToolUse selective auto-capture** (`hooks/post-tool-use.sh`). New hook captures three high-signal patterns and appends one-line entries to SESSION.md automatically: `Bash` with `git commit` (records commit message), `Write` to any `**/CLAUDE.md` (notes L1a update), `Write` to `**/.claude-docs/*.md` (notes L1b update). Everything else silently ignored — explicit-promotion philosophy preserved. JSON parsed via python3 → node → grep fallback chain; silent-fail on all errors.
- **SESSION.md `cwd:` auto-inject.** SessionStart hook now computes canonical cwd once and injects it into every `additionalContext` as a ready-to-paste value (`"Current project cwd: C:/dev/project"`). Eliminates the placeholder that the model previously had to fill from memory and often forgot.
- **`bin/doctor.sh` post-install health check.** Standalone script checking: hook files present + executable + syntax-clean; `settings.json` valid JSON + all three hooks registered; `IDENTITY.md` present and not placeholder; current-project `SESSION.md` has `last_updated` + `cwd` fields; optional tools (qmd, ctags, rg, node, python3). Outputs ✓/✗/? per check; exits 1 on any critical failure (CI-friendly).

**Fixed**
- **BSD `date` portability.** Staleness check used `date -d` (GNU-only). On macOS/BSD it silently returned epoch 0 — staleness detection never fired. Now tries `date -d` first, falls back to `date -j -f "%Y-%m-%dT%H:%M:%SZ"` for BSD.
- **CRLF in privacy redaction.** `sed -i` pattern could silently miss `<private>` blocks if SESSION.md had Windows `\r\n` line endings. Replaced with portable pipeline: `tr -d '\r' | sed 's/...'//g' > tmp && mv` — single pass, no `-i` dialect issues, handles CRLF on all platforms.

**Improved**
- `install.sh` now installs `post-tool-use.sh`, `memstat.md`, `bin/doctor.sh`. Missing-hooks check covers PostToolUse. Pre-flight validation added at end of install: JSON validity of `settings.json`, `bash -n` syntax check for all hooks, executable bit check.
- `settings.snippet.json` updated with PostToolUse hook registration.
- IDEAS.md: 7 newly shipped items marked `[x]`.

## v6.3.0 — 2026-05-25 — Privacy redaction, CWD mismatch, compression toggle + bugfixes

**Added**
- **Privacy redaction via `<private>` tags.** SessionStart hook strips `<private>...</private>` blocks from SESSION.md in-place before injecting context (backup preserved at `SESSION.md.bak`). PreCompact instructs model to strip tags before writing. Defense-in-depth: tagged content removed at session boundary even if model wrote it.
- **CWD mismatch detection.** SessionStart reads `cwd:` from SESSION.md YAML frontmatter. If it doesn't match current project path, injects a hard reset warning — prevents agent from silently continuing the wrong project's task after switching directories. SESSION.md template updated to include `cwd:` field.
- **SESSION.md compression protocol.** PreCompact instructs model to write SESSION.md prose in compressed caveman notation (drop articles/filler, fragments OK, code/paths exact). Reduces context-window cost on every SESSION.md reload.
- **Compression on/off toggle.** Flag file `~/.claude/.session-compress-disabled` (or env var `CLAUDE_SESSION_COMPRESS=0`) disables compression. Both hooks read flag on every fire — no restart needed. Documented in CLAUDE.md Rule 4.
- **IDEAS.md backlog.** Prioritised enhancement backlog: 5 new sections covering hook reliability, concurrency, install/uninstall, SESSION.md lifecycle, and testing/CI. 13 new items with priority×effort ratings and implementation notes.

**Fixed**
- **Hardcoded user paths removed.** `hooks/session-start.sh` had `/c/Users/greev/.claude/` hardcoded in two places (debug log line + SESSION.md path). Broke the system for any user other than the original author. Both replaced with `$CLAUDE_HOME`. `CLAUDE_HOME` assignment moved before first use.
- **Hardcoded paths in command files.** `commands/codemap.md`, `commands/memstat.md`: `/c/Users/greev/.claude/bin/` → `~/.claude/bin/`. `commands/recall.md`, `commands/memory.md`: hardcoded npm PATH examples → `$APPDATA/npm` with explanatory note.

## v6.2.3 — 2026-05-21 — memstat process detection actually works

**Fixed**
- **`/memstat` couldn't see running processes** (always showed "idle" even while `node`/qmd was pegging CPU). Root cause: the PowerShell command was passed inside a bash single-quoted string containing `''node.exe''` — the embedded `''` silently terminates bash quoting, so PowerShell received a mangled command and returned nothing. Rewrote the process query using bash double-quotes with `\"`/`\$` escaping.
- **`running -1s`** — `Get-CimInstance` returns `CreationDate` already as a `[DateTime]`; the code called `ToDateTime()` (a WMI/`Get-WmiObject` idiom) which threw, yielding age -1. Now uses `CreationDate` directly.
- **False "possible stall" warning during model load.** The stall heuristic (>2min running, 0 vector delta) fired during the normal ~30-60s model-load / batch-compute phase when vectors haven't committed yet. Added a CPU-time delta as a second signal: if vectors aren't moving but the process is burning CPU → "working (vectors commit per-batch), not hung"; only flags a real stall when vectors are static AND CPU is idle.

## v6.2.2 — 2026-05-21 — Portable PATH fix (Git Bash) + memstat hardening

**Fixed**
- **PATH normalization on Git Bash.** The portable `_add_path` helper now converts Windows-style paths (`C:\Users\...\npm` with backslashes from `$APPDATA`/`$USERPROFILE`) to unix form before prepending to PATH. Previously these poisoned PATH and `qmd` resolved to a mangled, non-executable path — meaning the SessionStart hook's background `qmd update` and `/memstat`'s status query silently did nothing on a fresh install. Switched from empty `$USER` to `$USERPROFILE`. Affects `hooks/session-start.sh` and `bin/memstat.sh`.
- **`/memstat` honesty when qmd status is unavailable.** Retries once (transient SQLite lock during concurrent `qmd update`), and if still no data, HEALTH reports "index status unknown" instead of falsely claiming "fully embedded".

## v6.2.1 — 2026-05-21 — Hook does FTS-only refresh (no surprise CPU)

**Changed**
- SessionStart hook now runs **only** the lightweight `qmd update` (BM25/FTS rebuild, seconds) in its 6h-debounced background refresh. The heavy `qmd embed` (CPU-bound GGUF vector generation, minutes-long) is **no longer auto-run** — it's manual via `/memory refresh`.
- Rationale: on machines without working GPU acceleration, the background embed pegged CPU for ~30min and surprised users. BM25 (the `/recall` default) doesn't need vectors, so FTS-only auto-refresh keeps search fresh without the CPU cost. Run `/memory refresh` (or `/recall --hybrid` workflows) when you actually want fresh vectors.
- Removed `QMD_LLAMA_GPU` export from the hook (no longer loads models in background).

## v6.2.0 — 2026-05-21 — Memory dispatcher

**Added**
- `bin/memstat.sh` + `/memstat` slash command — a "task manager" for the memory subsystem. Shows:
  - **Processes** — running qmd/ctags processes with PID, RAM, runtime (yellow flag if >30min)
  - **Index** — vectors embedded vs pending, % coverage, per-collection file counts
  - **Refresh** — when the SessionStart hook last refreshed, whether next auto-refresh is due (6h debounce)
  - **Activity** — last line + age of each qmd log
  - **Health** — if an embed is running, samples vector delta over 3s to confirm forward progress; flags possible stall (>2min running, 0 delta) with the PID to kill
  - `--watch [seconds]` for a live auto-refreshing view
- Answers the recurring "why is node.exe eating my CPU and is it stuck?" question. The CPU spikes are the background `qmd embed` launched by the SessionStart hook (6h debounce); on machines without working GPU acceleration it runs CPU-only (~1-3s/chunk, ~30min full re-embed).

## v6.1.0 — 2026-05-19 — Migration tools

**Added**
- `migrate.sh` — mechanical migration of HTML-comment `<!-- last_updated: ISO -->` markers to YAML frontmatter (with `tags:` derived from filename). Auto-detects pre-2026-04-30 legacy directories (`MEMORY.md`, `feedback_*.md`, `project_*.md`, `reference_*.md`) and prints guidance for the AI-synthesis step. `--dry-run` flag for safe preview. Writes `.bak-<timestamp>` for every touched file.
- `commands/migrate-legacy-memory.md` — Claude Code slash command. Spawns an Agent that reads each legacy project directory, synthesizes a single new-format `project.md` per project preserving verbatim technical specificity (reviewer quotes, exact paths, error messages, port/version numbers), and moves originals into `<slug>/memory/legacy/`. Skips projects that already have new-format `project.md`. Non-destructive: only `mv`, never `rm`.
- INSTALL.md: new "Migrating older data" section explaining the two-step path (mechanical → AI synthesis) and when to use each.

## v6.0.1 — 2026-05-19 — Upgrade-safe installer

**Added**
- `install.sh` — idempotent installer. Detects first-install vs upgrade, backs up changed files with `.bak-<timestamp>`, **never overwrites** your `IDENTITY.md` (L0 user data) or `projects/` tree (L1-fallback + L2 sessions). `--dry-run` flag previews changes without writing.
- INSTALL.md: new "Install (or upgrade)" section explaining behaviour per file/dir, rollback recipe, format-compat notes for older installs (HTML-comment `last_updated` markers still work).

**Fixed**
- Manual install path in INSTALL.md guards `cp memory/IDENTITY.md` with a `[ ! -f ... ]` check to prevent silent L0 data loss on upgrade.

**Changed**
- `/recall` default mode flipped to BM25 (`qmd search`), with `--hybrid` flag opt-in for full BM25+vector+rerank. Hybrid requires the full GGUF model bundle loaded and a complete embed index — BM25 covers ~80% of recall queries with zero loading cost.

## v6.0.0 — 2026-05-19 — Initial public release

First public release. Hand-curated, in-repo memory protocol with hybrid retrieval and on-demand symbol map. 100% local. MIT.

## v6 — 2026-05-19 — Retrieval tools (pre-release development log)

**Added**
- `/recall <query>` slash command — hybrid search (BM25 + GGUF embeddings + LLM rerank) over all memory files, backed by [qmd](https://github.com/tobi/qmd)
- `/codemap def|callers|callees|outline <symbol>` — on-demand symbol map for the current repo via universal-ctags + ripgrep; cache in `<repo>/.codemap.tags`
- `/memory status | auto on|off | refresh` — protocol controls and optional auto-capture toggle (off by default)
- `bin/codemap.sh` — portable ctags+rg wrapper, self-locates binaries on Windows (winget paths) / macOS (brew) / Linux (apt)
- SessionStart hook now auto-refreshes the qmd retrieval index in background, debounced 6h

**Changed**
- Knowledge store organization: flat-only rule softened to allow shallow (1-level) folder grouping when a category has 5+ peer files — `protocols/`, `formats/`, `handoffs/` OK; deeper nesting still forbidden. Obsidian tags continue to do the primary categorization.
- Karpathy "LLM-OS" framing added to CLAUDE.md (context = RAM, file system = disk, tools = peripherals)

## v5 — 2026-05-13 — Knowledge store conventions

**Added**
- "Knowledge store organization" section in CLAUDE.md codifying flat + tags + filename-prefix conventions (`protocol_<name>.md`, `format_<name>.md`, `handoff_<topic>.md`)
- `index.md` as the routing source for multi-file knowledge stores
- `raw/` subdirectory convention for non-markdown data dumps
- Rule for when to split single `project.md` into multi-file (>200 lines, ≥3 distinct categories, or cross-file refs needed)

## v4 — 2026-05-07 — In-repo L1 pivot

**Changed**
- L1 split into **L1a** (`<repo>/CLAUDE.md`, thin entry, git-tracked, auto-loaded) + **L1b** (`<repo>/.claude-docs/*.md`, thick lazy-loaded, git-tracked)
- Old account-local `project.md` renamed to **L1-fallback** for repos where in-repo isn't appropriate
- Adopted "midnight server agent test" as the explicit decision rule for layer placement
- Added templates: `templates/repo/CLAUDE.md`, `templates/repo/.claude-docs/{index,gotchas,architecture,conventions}.md`

## v3 — 2026-05-07 — Obsidian compatibility

**Changed**
- HTML-comment `<!-- last_updated: ... -->` migrated to YAML frontmatter with `tags: [memory/l0|l1|l2|repo, ...]`
- StalenessHook regex stays compatible with both formats — no migration needed for existing files

## v2 — 2026-05-05 — Workflow patterns + L1 templates

**Added**
- Workflow patterns: pre-compact checkpoint, post-compact recovery, multi-session handoff, distillation on task wrap-up, bootstrapping in-repo L1
- L1-fallback template with structured sections (Repository, Layout, Stack, Endpoints, Conventions, Known gotchas, Roadmap)
- Rule: "L1 is where grabli live" — non-obvious footguns are the highest-leverage memory

## v1 — 2026-05-05 — Staleness detection + portability

**Added**
- `bin/session-start.sh` staleness check: if `SESSION.md` is >24h old, the hook injects a STALENESS WARNING so the model surfaces it to the user before silently continuing
- Portable hooks (use `$HOME`/`$CLAUDE_HOME` instead of hardcoded paths)
- `templates/` directory with separate `IDENTITY.md`, `project.md` templates for new installs
- Friend-shareable zip packaging
