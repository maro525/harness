# Codex configuration layer

Harness-specific files distributed to Codex (`~/.codex`).

## Layout

```
codex/
├── README.md
└── prompts/
    └── orchestrate.md   # /orchestrate — thin wrapper that reads ~/.agents/skills/orchestrate/SKILL.md
```

Only the orchestrate prompt lives here. Skill bodies live in `agents/skills/`
and are distributed to `~/.agents/skills/` by `sync-agents.sh`; phase runner
scripts live in `scripts/` and are distributed to `~/.local/share/harness/bin/`
by `sync-claude.sh`.

## Distribution

```bash
./sync-codex.sh              # interactive (diff, then choose a/p/h/s)
./sync-codex.sh -n           # non-interactive: repo → HOME
./sync-codex.sh -n --to-repo # non-interactive: HOME → repo
```

`~/.codex` also holds Codex's own config (`config.toml`, etc.), so the script
**lists the files it owns by name** and never walks the directory.

## Prerequisites

`/orchestrate` depends on the skills and phase runner. Install in this order:

```bash
./sync-agents.sh -n   # ~/.agents/skills/{startproject,team-implement,team-review,deploy,orchestrate}
./sync-claude.sh -n   # ~/.local/share/harness/bin/{phase-run,linear-ask}.sh
./sync-codex.sh -n    # ~/.codex/prompts/orchestrate.md
```

## Usage

```text
/orchestrate "<task> [--tier=XS|S|M|L|XL] [--task-file=<path>] [--phase=<phase>] [--issue=closes:#N]"
```

Codex expands `$ARGUMENTS` in prompts, so arguments pass straight into the
SKILL.md Input. Without `--phase`, normal mode (STEP 0 onward) runs.

- Phase launches are centralized in `~/.local/share/harness/bin/phase-run.sh` (default
  fallback chain: codex → cline → pi). `--runner` / `--phase-map` mix CLIs and
  models.
- Questions are serialized into `### QUESTIONS` and answered via
  `--answers-file`.
