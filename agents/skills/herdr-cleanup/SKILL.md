---
name: herdr-cleanup
description: Tidy the Herdr sessions, task locks and worktrees the harness recorded. Reports first (default) and closes only what is really gone, unless you ask for live sessions too — so "clean up my herdr sessions" is a safe, repeatable command instead of an improvised reap. Use it after a task, when the sidebar fills up, or when a lock from a crashed run is in the way.
metadata:
  kind: housekeeping
  writes: "nothing in the repo (closes Herdr tabs and drops stale records under ~/.cache/harness)"
---

# herdr-cleanup

Sessions started by harness leave records in `~/.cache/harness/`. When the TUI
crashes, a tab is closed manually, or the machine reboots, **only the record
remains**. This skill reconciles records with live Herdr entities and cleans up.

**Default is report only.** Even with `--apply`, **nothing is closed until the
list is shown and approved** (interactive `[y/N]` if a TTY exists; without a TTY
it does nothing and exits 2; `--apply --yes` only after approval). Live sessions
are untouched unless `--include-live` is explicit (never "close everything"
like `reap`).

## From a rough request to execution

| User says | Run |
|---|---|
| "Clean up my herdr sessions", "anything piling up?" | `~/.local/share/harness/bin/herdr-cleanup.sh` (report only; default scope is **this executor's stable name**. A long-lived coordinator pane mixes in other chats, so narrow to names created in this chat with `--name`) |
| "Clean everything", "other sessions too" | `herdr-cleanup.sh --all-owners` |
| "Delete the finished ones" | First run `herdr-cleanup.sh` to list → **show the list and get approval** → `herdr-cleanup.sh --apply --yes` |
| "Idle ones too" | Same flow plus `--include-live` (after approval: `--apply --yes --include-live`) |
| "Check worktrees too" | Add `--worktrees` (only **this executor's**; clean ones are removed by `--apply`, dirty ones only reported; other sessions' registered ones need `--all-owners`). Unregistered worktrees show `skip (unregistered)` and are never removed by flags. Only clean worktrees clearly created in this chat may be removed after approval with `git worktree remove` (branches remain) |
| "Only remove X" | `herdr-cleanup.sh --name X` → approve → `--apply --yes --name X` |
| "Any leftover locks?" | `herdr-cleanup.sh --only locks` |
| "Unread reports?" / "inbox piling up?" | `herdr-cleanup.sh --only inbox` (other coordinator: `--boss NAME`; **read only**) |
| "Clean up X's (coordinator's) records" / "pane is gone" | `herdr-cleanup.sh --owner X` → approve → `--apply --yes --owner X` |

**Always confirm with the human before closing.** `--apply` alone closes
nothing (without a TTY it exits 2). Add `--yes` only after showing the list and
getting approval.

## What it inspects

| Kind | Record location | Meaning of "clean up" |
|---|---|---|
| `consult` | `~/.cache/harness/herdr-consult/*.json` | Legacy consult.sh records. No longer created; if present, close tabs without an agent / idle and delete the record |
| `agents` | `~/.cache/harness/herdr-agents/*.json` | Same (closes via `herdr-agent.sh close`, so worktrees are cleaned too) |
| `locks` | `~/.local/share/harness/locks/*.lock` | Release expired execution locks |
| `inbox` | `~/.cache/harness/inbox/<boss>/` | **Does nothing (display only)**. Lists unread reports/counts and `.watch/` locks/`.since`/logs. Cleanup is `herdr-agent.sh inbox <boss> read` → `ack` → `clear` |
| `--worktrees` | `~/.herdr/worktrees/<repo>/` | Worktrees without records. **Clean ones are removed with `git worktree remove`** (branch remains); dirty ones only reported. **Default: this executor only** (`herdr-agent.sh` records the owner under `~/.cache/harness/herdr-worktrees/`). Other sessions' registered ones need `--all-owners`. **Unregistered worktrees show `skip (unregistered)` and are never removed by any flag** |

## Usage

```bash
~/.local/share/harness/bin/herdr-cleanup.sh                  # report (safe)
~/.local/share/harness/bin/herdr-cleanup.sh --apply          # list + confirm (stops without TTY)
~/.local/share/harness/bin/herdr-cleanup.sh --apply --yes    # run after approval
~/.local/share/harness/bin/herdr-cleanup.sh --apply --yes --include-live
~/.local/share/harness/bin/herdr-cleanup.sh --only agents --only locks
~/.local/share/harness/bin/herdr-cleanup.sh --name codex-review-1983 --apply --yes
```

- The leading `Scope:` line shows the resolved stable name (`agent:<name>` /
  `pane:<id>`), pane id, and inbox boss.
- Record lines are one of `live` (kept) / `close` (will close) / `closed` /
  `released`, with `boss:<name>` (or `boss:-`) at the end.
- Inbox lines show `unread <file>`, `N unread`, `watch <file>` (lock:
  `watcher alive` / `watcher gone`). Untouched even with `--apply`.
- `--only consult|agents|locks|inbox` may be repeated.
- `--boss NAME` selects the inbox (default `$HERDR_BOSS` → `--owner` name → own
  stable name).
- Records without a live Herdr entity: `close` (if Herdr knows it), otherwise
  delete only the record.
- **Records matched by pane name (`via:pane-name`) are never closed even with
  `--apply`.** Live ones are report-only (even with `--include-live`); without a
  live entity only the record file is deleted. Close only via explicit
  `--owner pane:ID` (owner match).
- The parenthesized part of `via:pane-name(owner:pane:w1:p2)` is the recorded
  owner; show the list, get approval, then pass `--owner pane:w1:p2` to close as
  an owner match.

## Scope (this executor by default, not per chat)

Session records store the **starting executor** as `owner`: a stable name that
survives pane removal (`$HERDR_AGENT_NAME` → Herdr's agent name for the pane →
`pane:<id>`), with the raw pane id in `owner_pane`. Delegated children also
record the coordinator as `boss`. `herdr-cleanup.sh` defaults to **this
executor's stable name**:

1. `owner` matches your stable name;
2. legacy record with `owner: pane:P` whose pane `P` currently has your agent name;
3. `boss` matches your name (found even after the coordinator pane is gone).

- Never touch legacy records with empty `owner` or records created by other
  panes/agents.
- Use `--all-owners` for everything, or `--owner agent:NAME` / `pane:ID` /
  `NAME` (= `agent:NAME`) for one executor.
- **Scope is per executor, not per chat.** A pane with a long-lived name like
  `boss-storage` includes tabs from other chats using the same name. When mixed,
  narrow to names created in this chat with `--name` and show that list. Never
  add `--include-live` to the whole report.
- Worktrees without records have no owner and are never deleted by this tool.
  Remove clean ones clearly created in this chat after approval with
  `git worktree remove` (branch remains). Do not use `--all-owners` just for
  those.
- Execution locks behave the same: a lease stores the acquiring pane as `owner`,
  and leases acquired by children this executor started belong to the same
  scope.
- Worktrees behave the same: `herdr-agent.sh` records the owner under
  `~/.cache/harness/herdr-worktrees/`, and cleanup filters by it.

## Do not

- **Never add `--apply --yes` without approval.**
- **Never add `--include-live` to a whole report** (long-lived coordinator panes
  involve other chats; narrow with `--name`, one at a time).
- **Never use `--all-owners` just to delete unregistered worktrees** (affects
  other chats; remove manually).
- **Never delete sessions you did not start** (out of scope unless `--all-owners`
  / `--owner` is given; still show the list first).
- **Never run `herdr-agent.sh reap` unconditionally** (closes all recorded
  sessions, including other work).
- Never close live sessions unless `--include-live` is explicit.
- Never delete worktrees unless `--worktrees` + `--apply --yes` is explicit.
  **Never delete dirty worktrees** (branches remain either way).
- Never delete worktrees matched by pane name (`via:pane-name(...)`); they show
  `skip`. Delete only via explicit `--owner pane:ID` after approval.
- Sessions without records (manually opened panes) are out of scope.

## Afterwards

- Remaining items can be checked with `--status` / `herdr-agent.sh list`.
- To close one task only, use `herdr-agent.sh close NAME` instead of this skill.
