# harness

Workflow definitions for AI coding agents, built around `/orchestrate`.
A task is classified by tier (XS / S / M / L / XL) and runs through four
phases: **startproject → team-implement → team-review → deploy**.

Each phase's record lives **outside the repository** in a markdown task file
(`~/.local/share/harness/tasks/{repo}/task-*.md`, the *TASK_FILE*). Worktrees
are shared per repository, so your checkout and pull requests stay clean.

## Overview

```
                                human
                                 │
                                 ▼
┌────────────────── Herdr · sessions / tabs / worktrees ──────────────────┐
│                          PM (pm-<repo>)                                 │
│                                 │ ask                                   │
│                     manager (manager-<repo>) ─▶ child manager (opt.)    │
│                                 │ delegate                              │
│        ┌─────────────────┬──────┴─────────┬──────────────┐              │
│        ▼                 ▼                ▼              ▼              │
│  orchestrate-A     orchestrate-B     architect-*     consult-*          │
│        │                 │                                              │
│        └────────┬────────┘                                              │
│                 ▼   parallel: 1 worktree + 1 tab per task               │
│  startproject ─G1─▶ team-implement ─▶ team-review ─▶ deploy ─G2─▶ PR/MR │
│                            ▲               │                            │
│                            └───────────────┘  FAIL                      │
│  optional: Linear · board · kanban                                      │
└─────────────────────────────────────────────────────────────────────────┘
```

Runners: Claude Code · OpenCode · pi · Codex · Cline · Cursor

[`docs/architecture.md`](docs/architecture.md)

## What you get

- **Core workflow**: orchestrator, four phase definitions, phase contract, and a
  single dispatcher (`phase-run.sh`) that can run each phase with a different
  CLI or model.
- **Multi-CLI support**: Claude Code, OpenCode, pi, Codex, Cline, and Cursor
  read the same TASK_FILE format.
- **Herdr orchestration (required for PM workflows)**: a three-layer model of
  **PM → manager → worker**, plus session/workspace lifecycle management
  (`herdr-agent.sh`, `herdr-cleanup.sh`, `harness-status.py`).
- **Optional modules**: Linear integration and the shared board
  (`docs/optional/`). Both are disabled by default and the core workflow runs
  without them.
- **Read-only kanban board** (`kanban/`, `taskboard`) over TASK_FILEs.

## Requirements

- macOS or Linux (WSL works, with some Cursor-specific paths).
- **Herdr** CLI on `PATH` — required for the PM / manager / worker workflow
  and external review sessions. See [`docs/prerequisites.md`](docs/prerequisites.md).
- At least one supported coding CLI: Claude Code, OpenCode, pi, Codex, Cline,
  or Cursor.
- Python 3.11+ for the kanban board and status scripts.
- `gh` or `glab` for PR / MR creation in the deploy phase.

Full details and per-CLI requirements: [`docs/prerequisites.md`](docs/prerequisites.md).

## Quick start

```bash
git clone <this repo> ~/harness
cd ~/harness

./install.sh --dry-run   # inspect what will be installed
./install.sh             # install for the CLIs detected on PATH
./install.sh --doctor    # verify prerequisites and installed files
```

`./install.sh` copies shared scripts to `~/.local/share/harness/bin/`, seeds
`~/.config/harness/phase-map.conf`, installs agent skills to
`~/.agents/skills/`, and installs prompts/extensions for each detected CLI.
The underlying `sync-*.sh -n` scripts remain available for manual or
bidirectional sync.

Then use `/orchestrate` from your agent CLI:

```text
/orchestrate "Add rate limiting to the login endpoint"
```

See [`docs/prerequisites.md`](docs/prerequisites.md) for requirements,
environment variables, and manual installation.

## Core vs optional

| Layer | Contents | Status |
|---|---|---|
| Core | `orchestrate` + 4 phases, TASK_FILE, `phase-run.sh` | Always on |
| Orchestration | Herdr, PM / manager / worker, `herdr-agent.sh`, session lifecycle | Required for PM workflows |
| Optional | Linear integration, board | Off by default |
| Tooling | kanban board, status / daily reports, firecrawl | Optional |

## Documentation

- [`docs/architecture.md`](docs/architecture.md) — how the pieces fit together
- [`docs/glossary.md`](docs/glossary.md) — terms used across the docs
- [`docs/prerequisites.md`](docs/prerequisites.md) — required tools and install order
- [`docs/phase-contract.md`](docs/phase-contract.md) — the contract every phase satisfies
- [`docs/naming.md`](docs/naming.md) — session, branch, and workspace naming
- [`docs/session-lifecycle.md`](docs/session-lifecycle.md) — when to open and close sessions
- [`docs/optional/linear.md`](docs/optional/linear.md) — Linear integration (optional)
- [`docs/optional/board.md`](docs/optional/board.md) — shared board (optional)
- Component READMEs: [`agents/`](agents/README.md), [`pi/`](pi/README.md),
  [`codex/`](codex/README.md), [`opencode/`](opencode/README.md),
  [`kanban/`](kanban/README.md)
