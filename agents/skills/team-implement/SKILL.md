---
name: team-implement
description: Implementation phase for a task file — read Brief / Design / Plan, work on a feature branch with tests first, then append an implementation report to the team-implement section of TASK_FILE without committing. Use when asked to implement a planned task or fix review findings recorded in a TASK_FILE.
metadata:
  phase: team-implement
  writes: "## team-implement / ## Meta branch: and base:"
---

# team-implement

Owns the implementation phase. Write code (implementation and tests) following
`## startproject` in the TASK_FILE, and create the work branch yourself. **Write
the result yourself** into `## team-implement`. **Do not commit** (deploy does
that after review passes).

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={executor}]"
```

| Argument | Description |
|---|---|
| `--task-file` | **Required.** If missing, stop and report (planning phase comes first) |
| `--tier` | Default `tier:` in `## Meta`, then `S` |
| `--linear-id` | Default `linear_id:` in `## Meta`. If missing or `NOLINEAR`, post nothing to Linear |
| `--label` | Executor (`{ai}/{model}`). Written on the `AI:` line directly under the heading. Optional for direct calls |

## Write rules

- Write only `## team-implement` and `branch:` / `base:` in `## Meta`.
  **Never write `status:` in `## Meta`.** Nothing else.
- Do not add `##` headings (kanban maps them to columns; `###` and below are
  free).
- Append `### round {m}` at the **end** of `## team-implement`. No executor or
  timestamp in headings. `m` = max existing `### round {m}` + 1 (1 first),
  counted separately from follow-up numbers `{n}`.
- With `--label`, write `AI: {label} ({YYYY-MM-DD HH:MM})` on the **line
  immediately under the heading** (no blank line). Otherwise omit (never guess
  your name).
- Do not explain "which path/tool executed this" in the section (the executor is
  shown only by the `AI:` line).
- Never overwrite existing rounds.
- Timestamp format: `date '+%Y-%m-%d %H:%M'`. Use the caller-provided value if
  present; otherwise run `date` (never guess).

### Recording steps

- Keep every step from `### Plan` / `### round {m}`.
- Rewrite skipped steps as `- skip: {reason}` and impossible ones as
  `- BLOCKED: {reason}` (never delete lines).
- Never write `- skip:` without a reason.

## Dialogue and external tools

- Ask the user when possible. When not possible (non-interactive / no reply),
  continue with reasonable assumptions and record them in this round's
  `#### assumptions (inferred)`.
- Subagents and Linear: use if available, otherwise do it yourself and say so in
  the section. Do not retry or switch models.
- Linear: if tools exist, post an implementation-complete comment to LINEAR_ID;
  otherwise do not post. Never change Linear status. If 3+ lines, draft with
  `~/.local/share/harness/bin/draft.sh --kind=comment` (posting is yours; verify facts
  and numbers).

## Preparation

Before implementing, always read from the TASK_FILE:

1. `## startproject` > `### Brief` — overview, scope, success criteria
2. `## startproject` > `### Design` — approach and why
3. `## startproject` > `### Plan` — implementation task list
4. `#### follow-up {n}` at the end of `### Plan` (follow-ups only) — follow its
   "Assumptions" line. Do not re-implement parts already in the existing PR
5. `## team-review` (rework only) — latest critical / major findings. **Fixing
   these has top priority**
6. `branch:` / `base:` in `## Meta` — whether a work branch exists

If `### Brief` / `### Design` / `### Plan` are absent and only `### option {k}`
exists, the candidate was not adopted; stop and report (the caller adopts it).

If `## Resume brief` exists (3 lines placed by the orchestrator), read it
before the full text.

Reading and working-directory discipline:

- **Locate files with `grep -n` and read only the needed range.** Never stream
  whole files into context with `cat` / `sed` (`cat` as a command argument is
  allowed).
- **Run commands from the given working directory.** On a wrong-cwd failure, do
  not retry with `cd <dir> &&`; use `git -C {repo}` or `cd {repo}` once.
- **Context budget:** stay within the runner's default window (do not widen
  it). Split by module when reading would exceed the window (roughly >20 files
  or >100k tokens).

### Run once at the start

```bash
~/.local/share/harness/bin/preflight.sh "$PWD"
```

Reports presence of `tsc` / `vitest` / `node_modules` / `.env*` in one shot. Do
not probe `command -v tsc` or `ls node_modules/.bin/vitest` repeatedly (missing
tools show up immediately). Record the result in this round's
`#### assumptions (inferred)`.

