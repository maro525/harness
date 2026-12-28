# Session lifecycle

Agent sessions on Herdr stay alive until closed (there is no TTL). This
document defines when to open and close them.

The principle is **one task = one session**.

- Open a session only when the work actually needs it (do not pre-open).
- Close it **immediately after receiving everything you need from it**.
- When the task or branch changes, recreate with `--new` to avoid context
  contamination.

## By role

| Role | Open when | Close when |
|---|---|---|
| `external-review` | An independent review or design consultation is needed | `close` immediately after accepting / rejecting the answer (keep it open if continuing the same topic) |
| `review` | Entering team-review | Just before PASS moves to deploy, or when FAIL rework is finished |
| `implement` | Entering team-implement | After PR creation (deploy finished) |
| pi / codex (`herdr-agent.sh`) | Delegating that task | When the commit / PR is done |
| manager child (`herdr-agent.sh delegate`) | Manager hands over the first job (`ensure` → `delegate`) | After `ack`ing the report and deciding not to send more work |
| Child manager (`herdr-agent.sh manager --parent`) | Parent manager splits its scope | After `ack`ing the child's report and the scope is finished (parent runs `close`) |

`done` is not a close signal. A `done` / `idle` child still holds a tab, a
process, and context. Closing is a decision made by the manager reading the
report; periodic liveness checks do not close sessions. While a human decision
is pending, keep the session alive. See `agents/skills/manager/SKILL.md`
("5. Clean up") and `agents/skills/pm-mode/SKILL.md` ("Cleanup").

## One manager per session, multiple children allowed

`herdr-agent.sh manager` starts parent and child managers as tabs in the shared
`managers` worktree. It reuses an existing Herdr workspace if present, or
reopens the worktree for the harness `managers` branch. On first use it
creates the worktree from `$HARNESS_MANAGER_ROOT/harness` (default
`~/src`, checkout path from `$HARNESS` or the repo pointer).

`close <manager>` closes the target tab. Workers are cleaned up by each
manager. `--topology` / `--workspace` exit 2 for managers.

| State | Result |
|---|---|
| Name is free | `manager-<label>` |
| Another session holds the same name | `manager-<label>-<suffix>` |
| Same session already has a manager | Reuse current location (`STATE=reused`) |

- `<label>` defaults to the calling repository name. **`--label <name>` works
  from any directory** (when the repo is not local, the chat spans repositories,
  or the subject differs from the current repo). `--label` changes only the
  name.
- Session identity has three levels: `--session` / `$HARNESS_SESSION_KEY` →
  the Herdr pane (`$HERDR_PANE_ID`, stable across renames) → the calling agent
  process (`proc:<pid>:<starttime>`). Cursor has no Herdr pane but each chat
  has one `cursor-agent` process.
- If none resolves, exit 2 (never share silently). Under a shared parent
  process, set `HARNESS_SESSION_PROC=0` and pass `--session <token>`.
- `herdr-agent.sh manager --explain` prints the resolved session
  (`SESSION=` / `SOURCE=`) and ancestors (`ANCESTORS=`) without creating
  anything.
- Each attempt logs one line to `~/.cache/harness/manager.log`
  (`<time> <result> <session> <repo> <name>`). Repeated `no-session` means the
  caller cannot be identified.
- Process detection looks at **ancestor command names** (`cursor-agent`,
  `agent`, `claude`, `codex`, `pi`, `opencode`), not paths.
- `--plan` prints the resolved name and location without creating anything.
- At the end of PM work run `close <manager>`; use `reap` to close many.

### Child managers (`--parent`)

```bash
M=$(~/.local/share/harness/bin/herdr-agent.sh manager)                       # directly under PM (depth 0)
~/.local/share/harness/bin/herdr-agent.sh manager --parent "$M" --label api  # child (depth 1)
~/.local/share/harness/bin/herdr-agent.sh manager --parent "$M" --label web  # another child
```

