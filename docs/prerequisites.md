# Prerequisites and installation

## Required tools

| Tool | Needed for | Notes |
|---|---|---|
| **Herdr** | PM / manager / worker workflow, external review, parallel orchestration | `herdr` must be on `PATH`. Herdr provides workspaces, tabs, panes, and worktrees. Sessions are always created through Herdr; do not use `tmux`, `screen`, `nohup`, or background flags. |
| A coding CLI | Running phases | Supported: Claude Code (`claude`), OpenCode (`opencode` / `opencode2`), pi, Codex, Cline, Cursor (`cursor-agent`), grok. Install at least one. |
| Python 3.11+ | `kanban/` board, `harness-status.py`, `harness-daily.py` | Standard library only for the board. |
| `gh` or `glab` | `deploy` phase PR / MR creation | Only needed if you deploy through GitHub / GitLab. |
| `git` | Everything | Worktrees are required for parallel runs. |
| bash 4+ | Shell scripts and checks | macOS ships bash 3.2; install a newer bash or use Homebrew bash for `checks/*.sh`. |

Optional:

- `jq` — convenient for parsing Cline JSON output; the scripts fall back to Python.
- `uv` — installs the `taskboard` CLI (`uv tool install --editable kanban`).
- Node 20+ — only for running the pi extension tests (`node --test`).
- Linear MCP or API key — only for the optional Linear integration.

## Herdr

Herdr is a required prerequisite for the orchestration layer:

- `herdr-agent.sh` launches, delegates to, and reports from sessions.
- `manager` sessions and child managers run as tabs in a shared `managers`
  worktree.
- `external-review` opens a read-only Herdr session with a different model
  family.

Without Herdr the four-phase core still operates if you invoke
`phase-run.sh` directly, but PM / manager / worker workflows, external
review, `orchestrate-parallel.sh`, and `herdr-cleanup.sh` will not work.

## Installation

From the harness checkout:

```bash
./install.sh --dry-run   # show what would be installed
./install.sh             # install shared scripts + files for detected CLIs
./install.sh --doctor    # check prerequisites and installed files
```

Or run the underlying sync scripts manually:

```bash
./sync-agents.sh -n    # skills → ~/.agents/skills
./sync-claude.sh -n    # Claude commands/rules + shared scripts → $HARNESS_HOME/bin
./sync-pi.sh -n        # pi prompts and extensions (optional)
./sync-codex.sh -n     # Codex prompt (optional)
./sync-opencode.sh -n  # OpenCode commands/agents (optional)
./sync-cursor.sh       # copy skills for Cursor on Windows/WSL (optional)
```

`-n` copies from the repository to HOME without prompting. Run without `-n`
for an interactive diff-and-choose sync. Use `--to-repo` to copy HOME changes
back into the repository.

Each script only touches the files it owns; it never walks a shared config
directory. `sync-claude.sh` records the checkout path in `$HARNESS_HOME/repo` and creates
compatibility symlinks at `~/.claude/scripts/<name>` → `$HARNESS_HOME/bin/<name>`.
Set `HARNESS=/path/to/harness` when running scripts outside the installed tree.

## Runtime layout

| Purpose | Location |
|---|---|
| Scripts | `$HARNESS_HOME/bin/` (default `~/.local/share/harness/bin/`) |
| TASK_FILEs | `~/.local/share/harness/tasks/{repo}/` |
| Locks | `~/.local/share/harness/locks/` (override with `HARNESS_LOCKS_DIR`) |
| Board | `~/.local/share/harness/board/` (optional) |
| Inbox | `~/.cache/harness/inbox/<boss>/` |
| Logs | `~/.cache/harness/` |
| Phase map | `~/.config/harness/phase-map.conf` |

Environment variables:

| Variable | Meaning |
|---|---|
| `HARNESS` | Path to the harness checkout (default: read from the repo pointer `${HARNESS_HOME:-$HOME/.local/share/harness}/repo`). |
| `HARNESS_HOME` | Runtime data root (default `${XDG_DATA_HOME:-$HOME/.local/share}/harness`). Scripts live in `$HARNESS_HOME/bin`. |
| `HARNESS_CONFIG_DIR` | Config root (default `${XDG_CONFIG_HOME:-$HOME/.config}/harness`). Holds `phase-map.conf` and `linear.env`. |
| `HARNESS_TASKS_DIR` | Override the TASK_FILE root. |
| `HARNESS_LOCKS_DIR` | Override the lock directory. |
| `HARNESS_MANAGER_ROOT` | Parent directory where the shared `managers` worktree is created (default `~/src`). |
| `HARNESS_MANAGER_MAX_DEPTH` | Maximum manager nesting depth (default 3). |
| `HERDR_WORKTREE_ROOT` | Root for Herdr worktrees. |
| `HERDR_BOSS` | Default boss name for `herdr-agent.sh inbox`. |
| `HARNESS_SESSION_KEY` | Explicit session identifier when auto-detection is ambiguous. |

Linear-specific variables are documented in
[`optional/linear.md`](optional/linear.md).

## After installation

- Restart your agent CLI (or run `/reload` in pi) so prompts, skills, and
  extensions reload.
- Verify the installation with `./checks/phases.sh` and the test suite.
- Configure models in `~/.config/harness/phase-map.conf` (seeded from `phase-map.conf.example`). The shipped file is an example;
  set the runners and models available in your environment.
