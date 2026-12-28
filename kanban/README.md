# taskboard

A read-only kanban board over the `TASK_FILE` markdown documents that
`/orchestrate` and the `startproject` / `team-implement` / `team-review` /
`deploy` skills write to `~/.local/share/harness/tasks/{repo}/task-{LINEAR_ID}-{feature}.md`
(outside the repository; the legacy in-repo `.claude/docs/decisions/` still works).

Point it at a folder, get a board.

```bash
python3 -m taskboard ~/.local/share/harness/tasks/myapp --open
python3 -m taskboard -r ~/.local/share/harness/tasks          # every repository
```

No dependencies. Python 3.11+ standard library only.

## Install

Install once as an editable tool and `taskboard` works from any directory:

```bash
uv tool install --editable ~/src/harness/kanban
taskboard --recursive ~/src --open
```

`--editable` matters. The tool environment points at this source tree rather
than a copy, so edits here take effect on the next run with no reinstall.
Reinstall only when `pyproject.toml` changes -- a new dependency or a renamed
entry point -- via `uv tool install --editable --force ~/src/harness/kanban`.

Run it on a new machine once per machine; the install lives in
`~/.local/share/uv/tools`, not in this repo.

Without installing, `python3 -m taskboard` still works, but only with this
folder as the working directory.

## Why it exists

`/orchestrate` keeps the whole pipeline in one place, so the `status:` field in
each task file stays accurate. Run the phases in separate agents instead --
`/startproject` in agent A, `/team-implement` in agent B -- and nobody owns that
field any more, because only the orchestrator ever wrote it.

That is not hypothetical. Across 1,449 real task files, **338 (23%)** declared a
phase behind what the file actually contained: `status: planning` on documents
whose `## Deploy` section already held a merged PR URL.

So this board does not trust `status:` on its own. It reads two signals and
takes the furthest-along one, and it tells you when they disagree.

## Usage

```bash
# one repository
python3 -m taskboard ~/.local/share/harness/tasks/myapp

# several repositories
python3 -m taskboard ~/.local/share/harness/tasks/myapp ~/.local/share/harness/tasks/otherapp

# every repository (searches for folders holding task-*.md)
python3 -m taskboard --recursive ~/.local/share/harness/tasks

# legacy in-repo layout still works
python3 -m taskboard --recursive ~/src

# no server, just a summary
python3 -m taskboard --print --recursive ~/.local/share/harness/tasks

# add the Agents / Timeline views (FOLDER defaults to ${XDG_DATA_HOME:-~/.local/share}/harness/tasks)
python3 -m taskboard --harness --open
```

| Flag | Meaning |
|---|---|
| `-r`, `--recursive` | Treat each argument as a tree to search, not a task folder |
| `-p`, `--port` | Port (default 8787) |
| `--host` | Bind address (default `127.0.0.1`) |
| `--poll SECONDS` | Change-detection interval (default 1.0) |
| `--open` | Open a browser on start |
| `--allow-host HOST` | Also accept this `Host` header (repeatable). Only needed behind a reverse proxy that forwards the original `Host`, such as `portless <name> --tailscale` |
| `--print` | Print a text summary (including waiting questions) and exit. Exits 1 when no task was found, except with `--harness`, where the agent summary is the point and the exit is 0 |
| `-v`, `--verbose` | Log HTTP requests |
| `--harness` | Add the Agents and Timeline views (see below). Off by default; FOLDER becomes optional |
| `--no-herdr` | With `--harness`: never call `herdr agent list` |
| `--herdr-poll SECONDS` | With `--harness`: `herdr agent list` interval (default 3) |

## How a card gets its column

Columns are `planning → implementing → review → deploy → done`, plus `unknown`
for files with no usable signal.

**Declared** — the `status:` field from `## Meta`, or from YAML frontmatter if
`## Meta` does not define it. Normalized against the values that actually occur
in the wild: `done`, `completed`, `in-review`, `in_review`, `in review`,
`implemented`, `pr-open`, `deployed`, `planning`, `in-progress`, and so on,
including bold/backtick wrapping and trailing commentary like
`done (PR #24 In Review)`. This covers 98.8% of real values; anything else is
treated as no signal rather than guessed at. `in-review` / `pr-open` mean the
PR is open and awaiting merge, so they map to **deploy** (where `/orchestrate`
leaves a finished task); the review phase itself is `reviewing`.