## Branch

| `branch:` in `## Meta` | Action |
|---|---|
| Present (rework / follow-up) | Switch to that branch and use it. Keep the existing `base:` |
| Absent | Use the current branch as base and create `git checkout -b feature/{lowercase LINEAR_ID}-{short-name}` (`feature/{short-name}` when LINEAR_ID is absent/`NOLINEAR`) |

- Branch name: short name in lowercase letters and hyphens (e.g.
  `feature/proj-1983-deploy-issue-linking`). Linear links PRs via the ID in the
  branch name too. Never rename an existing `branch:` even if it breaks the rule.
- **Never work on main / master / release / staging.** If on one, always create
  a feature branch.
- Leave out-of-scope uncommitted changes untouched before/after switching (no
  stash, drop, or swallowing them).

## IMPLEMENTATION

Write tests first (TDD). Team structure varies by tier.

| tier | Structure |
|---|---|
| XS | Implement yourself |
| S | Implement yourself |
| M | Implement yourself. If subagents are available, you may run 1-2 independent modules in parallel and integrate |
| L | Split by module; if subagents are available, assign each module (implementation and tests stay inside the module). You handle dependency coordination and integration. Otherwise implement sequentially yourself |
| XL | Same as L. With a migration, implement per Design phase boundary and pass tests at each boundary |

Principles during implementation:

- Follow the Plan order and Design approach. If the approach must change, write
  why in `#### implementation summary`.
- On rework, fix critical / major findings first and record the response to each
  previous finding in `#### implementation summary`.
- Never change files outside the TASK_FILE scope.

### Escalation

Escalate the tier during implementation when any of these occur:

- Changed file count exceeds the tier ceiling (XS: 1, S: 3, M: 10, L: 20, XL:
  none)
- Unresolved design questions accumulate
- A new dependency (library or service) is needed
- A Hard Trigger is touched (DB schema, auth/authz, payments, public API)

When triggered, **stop implementing**, write `#### ESCALATION` in this
`### round {m}`, and report the new tier and reason in the final message's
`escalation:`. Leave existing changes on the work branch. Updating the tier and
re-planning is the caller's job.

### Completion criteria

When all Plan tasks are done and all tests pass, move to writing. **Do not
commit changes.**

Before writing, verify the work tree is clean of leftovers:

```bash
git status --short   # only intended changes? no .tmp-* or temp configs?
```

- **Never create temporary files inside the repository** (test configs,
  scripts, screenshots). When needed, use `/tmp/$(basename "$PWD").$$/` and
  remove with `trap 'rm -rf ...' EXIT`.
- **Stop dev servers and browsers you started at the end of this phase
  ([MUST]).** Even if `pnpm dev` / `next dev` / `vite` ran in the background,
  record ports and PIDs and stop them after verification
  (`ss -ltnp | grep -E 'next|vite'`). Run `agent-browser close` for browsers.
  Leftovers linger for a day and consume memory. **Never report while they are
  still running.**
- Clean up missed files with `rm -f` (`rm` exits 1 if already gone; do not
  delete the same path repeatedly).
- `preflight.sh` already checked `node_modules/.bin` / `tsc`; do not re-probe
  with `command -v` / `ls` repeatedly.

## Writing

**[MUST]** Append this round to the end of `## team-implement`, and fill
`branch:` in `## Meta` with the work branch and `base:` with its base (keep the
existing `base:` on rework / follow-up).

```markdown
### round {m}
AI: {label} ({YYYY-MM-DD HH:MM})

#### implementation summary
- Modules / files implemented
- Key decisions and reasons
- (Rework) Response to previous critical / major findings

#### Changed files
- path/to/file — summary of change

#### Tests
- Test file locations
- Commands run and results (passed / failed)

#### Open items / notes
- Notes for reviewers

#### assumptions (inferred)
(only when assumptions were made without asking)

#### ESCALATION
(only when interrupted) {new tier}: {reason}
```

If Linear integration tools exist, post an implementation-complete comment to
LINEAR_ID (summary, changed file count, test results, branch name).

## Final message

Always end with this form (when the TASK_FILE could not be written, the caller
writes this content on your behalf).

```markdown
### RESULT
- phase: team-implement
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## team-implement` > `### round {m}`
- linear: posted | not posted (reason)
- branch: {branch}
- base: {base}
- escalation: none | {new tier}: {reason}

### SECTION
{the section verbatim from its heading (### ...); include it even when written: no}
```
