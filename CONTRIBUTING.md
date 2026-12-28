# Contributing

Thanks for improving harness.

## Development setup

```bash
git clone <this repo> ~/harness
cd ~/harness
./install.sh --dry-run   # inspect what would be installed
./install.sh
./install.sh --doctor
```

## Checks and tests

Run everything before opening a pull request:

```bash
./test.sh
```

- `checks/` — repository consistency checks (phase parity, worktree paths, optional cross-repo references)
- `tests/` — shell test suites
- `kanban/` — pytest suite
- `pi/extensions/` — Node test runner suites (`node --test`)

Useful targeted commands:

```bash
bash checks/phases.sh
bash tests/phase-map.sh
cd kanban && python3 -m pytest tests -q
node --test pi/extensions/loop-guard/loop.spec.ts
```

## Conventions

- **English** for documentation, skill/command definitions, comments, and
  machine-readable tokens (`AI:`, `### round {m}`, `#### VERDICT`,
  `#### WAITING STATE`, `## exchange {r}`, `#### follow-up {n}`).
- Keep the three phase-definition systems in sync:
  `claude/commands/`, `opencode/agents/`, and `agents/skills/`.
  `checks/phases.sh` enforces parity.
- Shared runtime scripts live in `scripts/` and install to
  `$HARNESS_HOME/bin/` (default `~/.local/share/harness/bin/`).
  Do not hardcode `~/src` or `~/.claude/scripts` in new code.
- TASK_FILEs live outside the repository (`~/.local/share/harness/tasks/{repo}/`)
  and are never committed.
- Use `herdr-agent.sh` / `Herdr` for every agent session; never `tmux`/`nohup`.
- The `phase-map` source of truth in a checkout is `phase-map.conf.example`;
  runtime configuration is `~/.config/harness/phase-map.conf`.
- Never rewrite history or bypass review on follow-up changes.

## Reporting issues

Include the CLI you used (`claude` / `opencode` / `pi` / `codex` / etc.), the
command, and the relevant log from `~/.cache/harness/`.
