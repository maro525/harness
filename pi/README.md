# pi configuration layer

Harness-specific files distributed to pi (`~/.pi/agent`).

## Layout

```
pi/
├── README.md
├── prompts/
│   └── orchestrate.md   # /orchestrate — thin wrapper that reads ~/.agents/skills/orchestrate/SKILL.md
└── extensions/
    ├── loop-guard/      # index.ts (pi hooks) + loop.ts (pure counting logic, tested)
    └── permissions/     # index.ts (hooks) + match.ts (decide) + learn.ts (learn) + ops.ts (gate), tested
```

The skill bodies (startproject / team-implement / team-review / deploy /
orchestrate) live in `agents/skills/` and are distributed to `~/.agents/skills/`
by `sync-agents.sh`. This folder holds pi-only prompts so `/orchestrate` works
under the same name as in Claude and OpenCode.

## Distribution

```bash
./sync-pi.sh              # interactive (diff, then choose a/p/h/s)
./sync-pi.sh -n           # non-interactive: repo → HOME
./sync-pi.sh -n --to-repo # non-interactive: HOME → repo
```

`~/.pi/agent` also holds pi's own settings (`AGENTS.md`, `settings.json`,
`extensions/`), so the script **lists the files it owns by name** and never
walks the directory.

## Loop guard (extensions/loop-guard)

pi has no turn limit or repeated-call limit. A Herdr child once repeated the
same `grep` over 5,500 times across 6 hours 14 minutes (6,289 turns) before a
provider error stopped it. Other sessions never repeated a call more than
twice, so the thresholds below do not disturb normal work.

| Condition | Action |
|---|---|
| Same tool with same arguments 5 times in the last 10 calls | Interrupt the turn and block further tool calls |
| Same sequence (period ≤ 4) repeated 4 times | Interrupt the turn and block further tool calls |
| 300 turns in one process | Interrupt the turn |

Stopping at interrupt is intentional: the process is not killed. The boss can
read the scrollback, and the Herdr watcher sees the child become `idle` and
delivers `.stalled`. Trips are logged to
`$XDG_CACHE_HOME/harness/loop-guard.log` (`~/.cache/harness/loop-guard.log`).
Each line carries `[pid=... sid=...]` so concurrent sessions are distinguishable.

The process stays alive after a trip and can be reset from outside. Write `*`
(all sessions) or a session id to `~/.cache/harness/loop-guard.reset` (or
`$XDG_CACHE_HOME/harness/loop-guard.reset`); it is read at the start of the
next turn/tool call, counters and trip state reset, and the file is removed.
`/loop-guard reset` does the same.

| Environment variable | Default | Meaning |
|---|---|---|
| `PI_LOOP_GUARD_WINDOW` | 10 | Number of recent tool calls to inspect |
| `PI_LOOP_GUARD_REPEATS` | 5 | Repeats within the window that trip |
| `PI_LOOP_GUARD_CYCLE_MAX_PERIOD` | 4 | Maximum period for cycle detection |
| `PI_LOOP_GUARD_CYCLE_REPEATS` | 4 | Repeats of the same cycle that trip |
| `PI_LOOP_GUARD_MAX_TURNS` | 300 | Turn limit per process |
| `PI_LOOP_GUARD_DISABLE` | unset | `1` disables the guard |
| `PI_LOOP_GUARD_DRY_RUN` | unset | `1` logs and notifies only (no block/interrupt; for tuning) |
| `PI_LOOP_GUARD_SHUTDOWN` | unset | `1` exits pi after interrupting |

`/loop-guard` prints counters, limits, and the reset-file path;
`/loop-guard reset` clears counters. Counting lives in `loop.ts` so it can be
tested without pi; `wiring.spec.ts` covers the wiring (duplicate trips, log
identifiers, reset file, cycle detection) with a fake pi API.

```bash
node --test pi/extensions/loop-guard/loop.spec.ts    # counting (21 tests)
node --test pi/extensions/loop-guard/wiring.spec.ts  # extension wiring (8 tests)
```

Herdr provides a second layer (stopping a child when the watcher lifetime
expires; `HERDR_WATCH_STOP`). See `docs/session-lifecycle.md`.

## Prerequisites

`/orchestrate` depends on the skills and the phase runner. Install in this
order on first use:

