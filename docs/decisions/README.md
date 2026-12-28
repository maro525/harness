# Decision archive

This folder keeps the rationale and historical notes that used to live inline
in the main documentation. They are **not required reading** to use harness,
but explain why some rules look the way they do.

## Why design details live here

The main docs (README, `docs/*.md`, component READMEs) describe the current
contract. Dated incident reports, measured costs, and organization-specific
decisions are archived below.

### Loop guard (pi)

A pi session in a Herdr child once repeated the same `grep` more than 5,500
times over 6 hours 14 minutes (6,289 turns). It stopped only because the model
provider returned `MALFORMED_FUNCTION_CALL`. Other sessions had at most 2
consecutive identical calls, so the thresholds are intentionally low:

| Condition | Action |
|---|---|
| Same tool + same arguments 5 times in the last 10 calls | Interrupt the turn and block further tool calls |
| Same sequence (period ≤ 4) repeated 4 times | Interrupt the turn and block further tool calls |
| 300 turns in one process | Interrupt the turn |

The process is not killed: the boss can read scrollback and the Herdr watcher
marks the child idle. Trips are logged to
`$XDG_CACHE_HOME/harness/loop-guard.log` with `[pid=... sid=...]`. Reset via
`~/.cache/harness/loop-guard.reset` or `/loop-guard reset`. The first line of
defense is this extension; the Herdr watcher is the second (`HERDR_WATCH_STOP`).

### Why the kanban board distrusts `status:`

Across a large corpus of real task files, roughly a quarter declared a phase
behind what the file actually contained (e.g. `status: planning` on a file
with a merged PR URL in `## deploy`). The board therefore reads the section
headings and the `status:` field and takes the furthest-along signal, warning
when they disagree.

### Phase permissions are uniform

All phases run with the same permissions (not read-only). Restricting
read-only phases did not match actual CLI behavior (CLI allowlists still
allowed writes or subprocess escaping), and it broke `date`, `git`, and test
commands needed by the orchestrator. Startproject / team-review avoid changing
files outside the TASK_FILE because of their skill instructions, not CLI flags;
the orchestrator compares the work tree before and after and reports unexpected
changes.

### Orchestrator does not run checks itself

Running tests, builds, and linters in the orchestrator duplicates what the
phase does and pays twice. If the same check fails twice, do not run it a third
time: carry the failing command, output, and file into the next phase's request
or the TASK_FILE instead.

### Legacy names

- Older task files use `利用AI:` instead of `AI:`. Readers accept both; writers
  emit only `AI:`.
- Older review sections use `### {m}回目` / `#### 判定`; the current form is
  `### round {m}` / `#### VERDICT`. The kanban parser accepts both.
- Legacy consult sessions (`consult.sh`) are no longer created; external
  review uses `herdr-agent.sh ensure` + `ask --answer-file`.
- Existing `herdr/*` branches are not migrated to `feature/*`; only new
  branches use `feature/*`.