**Evidence** — which process sections hold real content (template comments,
`N/A`, `未着手` (legacy "not started") and similar placeholders do not count, and neither do bare
headings: a `## startproject` holding only `### Brief / Design / Plan` and
comments is empty): `## startproject`, `## team-implement`, `## team-review`,
`## deploy`. Only the `##` heading decides the section; the `### round {m}` / legacy `### {m}回目`, `### option {k}` / legacy `### 案 {k}`
sub-headings and the `AI:` / `採用:` (adopted) lines inside them do not
move a card. Files written before the current layout are still read: the old
section names (`## Brief`, `## Implementation Notes`, `## Review`) count for
the same phases, and so do their Decision Log entry prefixes
(`- [startproject]`, `- [team-implement]`, `- [team-review]`, `- [deploy]`).
Those prefixes are matched only at the start of a list item; a `[deploy]`
mentioned in prose is not evidence that deploy ran.

One cap on evidence: when the latest review round (`### round {m}` / legacy `### {m}回目`) under `## team-review`
carries a FAIL verdict (`**VERDICT: FAIL**`, `#### 判定: FAIL` and the other
spellings in use), the task was sent back at Gate 2, so the review content
counts as evidence of **implementing**, not review. A later round (`### round {m+1}` / legacy `### {m+1}回目`)
with a PASS lifts the cap again; a filled `## deploy` always wins over it. The
verdict is the last one written under the highest round number, so a second
AI's PASS on the same round overrides an earlier FAIL. Verdicts and round
numbers are internal to this classification and are not shown on the card.

**The column** is whichever is further along, with one asymmetry: only
`declared` may assert `done`. Completion is a claim about intent, and no amount
of file content can demonstrate it.

When evidence runs ahead of `status:`, the card is flagged **stale** — an amber
badge, and a `--print` listing. That flag is the point of the tool, not a
defect: it shows you exactly which tasks moved on without anyone updating the
file.

## Pending questions

`/orchestrate` relays its questions to the Linear issue and records each one in
`.claude/logs/ask-{LINEAR_ID}-{phase}-{YYYYMMDD-HHMM}.md` (see the Linear question-relay section in `claude/commands/orchestrate.md` and `docs/optional/linear.md`). The board reads those logs so
a task that is blocked on a person is obvious at a glance.

- **Where it looks.** For the legacy `.claude/docs/decisions` layout, only the
  sibling `.claude/logs` folder, non-recursively. A task folder outside that
  layout (including `~/.local/share/harness/tasks/{repo}/`) gets no questions:
  there is no well-defined logs folder to trust.
- **What counts.** The last `#### 待機状態` (waiting-state) block in the file is the current
  one (later rounds are appended under `## 往復 {r}`). These literal tokens
  are the current log format. Only `state: waiting` is
  shown; `resolved`, `expired` and `terminal` are not. If one task has several
  waiting logs, the newest `posted_at` wins, then the newest file.
- **On the card.** A blue highlight and a `waiting` badge, plus the question
  summary (up to three `- 質問:` items or `Q1.` lines, else the first prose
  line, capped at 160 characters), how long ago it was asked, the time left
  until `deadline`, and a link to the Linear comment. A question still waiting
  after its deadline turns red and reads "overdue" -- it is never hidden.
- **Filters.** "Waiting questions only" narrows the board; search also matches
  the summary. Waiting cards sort first in each column, and the header shows
  `N waiting`. `--print` lists them too.
- **Live.** The ask logs join the same stat sweep as the task files, so
  answering (the log flips to `resolved`) clears the highlight within a poll or
  two. They are cached separately: a log change never reparses a task file.
- **Time is computed in the browser** and redrawn every 30 seconds (paused
  while the tab is hidden). The JSON carries only the ISO timestamps, so the
  payload and its `ETag` change only when a log changes.
- **Untrusted content.** The logs quote Linear. Everything is HTML-escaped,
  and only `https://linear.app/` URLs become links.

## Harness view (`--harness`)

Three views share one page, switched by the tabs or the URL hash: `#/board`
(the board above, unchanged), `#/agents` and `#/timeline`. Selecting an agent,
a timeline row or a card opens a detail panel (`?sel=agent:NAME` or
`?sel=task:PATH`, so a selection can be bookmarked).

**Data comes only from the harness's own records.** The agents' conversation
logs (JSONL) are never read.

| Source | Gives |
|---|---|
| `herdr agent list` (every 3 s, 2 s timeout) | Which sessions are alive, and their status (`idle` / `working` / `done`) |
| `~/.cache/harness/herdr-agents/*.json`, `herdr-consult/*.json` (legacy consult.sh records) | Who started whom (`boss`, `owner`), kind, model, repo, `created` |
| `~/.cache/harness/inbox/<boss>/` (and `done/`, newest 50) | Reports and questions; header plus a 300-character preview |
| `$HARNESS_LOCKS_DIR` or `~/.local/share/harness/locks/*.lock` | Held task locks (`updated_epoch + ttl` judges expiry, in the browser) |
| `~/.cache/harness/herdr-worktrees/*.json` | Worktrees handed to agents (path, branch) |
| `task-*.md.ai.log` beside each TASK_FILE | Which AI finished which phase |

