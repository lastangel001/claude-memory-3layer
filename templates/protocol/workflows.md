---
tags: [memory/protocol, workflows]
---

# Workflow patterns — memory protocol reference

Read on demand from the core protocol (`~/.claude/CLAUDE.md`). Not loaded automatically.

## Pre-compact checkpoint

This ritual is for a compaction the user **announces** ("compact me", "теперь можно компакт") — the only case where you get a turn before it happens. Auto-compact gives no turn at all: there the PreCompact hook snapshots the last user turns + git position by itself and SessionStart re-injects SESSION.md afterwards, so what protects you is having kept SESSION.md current all along.

When the user signals an upcoming compact:

1. Confirm git is clean (or note dirty files explicitly)
2. Confirm pushed to remote (`git status -sb`)
3. Update SESSION.md fully (Goal/State/Decisions/File map/**Recent turns verbatim**)
4. Reply with explicit "PRE-COMPACT CHECKPOINT" line listing: HEAD hash, what's pushed, where the next session should start reading
5. Only after that — let the compact happen

## Multi-session handoff (parallel worktrees / chats)

If you're working in a side worktree or another chat is touching the same project, leave a `<!-- NOTE: ... -->` block right after `last_updated` in SESSION.md describing what state the OTHER session expects.

## Distillation on task wrap-up

When the user says "task done" / "done" / "wrap it up" **without** "remember":

1. Append one line `- YYYY-MM-DD: <task> — <outcome>` under `## Timeline` in `project.md` (create the section, or the file from the fallback template, if absent). One line only — this is a pointer trail, not a journal.
2. Rewrite SESSION.md to the empty template, preserving only `# Goal: (none — last task: <X>)` and, under `# Carried over`, the open questions and follow-ups that outlive the task (one line each; a question the task answered is not carried).
3. Set `status: done` in the YAML frontmatter.
4. Do **not** auto-promote anything else.

Obsidian users can filter live vs completed sessions with:

```
dataview TABLE last_updated WHERE status = "active"
```

## A task with a folder in the repository

When the SessionStart hook names a TASK FOLDER (the repository has a `.claude-memory` file and the branch carries a task key), the task has two homes:

| Goes to the task folder (`<repo>/<task_dir>/`, on the task's branch) | Stays in SESSION.md |
|---|---|
| plan, acceptance criteria, contract with a neighbouring service, assumptions, decisions with their reasons, the test report | where the work stopped, the next step, recent turns, scratch |

The folder is read by a reviewer, a tester and the agents of neighbouring roles; SESSION.md is read by your own next session only. Put `task: <KEY>` in SESSION.md's frontmatter so the two stay linked. Create the folder when the task first needs a plan somebody else will read — not before.

At wrap-up: promote what outlives the task (a gotcha, a convention, a contract that stays) into `.claude-docs/`; then propose to the user either folding the folder into one short record or removing it when the branch is merged. Repository files are the user's to approve — propose, do not delete.

Repository configuration (`<repo>/.claude-memory`; `task_key` is optional):

```
task_dir: docs/tasks/<KEY>
task_key: [A-Z][A-Z0-9]+-[0-9]+
```

`task_key` is an extended regular expression matched against the branch name (first capture group if it has one). A repository without the file behaves exactly as before.

## Record stamp

The SessionStart hook hands over `rev: <sha>[+] branch: <name> session: <id>` — the position at session start (`+` = uncommitted changes to tracked files). End each `# Decisions` line with it and use its rev as the `@ <sha>` of a `src:` citation, so a fact can be checked against a revision without trusting who wrote it. After a commit or a branch change the rev is stale: `git rev-parse --short HEAD`. The PostToolUse hook stamps its own `[auto]` lines.

## Bootstrapping in-repo L1

When the user starts substantive work in a repo with no `<repo>/CLAUDE.md`:

1. Propose creating it. Use templates from `~/.claude/templates/repo/`.
2. Create `<repo>/.claude-docs/` with at minimum `index.md` (routing table) and `gotchas.md` (start empty — populate as you discover).
3. Add `architecture.md` only when you have something real to write — don't fabricate.
4. Commit as part of the user's work, not a separate commit unless asked.

For existing codebases prefer `/onboard-memory` — it generates a stack/layout/hot-files report and scaffolds the docs.

## Recent turns — discipline

Update `# Recent turns` **before any potentially-large operation** and on PreCompact. Verbatim. Long user turn → first sentence + `[...]`. Drop oldest beyond 5.

Rapid chain of short messages → group with `->`:

```
- **User:** "проверь" -> "ну?" -> "ок коммить"
  **I did:** <one summary line>
```
