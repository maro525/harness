# Architecture

Harness is a layered workflow system for AI coding agents. The **core** is a
four-phase task loop around a markdown TASK_FILE. The **orchestration layer**
uses Herdr to run an optional PM → manager → worker hierarchy on top. **Linear**
and the **board** are optional modules.

## Core flow

```
user request
   │
   ▼
/orchestrate ── STEP 0: classify tier + kind
   │              STEP 2: create TASK_FILE + acquire lock
   ▼
startproject ── plan (Brief / Design / Plan) ── Gate 1
   │
team-implement ── branch + tests first ── status: reviewing
   │
team-review ── PASS / FAIL (independent label required)
   │   └─ FAIL → back to team-implement
   ▼
deploy ── commit, push, PR / MR, link issues ── Gate 2
   │
   ▼
orchestrator writes status and returns to base branch
```

The orchestrator is the **only writer** of `## Meta` and `status:`. Each phase
writes only its own top-level section.

### TASK_FILE

A markdown record stored outside the repository:

```
~/.local/share/harness/tasks/{repo}/task-{LINEAR_ID|NOLINEAR}-{feature}.md
```

- `## Meta` — `tier`, `kind`, `status`, `branch`, `base`, `issue`, `runner`
- `## startproject` / `## team-implement` / `## team-review` / `## deploy`
- `### option {k}` for alternative plans; `### round {m}` for repeated rounds
- `AI: {label} ({timestamp})` under a heading records the runner

The full contract lives in [`phase-contract.md`](phase-contract.md).

### Phase definitions

There are three implementation systems, all satisfying the same contract:

| System | Location | Writes TASK_FILE? |
|---|---|---|
| Claude Code | `claude/commands/{phase}.md` | No — orchestrator writes from OUTPUT |
| OpenCode | `opencode/agents/{phase}.md` | Yes |
| Generic (pi / Codex / Cline / Cursor) | `agents/skills/{phase}/SKILL.md` | Yes |

### Runner dispatch

`~/.local/share/harness/bin/phase-run.sh` owns every CLI-specific flag and headless
invocation. It resolves the runner from `--runner`, `--phase-map`, and
`~/.config/harness/phase-map.conf` (seeded from `phase-map.conf.example`), enforces that `team-implement` and `team-review` use
different models, and falls back through the configured chain.

### Questions and gates

Phases cannot always ask interactively. They emit a `### QUESTIONS` section;
the orchestrator (or a human) answers it and re-runs the same phase with
`--answers-file`. Gate 1 and Gate 2 are the only intentional stops.

## Orchestration layer (Herdr)

Herdr manages workspaces, tabs, panes, and worktrees. Every agent session is
created inside Herdr so that `herdr-agent.sh list`, `close`, `reap`, and
`herdr-cleanup.sh` can track it.

```
PM (pm-<repo>) ──ask──▶ manager (manager-<repo>)
   ▲                        │
   └── report / inbox ◀─────┼──delegate──▶ child manager (optional) ──▶ worker
                            └──delegate──▶ worker (in repo or worktree)
```

- The **PM** talks to the human and delegates all technical work.
- A **manager** classifies requests as `orchestrate` / `architect` / `consult`
  and delegates to workers or child managers. It does not answer technical
  questions itself.
- A **worker** performs the work inside the target repository or an isolated
  worktree.

Reports are written to the manager's inbox and notification is only a hint.
`delegate` is asynchronous; `ask` and `external-review` are synchronous.
Lifecycle rules are in [`session-lifecycle.md`](session-lifecycle.md); names
are in [`naming.md`](naming.md).

## Optional modules

| Module | Docs | Behavior when disabled |
|---|---|---|
| Linear | [`optional/linear.md`](optional/linear.md) | Tasks use `NOLINEAR`; no comments or status updates are posted. |
| Board | [`optional/board.md`](optional/board.md) | Managers get instructions through requests and inbox only. |
| kanban | [`../kanban/README.md`](../kanban/README.md) | Standalone read-only board; not required for the workflow. |

## Repository layout

```
claude/      Claude Code commands, rules, hooks, and Claude-only skills
agents/      Agent Skills for pi / Codex / Cline / OpenCode / Cursor
pi/          pi prompts and extensions
codex/       Codex prompt
opencode/    OpenCode commands and agents
docs/        contracts, naming, lifecycle, and optional module docs
checks/      consistency checks
tests/       shell test suites
kanban/      read-only TASK_FILE board (Python)
sync-*.sh    distribute files between this repo and HOME
lib/         shared sync helpers
```
