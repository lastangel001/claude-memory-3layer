#!/usr/bin/env bash
# bin/transcript-export.sh — export Claude Code session transcripts (.jsonl) to
# searchable markdown under the project's memory tree (verbatim recall layer).
#
#   ~/.claude/projects/<slug>/*.jsonl
#     -> ~/.claude/projects/<slug>/memory/raw/transcripts/<session-id>.md
#
# Why: everything the model didn't explicitly write to SESSION.md dies at
# compact/wipe. Claude Code already keeps the verbatim record — this makes it
# reachable via /recall (qmd indexes ~/.claude/projects recursively).
#
# Privacy:
#   - <private>...</private> blocks are stripped from the export
#   - a project with .claude-private in its root is skipped entirely
#   - opt-out: touch ~/.claude/.transcript-export-disabled
#
# Incremental: a .jsonl is skipped when its export is already newer.
# Window: a session whose last entry is older than TRANSCRIPT_KEEP_DAYS
#   (default 30) is not exported. The last ENTRY, not the date of the file.
# Rotation: exports older than TRANSCRIPT_KEEP_DAYS are deleted.
# Cap: TRANSCRIPT_MAX_BYTES (default 300000) per file. A longer session keeps
#   its END — the latest turns are what a search after a compaction is for —
#   starting at a message boundary, under a line that says the start is left out.
#
# Health: a run that reaches its end writes .last-export-done next to the
#   exports; doctor.sh compares it with SessionStart's kick-off marker.
#
# Usage: transcript-export.sh [slug]   (default: slug computed from $PWD)

set -euo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
KEEP_DAYS="${TRANSCRIPT_KEEP_DAYS:-30}"
MAX_BYTES="${TRANSCRIPT_MAX_BYTES:-300000}"
[[ "$KEEP_DAYS" =~ ^[0-9]+$ ]] || KEEP_DAYS=30

log() {
  echo "[$(date -Iseconds)] transcript-export: $*" \
    >> "$CLAUDE_HOME/debug/hook-trace.log" 2>/dev/null || true
}

# Opt-out flag file.
[[ -f "$CLAUDE_HOME/.transcript-export-disabled" ]] && exit 0

if [[ -n "${1:-}" ]]; then
  slug="$1"
else
  # shellcheck source=lib/slug.sh
  source "$CLAUDE_HOME/bin/lib/slug.sh"
  _compute_slug
fi

proj_dir="$CLAUDE_HOME/projects/$slug"
out_dir="$proj_dir/memory/raw/transcripts"
[[ -d "$proj_dir" ]] || exit 0

# Privacy: project opted out of memory capture entirely. The hook runs this
# from the project's own folder, so $PWD is its root; a slug given by hand may
# come from anywhere, so the folder recorded as `cwd:` in that project's
# SESSION.md is asked as well. Either one opting out is enough.
_rec_cwd=$(sed -n 's/^[[:space:]]*cwd:[[:space:]]*//p' "$proj_dir/memory/SESSION.md" 2>/dev/null | head -n1 | tr -d '\r' || true)
for _root in "$PWD" "$_rec_cwd"; do
  if [[ -n "$_root" && -f "$_root/.claude-private" ]]; then
    log "skipped (.claude-private present in $_root)"
    exit 0
  fi
done

# Pick a JSON-capable interpreter. _cmd_runs probes that it actually EXECUTES
# (not just present on PATH) — the Windows Store python3 stub passes `command -v`
# but exits non-zero, which would leave `engine=python3` and every export failing.
# shellcheck source=lib/validate-json.sh
source "$CLAUDE_HOME/bin/lib/validate-json.sh"
engine=""
if _cmd_runs python3; then
  engine="python3"
elif _cmd_runs node; then
  engine="node"
else
  log "skipped (no working python3/node for jsonl parsing)"
  exit 0
fi

convert_with_python3() { # $1=src $2=dst
  python3 - "$1" "$2" "$MAX_BYTES" <<'PYEOF'
import json, re, sys, io

src, dst, max_bytes = sys.argv[1], sys.argv[2], int(sys.argv[3])
PRIVATE = re.compile(r"<private>.*?</private>", re.S)
# <memory-record> blocks are hook-injected state, not conversation: indexing
# them would make injected memory recallable as if someone had said it.
RECORD = re.compile(r"<memory-record\b.*?</memory-record>", re.S)

def text_of(content):
    if isinstance(content, str):
        return content
    parts = []
    if isinstance(content, list):
        for item in content:
            # only human/model text; tool_use, tool_result, thinking are noise
            if isinstance(item, dict) and item.get("type") == "text":
                parts.append(item.get("text", ""))
    return "\n".join(p for p in parts if p.strip())

out = io.StringIO()
for line in open(src, encoding="utf-8", errors="replace"):
    line = line.strip()
    if not line:
        continue
    try:
        d = json.loads(line)
    except ValueError:
        continue
    if d.get("isMeta"):
        continue
    typ = d.get("type")
    if typ not in ("user", "assistant"):
        continue
    msg = d.get("message") or {}
    text = text_of(msg.get("content"))
    if not text.strip():
        continue
    who = "User" if typ == "user" else "Assistant"
    out.write(f"**{who}:**\n{text.strip()}\n\n---\n\n")

body = RECORD.sub("", PRIVATE.sub("", out.getvalue()))
if not body.strip():
    sys.exit(3)  # nothing exportable — caller removes empty target
enc = body.encode("utf-8")
truncated = ""
if len(enc) > max_bytes:
    # Keep the end, not the start. A cut in the middle of a character is
    # dropped by errors="ignore"; then move on to the first whole message.
    tail = enc[len(enc) - max_bytes:].decode("utf-8", errors="ignore")
    sep = "\n\n---\n\n"
    cut = tail.find(sep)
    if cut != -1 and tail[cut + len(sep):].strip():
        tail = tail[cut + len(sep):]
    body = tail
    truncated = "*[truncated at size cap: the earlier part of the session is left out]*\n\n"
# newline="\n": text mode on Windows turns every \n into \r\n on the way out,
# which put the file over the cap that was applied just above.
with open(dst, "w", encoding="utf-8", newline="\n") as f:
    f.write(truncated + body)
PYEOF
}

