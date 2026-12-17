# Claude Code 3-Layer Memory System — Installation (v6)

A replacement for Claude Code's default memory system, battle-tested over a few weeks of real use across multiple projects. **v6 adds retrieval tools** (qmd-based hybrid search, universal-ctags symbol map) on top of the curated-markdown core.

## What you get

Three layers with different decay rates and **deliberate placement** — codebase facts live in the repo (with the code, in git), personal/per-task facts live in account-local memory.

| Layer | Path | Git? | Purpose |
|---|---|---|---|
| **L0 Identity** | `~/.claude/memory/IDENTITY.md` | no | who you are, hard preferences, env-wide creds (≤25 lines) |
| **L1a Repo entry** | `<repo>/CLAUDE.md` | **yes** | thin entry point: commands, conventions, **doc index** |
| **L1b Repo docs** | `<repo>/.claude-docs/*.md` | **yes** | thick lazy-loaded: `gotchas.md` (highest leverage), `architecture.md`, `conventions.md`, etc. |
| **L1-fallback** | `~/.claude/projects/<key>/memory/project.md` | no | for projects without a repo, or where in-repo isn't appropriate; keyed by the git remote when there is one |
| **L2 Session** | `~/.claude/projects/<slug>/memory/SESSION.md` | no | per-task working state — survives compact, dies with task |

Five hooks enforce discipline (the first two carry the protocol; README → Hooks describes all of them):
- **SessionStart** — injects protocol reminder; warns if `SESSION.md` is >24h stale (likely from a different task; model must surface this and ask user before continuing)
- **PreCompact** — snapshots the last user turns + git position to `memory/compact-snapshot.md` and gives the summarizer instructions; SessionStart re-injects `SESSION.md` after compaction
- **PostToolUse** — auto-captures new commits and edits of `CLAUDE.md` / `.claude-docs/*.md` into `SESSION.md`
- **UserPromptSubmit** — tells a session that has written nothing to `SESSION.md` by its third request, once
- **PreToolUse** — refuses a write that would put a secret into a memory file

The killer move: **gotchas in L1b** + **verbatim Recent turns in L2**. Future sessions hit the same project foot-guns with a one-line warning waiting; post-compact recovery doesn't lose the user's exact wording. Knowledge that should be team-shared lives in git, not on one developer's laptop.

**Decision rule (the heart of the system):**
> *"Would a server agent at midnight, with no memory and no human, need this?"*
> — yes → in-repo (`<repo>/CLAUDE.md` or `<repo>/.claude-docs/<file>.md`)
> — no → account-local (`~/.claude/memory/...`)

**Obsidian-friendly:** memory files use YAML frontmatter with hierarchical tags (`memory/l0` / `memory/l1` / `memory/l2` / `memory/repo`). Open `~/.claude/` or any repo as a vault and you get graph view + tag filtering. See "Obsidian" section below.

## Requirements

- **bash** (Git Bash on Windows, native on macOS/Linux)
- **GNU `date`** — needed for `date -d <ISO>`. macOS `/usr/bin/date` is BSD and won't work; install `coreutils` (`brew install coreutils`) and ensure `gdate`/`date` from coreutils is on PATH, OR replace `date -d` calls in `session-start.sh` with `gdate -d`.
- `grep -oE`, `sed` — present everywhere

## Install (or upgrade)

**Easiest:** run the bundled `install.sh`. It detects first-install vs upgrade, backs up changed files with `.bak-<timestamp>`, NEVER overwrites your `IDENTITY.md` (L0 user data) or `projects/` tree (L1-fallback + L2 session memory), and auto-merges missing hooks into an existing settings.json via `bin/merge-settings.sh` (backs up first, never clobbers your other keys).

```bash
unzip claude-memory-3layer-v*.zip -d cm-pkg && cd cm-pkg

./install.sh --dry-run   # see what would change, write nothing
./install.sh             # do it
```

The script writes everything under `$CLAUDE_HOME` (defaults to `~/.claude`). Manual install instructions below if you prefer step-by-step or are on a system without bash.

> **Custom `CLAUDE_HOME` caveat:** the hook commands inside `settings.snippet.json` (and therefore a freshly created `settings.json`) point to `~/.claude/hooks/...` regardless of `CLAUDE_HOME`. Claude Code itself reads `~/.claude/settings.json`, so a non-default `CLAUDE_HOME` is only useful for testing — if you genuinely relocate, edit the hook paths in `settings.json` by hand.

### Updating an existing install

`install.sh` records the repo path in `~/.claude/.memory-source` and the version in `~/.claude/.memory-version`. To update later:

```bash
bash ~/.claude/bin/update.sh            # git pull in the source repo + re-run install.sh
bash ~/.claude/bin/update.sh --dry-run  # fetch + preview pending commits; pulls nothing, writes nothing
```