| Decision | Behavior |
|---|---|
| Name | `manager-<label>`. `--label` is required; the parent name is not included (keeps the sidebar shallow). If taken, a `-<suffix>` is derived from the `(parent, label)` hash. |
| Location | A separate tab next to the parent in `~/src`; no worktree. |
| Reporting | Records `parent` / `boss`; reports arrive in the child's inbox, and the child summarizes to its parent once. |
| Same `(parent, label)` | Reuse (`STATE=reused`). |
| Depth | `depth` = parent + 1. `--parent` beyond `HARNESS_MANAGER_MAX_DEPTH` (default 3) exits 2; delegate to workers instead. |
| Only managers can be parents | `--parent` verifies a live `manager-*` record (PMs do not create child managers directly). |
| Self as parent | Pass `--parent <own name>` to split your own scope. Only a label that would collide with the parent name is rejected. |
| Starting from inside a manager pane | `manager` without `--parent` exits 2; pass `--parent <own name>`. |
| Cleanup | `herdr-cleanup.sh --owner <parent>` lists child managers and workers with `via:boss`. |

## Work happens inside the repository (`worker`)

Managers start work children with
`herdr-agent.sh worker <name> --kind claude --repo ~/src/<repo>`. **Only the
location is decided by the script.**

| Checkout state | Placement |
|---|---|
| No active child (`working` / `blocked` tab) | The repository checkout (tab) |
| An active child exists | A worktree on `feature/<name>` (`OCCUPIED=` reports it) |

- Never let two agents touch the same checkout at once; parallel work becomes
  worktrees.
- `done` / `idle` tabs, managers, and consult sessions do not count as active.
- `--plan` previews the placement.
- To choose a location yourself, use `ensure --topology tab|workspace|worktree`.

## Where sessions open (topology)

Herdr structure is workspace → tab → pane. `herdr-agent.sh ensure --topology`
selects where a session goes (external-review sessions use `tab`).

**Always create agent sessions inside Herdr.** Never use `tmux`, `screen`,
`nohup`, or `claude --bg` — they are not recorded and fall outside `--status`,
`close`, and `herdr-cleanup.sh`. If Herdr is unavailable, stop and ask; only
one-shot research/drafting may use `external-ask.sh` (which creates no
session).

| Topology | What it does | Use when |
|---|---|---|
| `tab` (default) | A new tab in the caller's workspace (or `--workspace <id\|label>`) | Parallel work in the same repo without dirtying the current workspace |
| `workspace` | A dedicated workspace for that repository (with tab and pane) | Working on **another repository** |
| `worktree` | Creates a git worktree and opens workspace + tab (`~/.herdr/worktrees/{repo}/{branch}`) | Isolating a task in the same repo (`--branch` / `--base`) |

- `tab` uses the caller's workspace id (`HERDR_WORKSPACE_ID`), falling back to
  `workspace create` when missing/stale.
- `tab` accepts `--workspace <id|label>` (resolved uniquely from
  `herdr workspace list`; ambiguous/missing exits 2 without creating anything).
- A workspace joined via `--workspace` is **not owned** by this tool: `close`
  closes only the tab. (`--workspace` is `tab`-only; `workspace` / `worktree`
  exit 2.)
- Workspaces created with `workspace` / `worktree` **are owned**: `close` closes
  the whole workspace.
- A `worktree` session's `close` also removes the worktree
  (`herdr worktree remove`, no `--force`; uncommitted changes close only the
  workspace with a warning). **Branches remain** (they are artifacts).
- Never close manually created workspaces / tabs / worktrees (ownership flag).
- **Manual worktrees (`git worktree add <path>`) must use the same root** (`$HOME/.herdr/worktrees/{repo}/{branch}`); relative paths escape
  `herdr-cleanup.sh` and accumulate clutter (`checks/worktrees.sh` warns).

## Inbox and watcher lifecycle (manager pattern)

Managers do not wait for children. A child → manager report arrives in two
stages: **inbox file (source of truth) + notification (hint)**.

Shared instructions live on the optional **board**, not in the inbox
(`docs/optional/board.md`). Reports are read once; board entries stay effective
until `retire`d.

```
~/.cache/harness/inbox/<boss>/          # mode 700; <boss> sanitized to [A-Za-z0-9._-]
├── child-a-20261109-141106.md           # report (immutable, never overwritten)
├── child-a-20261109-142310.question.md  # question from child (--kind question)
├── child-b-20261109-143002.stalled.md   # watcher note (.blocked / .stalled / .gone / .expired)
├── done/                                # acked
├── .last-read                           # files shown by the last read (used by ack)
└── .watch/                              # watcher locks, delegation times, logs
```

