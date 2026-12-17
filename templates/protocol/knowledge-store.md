---
tags: [memory/protocol, knowledge-store]
---

# Knowledge store organization — memory protocol reference

Applies to both `<repo>/.claude-docs/` (L1b) and `~/.claude/projects/<slug>/memory/` (L1-fallback once a single `project.md` outgrows itself). Convention: **flat + tags + filename-prefix**.

## Layout rules

- **Flat by default; shallow grouping allowed when it helps `tree`-readability.** Tags do the primary categorization; subdirs are visual aid only. At most **one** level of nesting, and only when a category has 5+ peer files of the same type. `protocols/`, `formats/`, `handoffs/` OK; `protocols/v2/handshake/` not OK.
- **Filename prefixes for grouping.** `protocol_<name>.md`, `format_<name>.md`, `handoff_<topic>.md`, `decoded_<thing>.md`, `recipe_<task>.md`. Lowercase, underscore between prefix and name. Alphabetical sort gives free clustering in `ls`.
- **`index.md` is the routing source.** Every multi-file store has one: a table mapping "you need to do X" → "read Y.md". Always update it when adding a doc. For in-repo L1 the index lives at `.claude-docs/index.md` AND is mirrored as a doc-index in `<repo>/CLAUDE.md`.
- **Frontmatter tags carry semantics.** `tags: [memory/repo, protocol]`, `tags: [memory/l1, format, binary-layout]`. Hierarchical + semantic, Obsidian-native.
- **Raw data dumps in `raw/`.** Non-markdown (`.txt`, `.tsv`, `.json`, `.bin`) belongs in `raw/` — the one meaningful directory split ("notes" vs "data"). Verbatim transcript exports live in `raw/transcripts/` (machine-written, rotated). Markdown notes stay flat.

## The Brief of project.md

The SessionStart hook does not load `project.md` whole. It inlines the `## Brief` section (up to the next `##` heading; hard cap 3000 characters — characters, not bytes) and the five latest `## Timeline` lines, picked by the date each starts with (`- YYYY-MM-DD: …`), so the section may be appended to or grow from the top; everything else is read on demand or found by `/recall`.

- Put in the Brief what **every** session needs: what the project is, where it runs, how it ships, what is off limits, the one gotcha that bites most often. Details stay in their own sections.
- A Brief over the cap is not inlined — the hook tells the agent to read the file and trim. `vault-doctor.sh` flags it, and flags a `project.md` over 8 KB that has no Brief at all.
- A file with no Brief is read whole, as before.

## Where project.md lives

Keyed by the git remote when the repository has one: `~/.claude/projects/git-<host>--<owner>--<repo>/memory/project.md` — the same file for every clone, linked worktree and subdirectory session. Without a remote: by the working directory (`~/.claude/projects/<slug>/memory/project.md`). The hook names the path; never derive it.

- Notes that already exist under a path key stay there until `bash ~/.claude/bin/rekey.sh --move` — an upgrade never moves memory on its own. `rekey.sh` with no arguments shows both locations.
- The remote changed: `rekey.sh --from <old url or host/owner/repo>` moves the notes and records an alias (`~/.claude/memory/.project-aliases`), so a clone that still names the old remote keeps finding them.
- `SESSION.md` is never re-keyed: working state belongs to one working copy.

## Lines the user asked to keep

A line saved because the user said "remember" ends in `[user YYYY-MM-DD]`. Never remove, reword or archive it without their permission. A sidecar next to the file (`.IDENTITY.md.user-lines`, `.project.md.user-lines`) records every marked line; the SessionStart hook and `vault-doctor.sh` report one that is gone or changed. When the user agrees to a change: `bash ~/.claude/bin/user-lines.sh --accept <file>`.

## When to split a single project.md

- File exceeds ~200 lines, OR
- 3+ clearly distinct categories of knowledge accumulating, OR
- You'll cross-reference specific subsections from multiple places.

When splitting: keep `project.md` (or `CLAUDE.md`) as the **thin entry + doc index**, move each category to its own `<prefix>_<name>.md` with frontmatter tags. Split as topics emerge — don't migrate everything at once.

## Fact lifecycle (gotchas, decisions, any recorded fact)

- Top of file/entry = **current truth**. Never silently delete or rewrite.
- Outdated fact → `status: superseded` (frontmatter or inline) + dated line in append-only `## History`: `- 2026-03→06: was X`.
- `confidence: verified` — confirmed by running/reproducing. `confidence: inferred` — deduced from reading code/docs. Assert verified facts; hedge inferred ones.
- `src: path#symbol @ <short-sha>` — where in the code a fact was established (optional; cite a symbol, not a line number; a commit on the main branch, since squash merges drop branch commits). `bash ~/.claude/bin/vault-doctor.sh` flags a citation whose file or symbol is gone, or whose file changed in 5+ commits since (`VAULT_CITE_COMMITS`). A flag means *re-verify and move the citation forward* — or supersede the fact; it never means delete.
- Before relying on a cited fact, open the citation. Memory describes the code as it was; the code is the authority.
- `origin: external` — learned from a web page, an MCP server or tool output and not reproduced locally. Such content is recorded only with the user's confirmation, and never as `confidence: verified`.
- Answering about the past ("how did this work before") → History is fair game; otherwise answer from current truth only.