Same preservation guarantees as install: `IDENTITY.md` and `projects/` are never touched; changed files are backed up with `.bak-<timestamp>`. `bash ~/.claude/bin/doctor.sh` shows the installed version (section 0).

### What the installer preserves vs replaces

| File / dir | Behaviour |
|---|---|
| `~/.claude/memory/IDENTITY.md` | **Preserved if exists.** Template installed as `IDENTITY.template.md` alongside, for reference. |
| `~/.claude/projects/` | **Never touched.** Your `SESSION.md` + `project.md` + `legacy/` stay as-is. |
| `~/.claude/CLAUDE.md` | Replaced, `.bak-<ts>` backup if content differs. |
| `~/.claude/hooks/*.sh` | Replaced, `.bak-<ts>` backup if content differs. |
| `~/.claude/commands/{recall,memory,codemap}.md` | Replaced, `.bak-<ts>` backup if content differs. (Your own `task.md`/etc. untouched.) |
| `~/.claude/settings.json` | Created fresh if absent. If exists and missing hooks, `bin/merge-settings.sh` merges them automatically (backs up first). |
| `~/.cache/qmd/`, `<repo>/.codemap.tags` | Never touched. They're caches, rebuilt on demand. |

### Rollback

Each install pass tags backups with the same timestamp. To restore a previous run:

```bash
TS=20260519-181949   # whatever the installer printed
for f in ~/.claude/**/*.bak-$TS; do mv "$f" "${f%.bak-$TS}"; done
```

### Uninstall

Remove the protocol and restore Claude Code's built-in memory behavior:

```bash
bash ~/.claude/bin/uninstall.sh            # interactive confirm
bash ~/.claude/bin/uninstall.sh --dry-run  # preview — removes nothing
bash ~/.claude/bin/uninstall.sh --yes      # no prompt
```

What it does:

- **Strips only our hooks** from `~/.claude/settings.json` (the three `hooks/*.sh` commands). Foreign tools' hooks on the same events and every other key are preserved; a timestamped backup is written first. Removing the hooks block is what restores default memory behavior.
- **Removes** the three hooks, our slash commands, `bin/` scripts + `bin/lib/`, `templates/protocol` + `templates/repo`, `~/.claude/CLAUDE.md` (the protocol), and the version markers.
- **Never touches your data**: `~/.claude/memory/IDENTITY.md` (L0) and the entire `~/.claude/projects/` tree (L1-fallback, L2 sessions, transcripts) are left in place.

If you also registered the MCP server, remove it separately:

```bash
claude mcp remove --scope user memory-recall
```

### Format compatibility with older installs

`SESSION.md` and `project.md` files written by earlier versions of this protocol use HTML comments (`<!-- last_updated: ISO -->`) for the staleness marker. The hook's regex accepts both the legacy HTML-comment form and the new YAML frontmatter. **No migration required** — old files keep working immediately.

Old account-local files from the pre-2026-04-30 system (`MEMORY.md`, `feedback_*.md`, `project_*.md`, `reference_*.md`) are ignored by the new hook — they sit harmlessly on disk.

### Migrating older data (optional but recommended)

Two migration paths, both shipped in the package:

**Mechanical (no AI needed) — `migrate.sh`** handles HTML-comment `last_updated` → YAML frontmatter, with backup. Auto-detects pre-2026-04-30 legacy directories and prints guidance for the next step.

```bash
./migrate.sh --dry-run   # preview
./migrate.sh             # apply (writes .bak-<ts> for each touched file)
```

**Smart synthesis — `/migrate-legacy-memory` slash command** (requires Claude Code session). Spawns an Agent that reads each legacy directory, synthesizes a single new-format `project.md` per project preserving verbatim technical details (reviewer quotes, exact paths, error messages), and moves originals into `<slug>/memory/legacy/` as backup.

```
# In any Claude Code session:
/migrate-legacy-memory
```

The slash command is non-destructive: only `mv` to `legacy/`, never `rm`. Skips projects that already have new-format `project.md`. Safe to re-run.

## Manual install (alternative to `install.sh`)

Assuming you unzipped this archive to some folder (call it `<pkg>`):

### 1. Lay out account-local files

```bash
mkdir -p ~/.claude/hooks ~/.claude/memory ~/.claude/debug

cp <pkg>/CLAUDE.md                  ~/.claude/CLAUDE.md
# ⚠ IDENTITY.md: only copy if FIRST install — overwriting existing one loses your data
[ ! -f ~/.claude/memory/IDENTITY.md ] && cp <pkg>/memory/IDENTITY.md ~/.claude/memory/IDENTITY.md
cp <pkg>/hooks/session-start.sh     ~/.claude/hooks/session-start.sh
cp <pkg>/hooks/pre-compact.sh       ~/.claude/hooks/pre-compact.sh
chmod +x ~/.claude/hooks/*.sh
```