| Item | Created | Removed |
|---|---|---|
| Report / question | Child runs `report <boss> <file\|-> --from <child>` (writes tmp, links with `ln` or `mv -n`; existing names get `-2`, `-3`...; header has `from / to / at / kind`) | `inbox <boss> read` → `inbox <boss> ack` moves to `done/` (only what `read` showed; single file via `ack <file>`) → `inbox <boss> clear` deletes |
| Watcher note | Child becomes blocked (once) / stays idle or done past `HERDR_WATCH_GRACE` (default 90s) / missing 3 times / watcher lifetime expires (`.expired`) | Same as reports (`read` → `ack` → `clear`) |
| Watcher process | After a successful `delegate` send, one per delegation via `setsid` (`--no-watch` disables) | Report found / stalled or gone notified / lifetime (`--watch-timeout`, default 2h) expires (notifies `.expired` and stops a still-working child) / re-delegation to the same child succeeds; removes its lock on exit |
| Request file | `delegate` creates `$TMPDIR/harness-agent/<child>-<ts>-<rand>/request.md` (dir 700, file 600; `ask` still overwrites `<name>.request.md`) | Not cleaned automatically (`$TMPDIR` cleanup) |
| `.watch/` locks and logs | Watcher start | Watcher exit (locks); leftover locks and logs are removed by `clear` |

- Notifications are a single line via `herdr agent prompt <boss>`; if the boss
  is not an agent or is blocked, `herdr notification show`; if Herdr is
  unreachable, a stderr warning. **In all cases the inbox retains the report**,
  so managers check `inbox <boss>` at milestones.
- `clear` **never deletes unread reports**. Read and `ack` first.
- Re-delegating to the same child stops the previous watcher once the send
  succeeds. A failed send (child blocked, exit 1) keeps the previous watcher and
  delegation time.
- Notification lines and inbox headers strip newlines/control characters.
- **When the watcher lifetime expires, stop the child as well as the watch.**
  A single turn can spin for hours (e.g. a pi session repeating the same
  `grep` thousands of times). How to stop is chosen by `HERDR_WATCH_STOP`:
  - `interrupt` (default): send Esc if still `working`, then Ctrl+C after 5s.
    Stops only the turn; the scrollback and record remain readable by the boss.
  - `close`: close the session entirely (worktree cleanup follows `close` rules).
  - `none`: do not stop (for known long-running delegations).
  - First line of defense is pi's `loop-guard` extension: it interrupts a turn
    after 5 repeats in the last 10 calls or after 300 turns. Herdr is the
    second line.

At task end (manager):

```bash
~/.local/share/harness/bin/herdr-agent.sh inbox manager-<repo>          # any unread reports?
~/.local/share/harness/bin/herdr-agent.sh close child-a                 # close children (or reap)
~/.local/share/harness/bin/herdr-agent.sh inbox manager-<repo> clear    # remove read reports and watcher leftovers
```

## Record ownership (owner and boss)

`herdr-cleanup.sh` decides scope by who started a record. Pane ids disappear
when panes close, so records also keep stable names.

Three terms: **session** is a Herdr agent session (pane / tab), **owner** is
the stable name of its launcher, and **chat** is the human-facing
conversation. Cleanup scope is determined by owner, not chat.

| Field | Value | Written by |
|---|---|---|
| `owner` | Stable launcher name `agent:<name>`, or `pane:<id>` when no name is available | `herdr-agent.sh ensure` (state file and worktree registry) |
| `owner_pane` | Raw pane id used to resolve `owner` | Same |
| `boss` | Manager name the child reports to | `herdr-agent.sh delegate` |

`boss` is the recipient of results. Synchronous `ask` / `external-review`
sessions have no boss.

- Resolution order for the stable name: `$HERDR_AGENT_NAME` →
  `herdr agent get "$HERDR_PANE_ID"` agent name → `pane:$HERDR_PANE_ID`. Without
  Herdr it falls back to the pane id (`report` / `inbox` / cleanup still work).
- Fields are additive; records without `boss` or with `owner: pane:<id>` remain
  readable.

`herdr-cleanup.sh --owner` accepts `agent:NAME` / `pane:ID` / bare `NAME`
(= `agent:NAME`) and matches:

1. record `owner` matches;
2. record `owner` is `pane:P` and pane `P`'s current agent name is `NAME`;
3. record `boss` is `NAME`.

Records matched by rule 2 are **not closed** (pane ids can be reused). They are
marked `via:pane-name`, reported only (`--include-live` still does not close),
and only the record file is removed. To close them, pass the explicit
`--owner pane:ID`. Rule 3 matches carry `via:boss`.

