---
tags: [memory/repo, conventions]
description: Code style — Bash strict mode, naming, indentation, markdown rules
---

# Conventions — claude-memory-3layer

Commit / changelog / versioning rules live in [dev-workflow.md](dev-workflow.md).
This file is **code style** for the Bash + Markdown sources.

## Bash

- Shebang: `#!/usr/bin/env bash` (every script).
- Strict mode: `set -euo pipefail` at top (a couple of older hooks use `set -e`/`set -u` split — prefer the full triplet for new scripts).
- Indentation: **2 spaces**, no tabs.
- Functions: `lower_snake_case() {` … `}`; declare locals with `local`.
- File header: shebang, then a `# <filename> — one-line purpose.` comment block describing what + why.
- Cross-platform: support Linux / macOS / Windows Git Bash. Never pass MSYS paths
  (`/c/...`) as string args to Windows-native `node`/`python` — pipe via stdin or
  `cygpath -w`. See [gotchas.md](gotchas.md).
- Degrade gracefully when an optional external (`tree`, `ctags`, `rg`, `qmd`, `node`) is missing — detect, warn, fall back; never hard-fail the whole script.
- Prose handed to a script or written to a file goes on stdin from a quoted heredoc (`<<'EOF'`), never inside `"..."` or `echo "..."`: double quotes run backticks and expand `$`, and the text is saved changed without an error. Scripts here that take prose read it from stdin (`bin/secret-scan.sh -`, `bin/user-lines.sh`), and the protocol asks the same of the agent.
- Shared logic goes in `bin/lib/*.sh` and is `source`d (e.g. `slug.sh`), not duplicated.
- `shellcheck`-clean is the bar (referenced in `bin/doctor.sh`, hooks); no CI enforces it yet — run it manually.

## Naming

- Scripts: `kebab-or-single-word.sh` (`merge-settings.sh`, `onboard-report.sh`, `codemap.sh`).
- Slash commands: `commands/<name>.md`, name matches the `/<name>` invocation.
- Doc files in `.claude-docs/`: flat, lowercase; prefix-grouped when a category grows
  (`protocol_*.md`, `format_*.md`) per the protocol's "Knowledge store organization".
- Env: `CLAUDE_HOME` (default `~/.claude`) is the install root; respect the override everywhere.

## Markdown

- YAML frontmatter on memory/doc files: `tags: [memory/repo, <semantic>]`.
- Standard links `[text](path)`, **not** wikilinks — they must resolve outside Obsidian.
- Tables for routing/index; one fact per row.

## Tests

No automated test suite. `bin/doctor.sh` is the health check / validation harness —
run it after changes to install/hooks/settings handling.