convert_with_node() { # $1=src $2=dst
  node - "$1" "$2" "$MAX_BYTES" <<'JSEOF'
const fs = require("fs");
const [src, dst, maxBytesArg] = process.argv.slice(2);
const maxBytes = parseInt(maxBytesArg, 10);

function textOf(content) {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  return content
    .filter((i) => i && i.type === "text")
    .map((i) => i.text || "")
    .filter((t) => t.trim())
    .join("\n");
}

let out = "";
for (const line of fs.readFileSync(src, "utf8").split("\n")) {
  if (!line.trim()) continue;
  let d;
  try { d = JSON.parse(line); } catch { continue; }
  if (d.isMeta) continue;
  if (d.type !== "user" && d.type !== "assistant") continue;
  const text = textOf((d.message || {}).content);
  if (!text.trim()) continue;
  out += `**${d.type === "user" ? "User" : "Assistant"}:**\n${text.trim()}\n\n---\n\n`;
}
out = out.replace(/<private>[\s\S]*?<\/private>/g, "");
// Hook-injected state is not conversation — keep it out of the recall index.
out = out.replace(/<memory-record\b[\s\S]*?<\/memory-record>/g, "");
if (!out.trim()) process.exit(3);
let buf = Buffer.from(out, "utf8");
let truncated = "";
if (buf.length > maxBytes) {
  // Keep the end, not the start. A cut in the middle of a character decodes
  // to U+FFFD: drop those, then move on to the first whole message.
  let tail = buf.subarray(buf.length - maxBytes).toString("utf8").replace(/^\uFFFD+/, "");
  const sep = "\n\n---\n\n";
  const cut = tail.indexOf(sep);
  if (cut !== -1 && tail.slice(cut + sep.length).trim()) tail = tail.slice(cut + sep.length);
  out = tail;
  truncated = "*[truncated at size cap: the earlier part of the session is left out]*\n\n";
}
fs.writeFileSync(dst, truncated + out);
JSEOF
}

mkdir -p "$out_dir"

# The window is measured from a session's last entry. The date of the file says
# less: Claude Code appends bookkeeping lines that carry no timestamp (cost,
# title, mode) to sessions that ended months ago, and the file then looks as if
# it changed today. GNU date takes the epoch as -d @N, BSD date as -r N.
_cutoff_epoch=$(( $(date +%s) - KEEP_DAYS * 86400 ))
cutoff=$(date -u -d "@$_cutoff_epoch" +%Y%m%d%H%M%S 2>/dev/null \
  || date -u -r "$_cutoff_epoch" +%Y%m%d%H%M%S 2>/dev/null || true)
[[ "$cutoff" =~ ^[0-9]{14}$ ]] || cutoff=""

# $1 = session file. Prints its newest "timestamp" as 14 digits (UTC), or
# nothing when the last 256 KB hold none. The newest, not the last one: a tool
# result may carry a timestamp of its own, from any year.
_last_entry() {
  tail -c 262144 "$1" 2>/dev/null \
    | grep -aoE '"timestamp":"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}' \
    | LC_ALL=C sort | tail -n 1 | tr -cd '0-9' || true
}

exported=0
shopt -s nullglob
for src in "$proj_dir"/*.jsonl; do
  base=$(basename "$src" .jsonl)
  dst="$out_dir/$base.md"
  # Incremental: skip when export is current.
  [[ -f "$dst" && "$dst" -nt "$src" ]] && continue
  # Don't export sessions already past the retention window.
  if [[ -n "$(find "$src" -maxdepth 0 -mtime "+$KEEP_DAYS" 2>/dev/null)" ]]; then
    continue
  fi
  # The file is recent: ask the session itself. No timestamp to read (or no
  # cutoff to compare with) leaves the date of the file as the only evidence.
  if [[ -n "$cutoff" ]]; then
    last=$(_last_entry "$src")
    if [[ "$last" =~ ^[0-9]{14}$ ]] && (( 10#$last < 10#$cutoff )); then
      continue
    fi
  fi

  tmp="$dst.tmp.$$"
  rc=0
  header="---
tags: [memory/transcript]
source: $src
exported: $(date -u +%Y-%m-%dT%H:%M:%SZ)
---

# Transcript $base

"
  if [[ "$engine" == "python3" ]]; then
    convert_with_python3 "$src" "$tmp" || rc=$?
  else
    convert_with_node "$src" "$tmp" || rc=$?
  fi
  if [[ $rc -eq 0 && -s "$tmp" ]]; then
    { printf '%s' "$header"; cat "$tmp"; } > "$dst"
    exported=$((exported + 1))
  fi
  rm -f "$tmp"
done

# Rotation: exports past the retention window are deleted (verbatim layer is a
# rolling window, not an archive — SESSION.md/gotchas carry the distilled truth).
find "$out_dir" -name '*.md' -mtime "+$KEEP_DAYS" -delete 2>/dev/null || true

[[ $exported -gt 0 ]] && log "exported $exported transcript(s) for $slug"

# Completion stamp. SessionStart writes .last-export when it KICKS this script
# off in the background; doctor.sh compares the two to tell "the export ran to
# its end" from "it was started and died" (no interpreter, killed, a crash).
# Every early exit above leaves no stamp on purpose.
date +%s > "$out_dir/.last-export-done" 2>/dev/null || true
exit 0