```bash
./sync-agents.sh -n   # ~/.agents/skills/{startproject,team-implement,team-review,deploy,orchestrate}
./sync-claude.sh -n   # ~/.local/share/harness/bin/{phase-run,linear-ask}.sh
./sync-pi.sh -n       # ~/.pi/agent/prompts/orchestrate.md and extensions/{loop-guard,permissions}/
```

The permissions extension is also owned by this repository and distributed by
`sync-pi.sh` (`pi/extensions/permissions/`). `match.ts` decides; `ops.ts`
applies the decision to bash. The three pattern lists in `match.ts` are
**data**. If you generate them from an external permissions policy, edit the
policy and regenerate rather than hand-editing `ALLOW_PATTERNS`; otherwise
edit `match.ts` directly and run its tests.

`for f in 1; do <cmd>; done` is split at `;`, so the loop body arrives as
`do <cmd>`. `do` / `then` / `else` / `if` / `while` / `until` are not commands
(the command follows them), so `match.ts` drops the leading keyword before
deciding. Thus `then sudo ...` is denied and `do rm ...` asks. `NAME=value`
prefixes are different (they change PATH / LD_PRELOAD and stay `ask`). Matching
uses the keyword-stripped form, but the original segment is what remains in
`unallowed`, so learned patterns record the command, not the keyword.

pi's `ask` is a **pi UI dialog** (`pi.on("tool_call")` + `ctx.ui.select`), not
a shell prompt. pi's bash has no TTY, so `read -p` would hit EOF and deny
everything. Choices are three: `Allow once` allows this call only,
`Always allow` allows it and records the shape in a machine-local allowlist
(`learn.ts`), `Deny` does not run (Escape or unexpected values also deny). The
learned pattern is the first word (plus the second word if it is a plain
subcommand), e.g. `git clean -fdx` → `git clean **`, `gh auth status` →
`gh auth **`. Two shapes are never learned: words that pass the rest of the
line to another command (`bash`, `sh`, `env`, `node`, `python`, `timeout`,
`watch`, ...), which cannot be expressed by leading words; and `git` with a
flag as the second word (`git -C <path> reset`), where a first-word rule would
allow `git reset` under a different spelling. Learned rules are written one
glob per line to `$PI_PERMISSIONS_LOCAL_ALLOW`, or
`~/.pi/agent/extensions/permissions/local.allow` (`#` comments and blank lines
ignored; absent file means no extra rules). `match.ts` re-reads on every
decision, so the next command benefits; deny and ask always win. Lines that
cannot be split due to command substitution, backticks, or unclosed quotes,
asks caused by an ask rule itself (`rm **`, etc.), and the two unlearnable
shapes above are allowed for that one call with a warning, writing nothing.
Without a UI (`-p` / JSON mode) they are blocked with the reason. Missing
patterns also mean lost capability, so `match.spec.ts` locks decisions and
required patterns, `wiring.spec.ts` the deny/run/ask branches, and
`learn.spec.ts` learning and file format.

Placing a single `**` line in `local.allow` allows any command not on the
generated allowlist without confirmation (deny and ask are checked first and
still apply). This is the per-machine way to disable the default asks; it is
not distributed to the repository or other CLIs. Remove the line to revert.
Since `**` matches everything, "Always allow" will record nothing further.

```bash
node --test \
  pi/extensions/permissions/match.spec.ts \
  pi/extensions/permissions/wiring.spec.ts \
  pi/extensions/permissions/learn.spec.ts
./sync-pi.sh -n                                       # repo → ~/.pi/agent
```

Reload pi (restart or `/reload`) to apply changes.

## Usage

```text
/orchestrate "<task> [--tier=XS|S|M|L|XL] [--task-file=<path>] [--phase=<phase>] [--issue=closes:#N]"
```

`/skill:orchestrate` enters the same `SKILL.md`. Arguments match the SKILL.md
Input; without `--phase` it runs normal mode (STEP 0 onward).

- Phase launches are centralized in `~/.local/share/harness/bin/phase-run.sh`
  (`--runner` / `--phase-map` mix CLIs and models). The default failure chain
  is codex → cline → pi (each CLI's default model).
- Questions are serialized into `### QUESTIONS` (pi has no question tool) and
  answered via `--answers-file`.
- Reviews run sequentially (Claude's parallel reviewers are not ported); Linear
  works only when the MCP server is available.
