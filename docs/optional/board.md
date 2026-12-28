# Board (optional)

**A shared place for instructions that apply to all managers.** If the inbox
is "read one report delivered to your boss once", the board holds instructions
that stay effective until retired.

When a human says "use codex from now on" in one chat, copying that into every
manager's request risks omissions and rewording. Posting it once on the board
reaches both running and future managers.

> This module is optional. Without using it, managers receive instructions
> through requests and their inbox. The core workflow does not depend on it.

```
${XDG_DATA_HOME:-~/.local/share}/harness/board/
├── 0001-20261221-140500.md     # active instructions (in order)
├── 0002-20261221-151200.md
└── retired/                    # retired copies (kept)
    └── 0003-20261221-160000.md
```

```
id: 0001
from: pm-myapp
at: 2026-12-21T14:05:00+09:00
scope: managers
until: 2026-12-31              # only when a human gave a deadline

Use codex for new work until the claude tokens are back.
```

## Two delivery paths

| | What | When to read |
|---|---|---|
| Source of truth | `board/NNNN-*.md` | `herdr-agent.sh board` (right after starting, at milestones) |
| Delivery | `kind: board` in each manager's inbox | Notification → `inbox <self> read` → `ack`. Delivered copies may be cleared. |

**`ack` does not end an instruction.** The inbox copy is only a delivery
receipt; the board file decides whether it is active. Entries no longer shown
by `board` are inactive.

## Commands

```bash
# Active instructions, one per line ("none" when empty)
~/.local/share/harness/bin/herdr-agent.sh board

# Full text (no args = all active; with id, includes retired entries)
~/.local/share/harness/bin/herdr-agent.sh board read
~/.local/share/harness/bin/herdr-agent.sh board read 0003

# Post (file or stdin). Defaults to also delivering to all manager inboxes
~/.local/share/harness/bin/herdr-agent.sh board post - --from pm-myapp <<'EOF'
Use codex for new work until the claude tokens are back.
EOF

# Conditional (deadline). Expired entries disappear from `board`
~/.local/share/harness/bin/herdr-agent.sh board post /tmp/notice.md --from pm-myapp --until 2026-12-31

# Deactivate (file moves to retired/)
~/.local/share/harness/bin/herdr-agent.sh board retire 0001
~/.local/share/harness/bin/herdr-agent.sh board retired     # retired entries
```

`--scope` selects recipients:

| Value | Recipients |
|---|---|
| `managers` (default) | Sessions with a `manager_repo` record (direct and child managers) |
| `all` | Above, plus bosses that already have an inbox (PMs receiving manager reports) |

Workers do not receive board entries. **Managers must copy any instruction a
child needs into the request.**

## Who writes

- A **human** (directly from a terminal), or a **PM acting on a human's
  instruction** (per `pm-mode`).
- A manager may only post text a human gave it directly (manager skill, rule
  13). It must not post policies it invented.
- Post text **as the human said it**. Do not add conditions or reword.

## It is a natural-language board

The board body is **natural language**; machines do not read it. Nothing
enforces it; managers follow it at their discretion.

- Only the header (id, scope, deadline) is machine-parsed. The body has no
  fixed format and none is planned.
- Entries past `--until` disappear from `board` but the file remains. Use
  `board retire` to really remove them.
- **Write the condition and the replacement in one line.** "claude is
  unavailable" alone may lead a reader to copy `--kind claude`; name the
  alternative CLI and what to do with phases.
- Prefer concrete names; readers include managers and children without this
  document's context.

Example (a human posts this and edits `phase-map.conf` separately):

```
id: 0004
from: human
at: 2026-12-21T14:05:00+09:00
scope: managers

Claude tokens are exhausted. Start new children with --kind codex until it
recovers. Set phase-map.conf to entries without claude; do not run orchestrate
until then. Retire this entry when it is back.
```

## What the board does not do

- **It does not change configuration.** Defaults such as "codex by default"
  belong in `~/.config/harness/phase-map.conf` (phases) and the manager's `--kind`
  (child CLI). The board only communicates changes.
- **Not for one-person instructions.** Use `ask` / `delegate`.
- **Not a replacement for reports.** Child reports go to the inbox
  (`docs/session-lifecycle.md`).

## Implementation

The `board` subcommand of `scripts/herdr-agent.sh`. Like `report` /
`inbox`, it works without the Herdr server (only notifications fail). Posting
uses a `mkdir` lock to allocate ids sequentially. Tests: `tests/board.sh`.