> **Heads up:** if `~/.claude/CLAUDE.md` already exists, back it up first (`cp ~/.claude/CLAUDE.md ~/.claude/CLAUDE.md.bak`) — this file replaces the default memory instructions wholesale.

### 2. Wire up the hooks in `~/.claude/settings.json`

Open `~/.claude/settings.json` (create it if it doesn't exist) and merge in the `hooks` block from `settings.snippet.json`. If the file is empty, copy the snippet wholesale:

```bash
cp <pkg>/settings.snippet.json ~/.claude/settings.json
```

If you already have a `settings.json`, paste only the `"hooks": { ... }` portion into your existing object. **Do not duplicate the `hooks` key** — merge into the existing one if present.

### 3. Edit your IDENTITY

```bash
$EDITOR ~/.claude/memory/IDENTITY.md
```

Fill in name, language, OS/shell, style preferences. **Hard cap: 25 lines.** This file loads into every session — keep it tight. The template includes commented examples of env-wide credentials (GitHub SSH wrapper, AWS profile, etc.) — uncomment what applies, delete the rest.

### 4. Bootstrap in-repo L1 for a project (recommended)

When you start substantive work in a repo, copy the L1 templates into the repo and commit them:

```bash
cd /path/to/your/repo
mkdir -p .claude-docs
cp <pkg>/templates/repo/CLAUDE.md                    ./CLAUDE.md
cp <pkg>/templates/repo/.claude-docs/index.md        .claude-docs/index.md
cp <pkg>/templates/repo/.claude-docs/gotchas.md      .claude-docs/gotchas.md
cp <pkg>/templates/repo/.claude-docs/architecture.md .claude-docs/architecture.md
cp <pkg>/templates/repo/.claude-docs/conventions.md  .claude-docs/conventions.md

$EDITOR CLAUDE.md  # fill in commands, conventions, MUST/MUST NOT
$EDITOR .claude-docs/architecture.md  # describe stack/layout
# leave gotchas.md empty — populate as you discover footguns
```

Or just tell Claude: *"Заведи L1 для этого проекта"* / *"Set up in-repo L1 for this project"* — it'll create the files for you, populate what it can infer, and leave placeholders for what it can't.

**Why in-repo:** the knowledge travels with the code. Clone the repo on a new machine → all gotchas, conventions, architecture notes are right there. Teammates see them. Server agents (headless Claude runs) see them. They version with the code.

### 5. (Optional) L1-fallback for personal/no-repo projects

For projects without a repo, or where you don't want L1 in-repo (proprietary, solo experiments):

```bash
mkdir -p ~/.claude/projects/<slug>/memory
cp <pkg>/templates/project.md.fallback.template ~/.claude/projects/<slug>/memory/project.md
$EDITOR ~/.claude/projects/<slug>/memory/project.md
```

`<slug>` is the directory Claude Code itself created for the project under `~/.claude/projects/` (it holds the `.jsonl` transcripts). Don't compute it by hand — print it from the project directory:

```bash
source ~/.claude/bin/lib/slug.sh && _resolve_project && echo "$project_dir"
```

Inside a git repository that has a remote, `project.md` is keyed by the remote instead, so every clone and subdirectory shares it. `bash ~/.claude/bin/rekey.sh` prints both locations and the one in use; `--move` puts existing path-keyed notes under the remote key. Start the file with a `## Brief` section (up to 3,000 characters): that is what a session is shown at start.

### 5a. (Optional) A task folder in the repository

For a team that keeps a plan per task with the code, add a `.claude-memory` file at the repository root:

```
task_dir: docs/tasks/<KEY>
task_key: [A-Z][A-Z0-9]+-[0-9]+
```

`task_key` (optional — the value above is the default) is an extended regular expression matched against the branch name; the first capture group, if there is one, is the key. On a branch that carries a key, SessionStart names the folder; the agent puts the plan, acceptance criteria and decisions there and keeps only working state in `SESSION.md`. Details: `~/.claude/templates/protocol/workflows.md`.

### 6. Verify

Start a new Claude Code session in any project. Within Claude's first action you should see reads of `IDENTITY.md` (and `SESSION.md`/`project.md` if they exist) and `<repo>/CLAUDE.md` auto-loaded. Hook firings log to `~/.claude/debug/hook-trace.log`:

```bash
tail -f ~/.claude/debug/hook-trace.log
```

To see the staleness warning fire end-to-end: artificially backdate a SESSION.md by replacing its first-line `last_updated` with a timestamp >24h ago, start a fresh session, and Claude should explicitly ask you "continue or reset?" instead of silently using the loaded state.

## How it works (TL;DR for the model)

1. **Session start** → hook resolves the project directory (from the `transcript_path` Claude Code passes it) and injects the protocol reminder with absolute `SESSION.md` / `project.md` paths → model reads `IDENTITY.md` + `SESSION.md` (account-local). `<repo>/CLAUDE.md` is auto-loaded by Claude Code itself; `.claude-docs/*` are read on demand via the index.
2. **During work** → model writes decisions, file map, key files, recent user turns to `SESSION.md` continuously, refreshing `last_updated:` on every write. Discovers a project gotcha → adds it to `<repo>/.claude-docs/gotchas.md` and the user commits it as part of the work.
3. **Compaction** → auto-compact gives the model no turn: the PreCompact hook writes `compact-snapshot.md` (last user turns verbatim, git position) and instructs the summarizer; compact runs; SessionStart fires again (`source: compact`) and re-injects SESSION.md + the snapshot as a `<memory-record>`. If the user *announces* a compact, the model first does the PRE-COMPACT CHECKPOINT (git status, full SESSION.md update).
4. **Next session** → hook reads `last_updated`. If >24h, injects STALENESS WARNING — model must ask user "continue or reset?" instead of silently continuing with stale state from a different task.
5. **Task done** without "remember" → SESSION.md gets wiped to template. Cross-session promotion is **explicit-only**: user says "запомни" / "remember" → relevant info migrates into IDENTITY.md (personal) or `<repo>/.claude-docs/<file>.md` (codebase fact, user commits).

## Retrieval tools (v6, optional but recommended)

These tools let the model recall things across memory and query code structure without grep-thrashing. All local, no daemons.

### 1. `qmd` — hybrid search over memory files (Phase 1+2)

[Tobi Lütke's qmd](https://github.com/tobi/qmd) — BM25 + GGUF embeddings + LLM reranker, all local. Replaces what would otherwise be ~300 LOC of custom retrieval.

**Install:**

```bash
# Node 18+ required (qmd uses node-llama-cpp under the hood)
winget install OpenJS.NodeJS.LTS   # Windows
# brew install node                # macOS
# apt install nodejs npm           # Linux (need 18+; may need NodeSource)

npm install -g @tobilu/qmd

# Configure collections for memory files
qmd collection add ~/.claude/memory --name claude-l0
qmd collection add ~/.claude/projects --name claude-projects
qmd context add qmd://claude-l0/ "L0 identity layer"
qmd context add qmd://claude-projects/ "L1-fallback project notes + L2 sessions"

# First-time embed (downloads ~2GB of GGUF models, slow CPU-only on first run)
QMD_LLAMA_GPU=none qmd embed   # CPU backend. Use 'cuda' or 'vulkan' if you have GPU acceleration set up.
```

**Windows GPU note:** node-llama-cpp's default Vulkan path may fail on Windows with "ErrorExtensionNotPresent". Use `QMD_LLAMA_GPU=none` (CPU) for reliability. The session-start hook in this package already exports this by default.

**Per-repo collections (optional):** for repos where you've adopted in-repo L1 (`.claude-docs/`), add them too:
```bash
qmd collection add /path/to/repo/.claude-docs --name repo-myproject
```

The session-start hook refreshes the qmd BM25 index in the background at most once every 6 hours, and `/recall` refreshes it inline when the last *completed* refresh is older than that — so search never depends on the background job having survived. Force a full refresh (index + vectors) with `/memstat --refresh`.

**qmd is optional.** Without it `/recall` still works: `bin/recall.sh` falls back to ripgrep (or plain grep) with literal matching, and it always searches the current repo's `.claude-docs/` either way — no per-repo collection needed.

### 2. `universal-ctags` — symbol map for the current repo (Phase 3)

Used by `/codemap` slash command. Single binary, no Python deps.

```bash
winget install UniversalCtags.Ctags   # Windows
# brew install universal-ctags        # macOS
# apt install universal-ctags         # Linux (or 'snap install universal-ctags')
```

The `codemap.sh` script in `bin/` self-locates ctags across all standard install paths.

### 3. Slash commands (Phase 1+2+3 + protocol controls)

Drop `commands/*.md` into `~/.claude/commands/`:

```bash
cp <pkg>/commands/recall.md   ~/.claude/commands/recall.md
cp <pkg>/commands/codemap.md  ~/.claude/commands/codemap.md
cp <pkg>/commands/memstat.md  ~/.claude/commands/memstat.md
mkdir -p ~/.claude/bin
cp <pkg>/bin/codemap.sh       ~/.claude/bin/codemap.sh
chmod +x ~/.claude/bin/codemap.sh
```

You get:
- **`/recall <query>`** — search over account memory and the current repo's docs (qmd when installed, ripgrep otherwise)
- **`/codemap def|callers|callees|outline <symbol>`** — on-demand symbol queries in cwd repo (ctags+ripgrep)
- **`/memory-eval`** — closed-book retrieval check of the current repo's docs against `.claude-docs/eval-questions.md` (deterministic; suitable for CI)
- **`/memstat [--watch|--refresh]`** — "task manager" for the memory subsystem (and the manual index refresh; the former `/memory` command is gone — that name is a Claude Code built-in): running qmd/ctags processes, index progress (vectors vs pending), refresh schedule, and a stall/health check. Use when `node.exe` is eating CPU and you want to see what it's doing.

### 4. MCP server — memory for subagents and headless runs (optional)

`/recall` is a slash command, so subagents / task runners / `claude -p` headless mode can't call it. The bundled zero-dependency MCP server exposes the same search as callable tools:

```bash
# Register once, user scope (available in every project):
claude mcp add --scope user memory-recall -- node ~/.claude/bin/mcp-recall.mjs
```

> **Windows (Git Bash):** pass a Windows path, not an MSYS one — Windows-native `node` reads `/c/Users/…` as `C:\c\Users\…` and fails with `MODULE_NOT_FOUND`. Use:
> ```bash
> claude mcp add --scope user memory-recall -- node "$(cygpath -w ~/.claude/bin/mcp-recall.mjs)"
> ```

Tools exposed: `search_memory(query, limit?, collection?)` (BM25 via `qmd search`) and `get_identity()` (returns L0 IDENTITY.md). Requires Node 18+ and `qmd` on PATH for search; `get_identity` works without qmd. The server resolves `qmd` even when it's an npm shim (Windows) by running its JS entry with the current `node` — set `QMD_BIN` to override the path. No daemon — Claude Code spawns it per session over stdio. Since v6.23.0 `search_memory` works without qmd (built-in literal scan) and also searches the current repo's `.claude-docs` / `CLAUDE.md`; `MEMORY_RECALL_ENGINE=scan` forces the scan.

### 5. Verbatim transcript export (rolling recall layer)

Everything the model doesn't write to SESSION.md normally dies at compact. Claude Code itself keeps full session transcripts (`~/.claude/projects/<slug>/*.jsonl`) — the SessionStart hook exports them (debounced, background, incremental) to searchable markdown:

```
~/.claude/projects/<slug>/memory/raw/transcripts/<session>.md
```

qmd's `claude-projects` collection picks these up on the next index refresh, so `/recall` (and `search_memory` via MCP) can quote past conversations verbatim.

Controls:
- Opt out globally: `touch ~/.claude/.transcript-export-disabled`
- A project with `.claude-private` in its root is never exported
- `<private>...</private>` blocks are stripped from exports
- Retention: `TRANSCRIPT_KEEP_DAYS` (default 30) — a session whose last entry is older is not exported, whatever the date of its file; older exports are deleted when their project is next exported, or by `vault-doctor.sh --fix`; size cap per file: `TRANSCRIPT_MAX_BYTES` (default 300000) — a longer session keeps its latest turns
- Health: a finished export writes `.last-export-done` next to its files; `doctor.sh` flags a project whose export was kicked off and did not finish
- How often: at a session start, at most once in 15 minutes per project (`TRANSCRIPT_EXPORT_INTERVAL`, seconds); the search index is refreshed at most once in 6 hours, so a new export may take that long to show up in `/recall`

## Optional: `memory-researcher` subagent

For questions that need more than one `/recall` ("did we hit this before, in any project?"), a read-only subagent can do the searching and reading in its own context and hand back a short digest. The template is installed but **not enabled** — enabling is a deliberate copy:

```bash
mkdir -p ~/.claude/agents
cp ~/.claude/templates/agents/memory-researcher.md ~/.claude/agents/
```

It only runs `bin/recall.sh` and reads files; it never writes. Remove the copied file to disable it.

## Native auto memory (Claude Code built-in)

Claude Code has its own file memory. By default it lives in the **same directory** this protocol uses — `~/.claude/projects/<slug>/memory/` — keeps a `MEMORY.md` index there that is loaded into every session, and adds its own memory instructions to the system prompt. With both on you get two memory systems, two sets of instructions and one directory; the native indexer also rewrites the frontmatter of files it finds there (the hooks tolerate that — see `.claude-docs/gotchas.md`).

The line "default memory instructions are OVERRIDDEN" in the SessionStart context is only text. The actual switch is a Claude Code setting, and it is yours to flip:

```bash
./install.sh --native-memory=off     # writes "autoMemoryEnabled": false to ~/.claude/settings.json (with a backup)
```

or set `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` in the environment. `bash ~/.claude/bin/doctor.sh` reports the current state.

What turning it off changes: Claude Code stops reading and writing `MEMORY.md`; **subagent `memory:` frontmatter stops working** (it depends on the same switch); nothing is deleted. To undo, remove the key or set it to `true`. The installer never changes this setting unless you pass the flag, and `uninstall.sh` leaves it as it is.

If you keep native memory on, the two coexist — but expect a `MEMORY.md` next to your `SESSION.md`, and treat anything the native system wrote as outside this protocol's promotion rules.

## Growing the knowledge store (flat + tags + prefixes)

When a project's L1b (`<repo>/.claude-docs/`) or L1-fallback (`~/.claude/projects/<slug>/memory/`) grows beyond a handful of files, follow this convention (codified in `CLAUDE.md` under "Knowledge store organization"):

- **Flat directory.** No nesting. Obsidian's tag panel makes hierarchical tags into a tree visually — you don't need nested folders to get hierarchy.
- **Filename prefixes for grouping.** `protocol_<name>.md`, `format_<name>.md`, `handoff_<topic>.md`, `recipe_<task>.md`. Underscore separator, lowercase. Alphabetical sort clusters them in `ls`.
- **`index.md` is the routing source.** Always update it when adding a new doc.
- **Frontmatter tags carry semantic.** `tags: [memory/repo, protocol]` etc. — hierarchical first segment for the layer, semantic terms for the topic.
- **Raw data dumps in `raw/` subdir.** Non-markdown only. Markdown notes stay flat.

This scales well — a real reverse-engineering project in this workflow accumulated 60+ files this way and stays navigable via tags + filename prefixes alone, no folder nesting.

## Key design choices

- **In-repo L1, not account-local.** The fundamental fix vs typical "Claude memory" patterns: codebase knowledge lives **with** the codebase. Single source of truth, version-controlled, travels with clones, teammates see it, server agents see it.
- **Thin entry + thick lazy index.** `<repo>/CLAUDE.md` is auto-loaded — bloated content there eats context across every session. Thick docs go in `.claude-docs/*.md` and are read by the model only when the doc index in CLAUDE.md routes a task to them.
- **No journal/archive layer.** Sessions are about different tasks; carrying them forward is noise. Layer = decay rate, period.
- **Promotion is explicit.** No auto-archival. The user, not the model, decides what crosses session boundaries.
- **Gotchas in L1b are the highest-leverage memory.** Every project accumulates non-obvious foot-guns. A one-paragraph warning in `gotchas.md` saves the next agent (or your future self) hours of debugging.
- **Project directory:** taken from the `transcript_path` Claude Code hands every hook, so it is always the directory Claude Code itself uses. Fallback formula (no hook stdin): every non-alphanumeric character of the native cwd → `-` (`C:\dev\my_app` → `C--dev-my-app`, `/home/u/p` → `-home-u-p`). The model is given absolute paths and never computes a slug.
- **`last_updated` lives in YAML frontmatter** (parseable by hook, Obsidian, eyes). Legacy HTML-comment format still works.
- **Pure bash hooks**, no Python (Python is often missing on Windows).
- **Recent turns kept verbatim.** The compact summarizer paraphrases away texture; verbatim quotes preserve it.

## Workflow patterns the model should follow

These are documented in `CLAUDE.md` but worth knowing as the user too:

- **Pre-compact ritual.** Say "теперь можно компакт" / "compact me" → model produces `PRE-COMPACT CHECKPOINT` summary (HEAD hash, what's pushed, where to start reading next) BEFORE the compact runs.
- **Post-compact recovery.** Model's first action is reading IDENTITY/SESSION/project.md — answers come second.
- **Bootstrapping in-repo L1.** Substantive work in a repo with no CLAUDE.md → model proposes setting one up rather than silently working without project context.
- **Multi-session handoff.** Working in a side worktree or another chat? Model leaves a `<!-- NOTE: ... -->` block in SESSION.md describing what state the OTHER session expects.
- **Ad-hoc sections in SESSION.md** are encouraged for long arcs — "Прогон 2026-05-07", "Design session 2026-05-06", etc. Template is a floor, not a ceiling.
- **Decision tagging:** `[HH:MM]` for short same-day work, `[<phase-tag>]` like `[BA day]`, `[LLM E2E]`, `[WEB FIX <hash>]` for multi-day arcs.

## Obsidian (optional but free)

Memory files use YAML frontmatter and standard markdown — works as an [Obsidian](https://obsidian.md/) vault out of the box.

**Two vault options:**
- **`~/.claude/` as vault** — cross-project graph: L0 + every L2 session + L1-fallback project.md files. Useful for "what was I doing last week?".
- **`<repo>/` as vault** — single-project deep-dive: `CLAUDE.md` + `.claude-docs/*` + your code. Useful for "show me the gotchas + architecture for this codebase".

What you get:
- Graph view across files
- Filter by tag: `tag:memory/l0` (identity), `tag:memory/l1` / `memory/repo` (project), `tag:memory/l2` (session), `tag:gotchas` (just the foot-guns)
- Full-text search
- Backlinks from cross-references

Setup: in Obsidian, "Open folder as vault" → pick the folder. Obsidian creates its own `.obsidian/` config; doesn't interfere.

Conventions kept compatible:
- Frontmatter is YAML, not HTML comments — Obsidian parses it natively, the model still reads files normally, the staleness hook still extracts `last_updated:` via regex.
- Standard markdown links `[text](path)` — work in Obsidian AND in Claude. Wikilinks `[[note]]` would break for Claude, so they're avoided in templates.
- Hierarchical tags (`memory/l0`) for clean nesting in Obsidian's tag panel.

## Windows-specific notes

Claude Code runs hooks via Git Bash on Windows. Most things work transparently, but a few traps are worth knowing.

### Space in Windows username

If your Windows username contains a space (`John Doe`), `%APPDATA%` and `%USERPROFILE%` expand to paths like `C:\Users\John Doe\...`. The hooks' `_add_path()` helper normalises these to `/c/Users/John Doe/...` before adding to `PATH`. Bash's `command -v` handles PATH entries with spaces correctly. Run `bash ~/.claude/bin/doctor.sh` — if it warns about spaces in PATH, your tools are still found; the warning is informational.

### Git Bash backslash conversion

Git Bash converts Windows-style backslash paths to forward-slash Unix paths automatically. `$APPDATA` in Git Bash is already `/c/Users/.../AppData/Roaming`. The hooks use this form throughout. If you paste a Windows path manually (e.g. in `IDENTITY.md`), use forward slashes: `C:/Users/foo` not `C:\Users\foo`.

### PATH precedence: MSVC / MINGW / Cygwin vs Git Bash

If you have MSVC tools, MINGW, or Cygwin on PATH before Git Bash's own `/usr/bin`, you may get wrong versions of `sed`, `grep`, `find`, or `date`. Symptom: `date -d` fails with "illegal option" even on Windows (you're hitting MINGW date, not GNU date). Fix: ensure Git Bash's `/usr/bin` precedes other bins in PATH, or add `alias date='/usr/bin/date'` in `.bashrc`.

`bash ~/.claude/bin/doctor.sh` will catch most symptoms — a failing syntax check or invalid-JSON warning is often a PATH conflict.

### MSYS2 / Cygwin coexistence

If MSYS2 or Cygwin is installed alongside Git Bash, their `bash.exe` may shadow Git Bash's when Claude Code launches hooks. Claude Code uses the `bash` on `PATH`; ensure `C:\Program Files\Git\bin` appears before MSYS2/Cygwin paths. Symptoms: hooks fire but produce no output, or `hook-trace.log` shows unexpected paths.

### qmd not found despite being installed

If `npm install -g @tobilu/qmd` succeeded but `qmd` is not found in hooks, the npm global bin directory isn't on `PATH` when hooks run. The hooks automatically add `$APPDATA/npm` and `$USERPROFILE/AppData/Roaming/npm` to PATH at runtime. If qmd still isn't found, find where npm installed it (`npm bin -g`) and add that path to your system PATH or to the `_add_path` calls in `~/.claude/hooks/session-start.sh`.

## Troubleshooting

- **Hooks don't fire.** Check `~/.claude/debug/hook-trace.log` after starting a session. Empty? `settings.json` malformed (`python -m json.tool < ~/.claude/settings.json`) or path wrong. Use `~/` not `$HOME` in the JSON — Claude Code expands tilde.
- **macOS: `date: illegal option -- d`.** You're using BSD `date`. `brew install coreutils` and either prepend its bin to PATH or replace `date -d` with `gdate -d` in `session-start.sh`.
- **`/recall` returns stale results or nothing.** Run `bash ~/.claude/bin/doctor.sh` → *Index refresh*. "kicked but none has ever completed" means the background refresh is not finishing on this machine; `bash ~/.claude/bin/memstat.sh --refresh` rebuilds the index now, and `/recall` self-heals a stale index on its next run. Queries that found nothing are listed in `~/.claude/logs/recall-misses.log`.
- **Memory "disappeared" / two directories for one project.** Run `bash ~/.claude/bin/doctor.sh` and look at *Memory directories*. A twin is a directory named by an older slug formula or by a slug the model derived by hand (e.g. `C--dev-my_app` next to the real `C--dev-my-app`); it has a `memory/` folder but no `.jsonl` transcripts. Move its files into the real directory — when both hold a `SESSION.md`, compare them first. Until you do, hooks keep reading a legacy-formula directory if it is the only one with a `SESSION.md`.
- **"Did my session get its state back after a compaction?"** `doctor.sh` → *Compactions* pairs every compaction with the hand-back that followed: at once (`source=compact`), on the next resume (a session compacted while idle), or not yet (compacted while idle and not opened since).
- **A hook feature quietly stopped working.** `doctor.sh` → *Hook outcomes* summarizes `~/.claude/debug/hook-diag.jsonl`; any `degraded` / `failed` line names what fell back.
- **Staleness warning never fires.** Model didn't refresh `last_updated` on previous writes. The "no marker" branch will fire instead, which is the intended fallback.
- **Model ignores the staleness warning.** Paste rule 5 from CLAUDE.md back at it. The hook injects the warning text but the model has to act on it.
- **Model didn't auto-load `<repo>/CLAUDE.md`.** That's Claude Code's built-in behaviour, not the hook's job. Make sure cwd is inside the repo (not a sibling), and that `<repo>/CLAUDE.md` exists at the repo root (not in a subdir).

## Customizing

- **Change staleness threshold.** Edit `session-start.sh`, replace `86400` (seconds = 24h) with whatever you want.
- **Different `CLAUDE_HOME`.** Set the env var; both hooks honor it.
- **Different L1b dir name.** If you don't like `.claude-docs/`, pick another (e.g. `docs/agents/`, `.claude/docs/`). Update the doc index in `<repo>/CLAUDE.md` accordingly. The hooks don't care — they only touch account-local memory.
- **Add more hooks.** The five shipped hooks cover the critical points; you can add your own on the same events — `install.sh` and `uninstall.sh` touch only the entries that run this package's scripts.
- **Environment variables** (all optional): `CLAUDE_MEMORY_SCOPE` (`self`, or a comma-separated list of projects `/recall` and the MCP tools may search besides this one), `CLAUDE_MEMORY_IDENTITY` (`off`, or the path of another profile), `CLAUDE_MEMORY_NUDGE_TURNS` (the request on which a silent session is told; `0` = never; default 3), `CLAUDE_MEMORY_GUARD=off` (disable the secret write guard), `CLAUDE_MEMORY_REMOTE_KEY=0` (key `project.md` by path only), `CLAUDE_SESSION_COMPRESS=0`.

## Files in this archive

- `PROTOCOL.md` — the protocol spec, slim core (replaces default Anthropic memory instructions; goes to `~/.claude/CLAUDE.md`)
- `templates/protocol/{workflows,knowledge-store,obsidian}.md` — protocol reference docs, read on demand (go to `~/.claude/templates/protocol/`)
- `CLAUDE.md` — dev entry point for agents working on THIS repo (not installed)
- `memory/IDENTITY.md` — L0 template with placeholders (goes to `~/.claude/memory/IDENTITY.md`)
- `templates/repo/CLAUDE.md` — L1a template (thin entry point for a project repo)
- `templates/repo/.claude-docs/{index,gotchas,architecture,conventions}.md` — L1b templates
- `templates/project.md.fallback.template` — L1-fallback template (account-local project memory)
  (all templates are also installed to `~/.claude/templates/`)
- `hooks/session-start.sh` — staleness check + CWD mismatch + privacy redaction + protocol injection
- `hooks/pre-compact.sh` — compaction checkpoint + summary instructions (calls `bin/compact-snapshot.sh`)
- `hooks/post-tool-use.sh` — selective auto-capture (git commit, CLAUDE.md / .claude-docs writes)
- `hooks/user-prompt-submit.sh` — one reminder to a session that has written nothing to SESSION.md
- `hooks/pre-tool-use.sh` — write guard: no secrets into memory files
- `commands/{recall,codemap,memory,memstat,onboard-memory,migrate-legacy-memory}.md` — slash commands
- `bin/{codemap,doctor,memstat,merge-settings,onboard-report,transcript-export,update}.sh` — support scripts
- `bin/mcp-recall.mjs` — zero-dependency MCP server (memory search for subagents/headless)
- `bin/{user-lines,secret-scan,rekey}.sh` — marked-line check, secret scan of memory files, moving `project.md` to the remote key
- `bin/lib/{slug,diag,paths,validate-json,user-lines,repo-config,secret-patterns}.sh` — shared libraries (project-directory resolver, hook outcome journal, PATH augmentation, JSON parser probe, marked lines, task-folder config, secret patterns)
- `install.sh` / `migrate.sh` — installer and legacy-format migration helper
- `settings.snippet.json` — hooks block to merge into `~/.claude/settings.json`
- `README.md` / `CHANGELOG.md` / `IDEAS.md` / `LICENSE`
- `INSTALL.md` — this file