```bash
~/.local/share/harness/bin/herdr-cleanup.sh --owner boss-a              # records for boss-a even after its pane is gone
~/.local/share/harness/bin/herdr-cleanup.sh --only inbox --boss boss-a  # unread reports and .watch/ leftovers (read-only)
```

The report's first line is `Scope: agent:boss-a (this owner; pane w1:p2, boss
boss-a — ...)`. Each record line ends with `boss:<name>` (or `boss:-`).

The `inbox (<boss>)` section lists unread file names/counts and `.watch/`
locks/`.since`/logs without acking or deleting anything. Cleanup remains
`herdr-agent.sh inbox <boss> read` → `ack` → `clear`. The boss is resolved from
`--boss`, `$HERDR_BOSS`, then the `--owner` name (default: your own stable name).

## Task boundary rules

Session, branch, and workspace names follow [`naming.md`](naming.md).

1. **Start**: close leftover sessions from the previous task (or `--new`).

   ```bash
   ~/.local/share/harness/bin/herdr-agent.sh list
   ~/.local/share/harness/bin/herdr-agent.sh reap
   ```

2. **End** (before writing the completion report): close what this task opened.

   ```bash
   ~/.local/share/harness/bin/herdr-agent.sh close <name>
   ```

3. **Unsure**: check `--status` / `herdr-agent.sh list` and close idle,
   unneeded sessions.

4. **Never run the same task in two sessions**: TASK_FILEs are per branch, so
   records alone cannot prevent duplication. Orchestrate acquires a lease at
   STEP 2 and refuses to start if it cannot.

   ```bash
   ~/.local/share/harness/bin/task-file.sh lock acquire --linear-id={LINEAR_ID} --feature={feature} --runner={claude|cursor|pi}
   ~/.local/share/harness/bin/task-file.sh lock refresh --linear-id={LINEAR_ID} --runner={runner}   # each STEP
   ~/.local/share/harness/bin/task-file.sh lock release --linear-id={LINEAR_ID} --runner={runner}   # end / abort
   ~/.local/share/harness/bin/task-file.sh lock show    --linear-id={LINEAR_ID}                    # current holder
   ```

   - Leases live at `~/.local/share/harness/locks/{repo}-{LINEAR_ID}.lock`
     (expire after 45 minutes; forgetting to refresh lets another runner take
     over).
   - If `acquire` exits 1, report the displayed holder (runner / started / cwd
     / task_file) and elapsed time to the user and stop. Only `--takeover`
     forcibly steals a lease.
   - When resuming a TASK_FILE (follow-up / single-phase), pass
     `--task-file={TASK_FILE}`.

## Safety

- `--close` / `reap` close a tab **only if this tool created it**
  (`tab_owned` in the state file). Borrowed tabs close only the pane.
- Manually opened panes/tabs are untouched (only recorded sessions are
  managed).
- If Herdr's `[session] resume_agents_on_restore` is enabled, agents are
  restored when the Herdr server restarts. Disable it if closed sessions must
  not come back (note it also disables restoring your regular sessions).

## Command reference

| Goal | Command |
|---|---|
| Ask and receive an answer (synchronous) | `external-review` (other model family) / `ask` a manager |
| Run in parallel and collect reports (asynchronous) | `herdr-agent.sh delegate` + `close` / `reap` |
| List recorded sessions | `herdr-agent.sh list` |
| Close one | `herdr-agent.sh close NAME` |
| Close all | `herdr-agent.sh reap` |
| Reconcile records and cleanup (recommended) | `herdr-cleanup.sh` (report by default) / `--apply` / `--apply --yes` / `--apply --yes --include-live` |
| Find records of a manager whose pane is gone | `herdr-cleanup.sh --owner BOSS` |
| Check unread reports (read-only) | `herdr-cleanup.sh --only inbox [--boss BOSS]` |
| Close only one kind | `herdr-agent.sh reap --kind pi` |
| Recreate with fresh context | `herdr-agent.sh restart NAME` |
| Read terminal tail | `herdr-agent.sh read NAME` |
| Give work to a child and return (manager) | `herdr-agent.sh delegate CHILD REQUEST --boss BOSS` |
| Report to the boss | `herdr-agent.sh report BOSS FILE --from CHILD` (`--kind question`) |
| Inbox operations | `herdr-agent.sh inbox [BOSS] [list\|read\|ack\|clear] [CHILD\|FILE]` |