`XDG_CACHE_HOME` / `XDG_DATA_HOME` / `HARNESS_LOCKS_DIR` are honoured the same
way the scripts honour them.

- **Parent (boss)** is `boss`, else `owner: agent:X`, else the session sitting
  in the pane named by `owner: pane:…` / `owner_pane`. Bosses without a record
  or a live session appear as a "(no record)" group.
- **A reused name.** When a record's `pane` disagrees with the live session of
  the same name, the record is from an earlier session: live data wins and the
  record is flagged "old record".
- **Status** is the live status; `ended` when a successful `herdr agent list`
  does not include the agent; `unknown` when herdr is missing, hangs or is
  disabled. The header then says `herdr: unavailable (reason)` and the tree is
  drawn from the records alone. Ended agents older than 24 h are hidden unless
  the toggle is on.
- **Tasks** link to an agent through its worktree's branch (the TASK_FILE's
  `branch:`), or through a lock's `task_file`.
- **Timeline** is rebuilt from the files on every change, nothing is stored:
  delegations (`created`), inbox messages (`at:`), lock acquisitions
  (`started`), worktrees and phase completions (`ai.log`), last 24 h, newest
  500.
- Lock heartbeats (`updated_epoch`) are reported to the minute, so a held lock
  does not bump the version every second.

## Design notes

**There is no filesystem watcher, deliberately.** Measured on the 1,449-file
corpus:

| operation | time |
|---|---|
| `os.scandir` + `stat` over every file | 6.5 ms |
| read and parse all 11 MB | 55 ms |
| pruned `os.walk` of a whole source tree | 133 ms |
| naive `rglob` of the same tree | 8,400 ms |

A stat sweep at 1 Hz costs under 1% of a core, so a watcher buys nothing — and
it would cost something real. On WSL2, inotify never fires for files on
Windows-mounted `drvfs` paths (`/mnt/c/...`,
[microsoft/WSL#4739](https://github.com/microsoft/WSL/issues/4739), open since
2019), and `watchdog` only falls back to polling when its observer fails to
*initialize*. On drvfs inotify initializes fine and simply stays silent, so a
watcher-based board would stop updating with no error at all. Stat polling
behaves the same on every filesystem.

The `rglob` row is the other half of the lesson: **directory traversal, not
parsing, is the cost.** Scanning targets the folders it is given, and prunes
`node_modules`, `.git`, build output and `worktrees` when asked to discover.
Parsed results are cached on `(mtime_ns, size)`, so a rescan of an unchanged
tree takes ~5 ms.

**Updates** go out as an SSE stream carrying only a version token; the client
then refetches `/api/board` with `If-None-Match`, so an unchanged board costs a
bare `304`. SSE over HTTP/1.1 is capped at 6 connections per origin, so if the
stream cannot be held — most likely because the board is open in many tabs — the
client falls back to polling rather than silently going stale.

**The `Host` header is pinned to loopback.** The board has no authentication
and serves absolute paths, branch names and task titles. CORS stops a
cross-origin page from reading a response, but DNS rebinding sidesteps it: a
hostile page can point its own domain at `127.0.0.1` and then be same-origin.
Checking `Host` closes that. A reverse proxy that forwards the original `Host`
(portless, Caddy, Tailscale `serve`) is therefore refused with `403` until its
hostname is named with `--allow-host`. Allow exactly that hostname; the check
exists to make this decision explicit rather than to be switched off.

**The parser never raises.** Other agents write these files while the board
reads them, so reads tolerate partial content and a file that cannot be
understood shows up as a card with a parse error rather than disappearing.

## Endpoints

| Path | Purpose |
|---|---|
| `/` | The board |
| `/api/board` | JSON snapshot, `ETag` / `If-None-Match` |
| `/events` | SSE change stream: `event: change` (board version); with `--harness` also `event: activity` |
| `/api/activity` | `--harness` only (404 otherwise): agents, inbox, locks, worktrees, timeline; `ETag` / `If-None-Match` |
| `/healthz` | Liveness |

`/api/board` returns one object per card with `phase`, `declaredPhase`,
`evidencePhase` and `staleStatus`, so the classification is inspectable rather
than buried. The review verdict that feeds `evidencePhase` is not exposed.

Each card also has `question`: `null`, or the waiting question as
`{phase, path, summary, commentUrl, postedAt, deadline, round}` (times are ISO
8601 strings or `null`). The top level has `waitingCount`.

## Development

```bash
uv run --with pytest python -m pytest tests -q
uvx ruff check . && uvx ruff format --check .
```

The tests encode the malformed shapes found in the real corpus — non-standard
filenames (`task-NOID-…`, `task-adhoc-…`), YAML frontmatter alongside `## Meta`,
freeform `tier:` suffixes, placeholder section bodies, and status strings whose
trailing commentary contradicts the status itself.
