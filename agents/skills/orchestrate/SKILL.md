---
name: orchestrate
description: Orchestrator for the task-file workflow — classifies the task, creates the TASK_FILE (kept outside the repository, under ~/.local/share/harness/tasks/<repo>/), then runs startproject → team-implement → team-review → deploy through ~/.local/share/harness/bin/phase-run.sh, writes ## Meta / status itself, handles Gate 1 / Gate 2 and the FAIL loop, and finishes with the deploy three-stage (code PR → record → return to base). Use when asked to run a task end to end, or to run one phase of an existing task file (--phase).
metadata:
  phase: orchestrate
  writes: "## Meta, #### follow-up"
---

# orchestrate

The pi / Cline / Codex version of Claude's `claude/commands/orchestrate.md`.
Only the orchestrator writes the TASK_FILE; each phase runs in a separate
process (`phase-run.sh`). The contract is `docs/phase-contract.md`.

**Proceed from STEP 0 to STEP 7 without stopping.** Stop only for Gate 1 and
Gate 2.

## Input

```
$ARGUMENTS: "{task description} [--tier=XS|S|M|L|XL] [--task-file={TASK_FILE}] [--linear-id={LINEAR_ID}] [--issue={REFS}] [--phase={phase}] [--runner={SPEC}] [--phase-map={MAP}] [--adopt=option {k}]"
```

| Argument | Description |
|---|---|
| `--tier` | Classify yourself if omitted (STEP 0) |
| `--task-file` | Required for follow-up mode and single-phase mode |
| `--linear-id` | Detected from arguments if omitted; otherwise `NOLINEAR` |
| `--issue` | `closes:#12,refs:#34` format; written to `issue:` in `## Meta` |
| `--phase` | Single-phase mode (STEP 3P) |
| `--runner` / `--phase-map` | Explicit override of phase CLI / model (defaults come from `~/.config/harness/phase-map.conf` seeded from `phase-map.conf.example`, passed to `phase-run.sh`) |
| `--adopt` | Promote `### option {k}` in single-phase mode |

## Operating principles

- **Only you write the TASK_FILE**: `## Meta` (`tier:` / `kind:` / `status:` /
  `branch:` / `base:` / `issue:`) and `#### follow-up {n}` belong to the
  orchestrator. Each phase writes its own section (`## startproject`, etc.).
  Never let phases write `status:`.
- **Phase launches go exclusively through `~/.local/share/harness/bin/phase-run.sh`**
  (the script absorbs CLI/model differences). One process per phase; wait for
  completion before the next.
- **Do not do a phase's work yourself**: tests, builds, lint, type checks, repo
  edits, commit/push, branch creation, PR creation belong to phases
  (`phase-run.sh`) or to children named in a request. The only git write you do
  is STEP 6c (`git switch {base}`); read-only `git status` / `diff` / `log` are
  allowed. Doing it yourself pays twice for the same check.
- **If you ran the same check twice, do not run it a third time**: carry the
  failing command, output, and target file into the next phase's request or the
  TASK_FILE. Repeated rounds do not fix root causes (usually environment
  assumptions: DB endpoint, env vars, test command).
- **Question protocol is `### QUESTIONS`** (`docs/phase-contract.md`). If a
  phase returns `### QUESTIONS`, ask the user when possible, write answers to a
  file, and re-run the same phase with `--answers-file=`. If you cannot ask,
  copy the questions verbatim into the final message and stop (never invent
  answers).
- **You own Linear status changes and description updates** (phases never touch
  them). Phases return `linear:` in `### RESULT`. Respect comments posted by
  the phase itself (generic / OpenCode phases); for phases that do not post
  (Claude commands), post with `save_comment` yourself — **never double-post**.
  If `LINEAR_ID` is `NOLINEAR` or MCP is unavailable, record
  "Linear: unavailable" and continue without stopping. Report failures rather
  than silently skipping.
- **Do not stop on failure**: if a phase fails (non-zero exit / empty output /
  timeout), retry once with another runner via `phase-run.sh`'s fallback (conf
  `fallback`, default codex → cline → pi). If all fail, report and stop. Do not
  write failures into the TASK_FILE.
- Reports are in English. Human-facing messages (final message, stop reasons,
  questions) are in the human's language (Japanese for Japanese users). Model
  names, runner names, URLs, and branch names stay verbatim.
- **Requests to children are in English**: request files passed to `ask`, and
  messages built by `phase-run.sh` / `orchestrate-parallel.sh`. Paths, IDs,
  commands, and errors stay verbatim; quote non-English sources. TASK_FILE
  records are in English.

## From a rough request to execution (for the calling agent)

**Do not make the user type `--tier` / `--phase` / TASK_FILE paths. Do not ask
back** (only confirm a Linear ID when linking an existing issue).

| User phrasing | Mode | Decide yourself |
|---|---|---|
| "Implement this", "up to PR", "run it to the end" | Normal (STEP 0-7) | tier, feature name, branch / base |
| "Just this phase", "review only" | Single-phase (STEP 3P) | which phase; find `--task-file` with `task-file.sh find` |
| "Add to the PR from before" | Follow-up (STEP 3F) | identify the existing TASK_FILE with `find` |
| "No issue, just do it" | Normal (NOLINEAR) | do not touch Linear; lock by feature name |
| "Done", "stop" | — | `lock release`, close/reap remaining tabs |
| "Work on A / B / C separately" | Parallel | `orchestrate-parallel.sh A B C` |

- runner is your own CLI name (Cursor uses `--runner=cursor`); recorded in the
  lock and `## Meta` `runner:`.
- **Never run the same issue in parallel** (execution lock stops it). Different
  issues may run in parallel.
- Human-facing reports are in the human's language. Mention in one line whether
  Linear was touched (comment / status / description).
- When you need consultation mid-way, follow
  `~/.agents/skills/external-review/SKILL.md` to start one other-family session
  and ask with `ask` (paste the previous answer at the top of the request when
  continuing).

## Running in parallel (multiple tasks)

When asked to advance task-A / task-B / task-C separately, **do not run
sequentially**; split worktrees and run concurrently. Three conditions:

1. **One task, one run** — the execution lock is per `repo + LINEAR_ID`; two runs
   for the same issue deadlock on acquire.
2. **One run, one worktree** — branches/commits/pushes/PRs mutate the worktree;
   two runs in one checkout corrupt git.
3. **Use `ask`, not `delegate`** — `delegate` prepends the boss protocol, which
   forbids phase-run.sh / consult / subagents and conflicts with orchestrate.

```bash
~/.local/share/harness/bin/orchestrate-parallel.sh PROJ-573:ci PROJ-580:cache :quick-fix
```

- Creates a worktree + tab per task and sends via `ask --no-wait` (returns
  immediately)
- Names follow `docs/naming.md` (session `orchestrate-<id>[-<feature>]`, branch
  `feature/<id>-<feature>`)
- Default `--kind claude --model sonnet` (`--kind codex|pi` available); `--runner`
  goes into the lock and `## Meta` `runner:`
- Check progress with `herdr-agent.sh read orchestrate-{id}` /
  `herdr-agent.sh list`; close with `close` / `reap`
- Duplicate issues error; existing locks warn and continue (that run stops at
  acquire)
- `--dry-run` prints the plan; `--ensure-only` creates worktrees/tabs only
- Spreading models avoids 429s (mix `--kind claude --model sonnet` and `--kind
  codex`)

## Mode detection

| Mode | Condition | Start |
|---|---|---|
| Single-phase | `--phase=` present (`--task-file` required) | STEP 3P |
| Follow-up | No `--phase`, existing `--task-file`, or matching Linear ID `task-*.md` | STEP 3F |
| Normal | Otherwise | STEP 0 |

## State management (TASK_FILE and Linear)

### Execution lock (one runner per task)

TASK_FILEs are per branch, so they cannot prevent "Claude and Cursor work the
same issue on different branches simultaneously". **Acquire an issue-level lease
(`repo` + `LINEAR_ID`)** with `task-file.sh lock` before starting.

| When | Command |
|---|---|
| STEP 2 (before creating TASK_FILE) | `task-file.sh lock acquire --linear-id={LINEAR_ID} --feature={feature} --runner={runner}` |
| Start of each STEP (at least every 30 min) | `task-file.sh lock refresh --linear-id={LINEAR_ID} --runner={runner}` |
| After STEP 7 report, or on abort/failure | `task-file.sh lock release --linear-id={LINEAR_ID} --runner={runner}` |
| Status | `task-file.sh lock show --linear-id={LINEAR_ID}` |

- Leases live at `~/.local/share/harness/locks/{repo}-{LINEAR_ID}.lock`. Without
  a LINEAR_ID, use the feature name, else repository-level. When resuming an
  existing TASK_FILE, pass `--task-file={TASK_FILE}` so it is recorded in the
  lease.
- Default lifetime is 45 minutes (`--ttl=45m`). **The owner-chosen lifetime
  decides**; forgetting to refresh lets another runner take over.
- If `acquire` exits 1, **do not start**. Report the holder (runner / started /
  cwd / task_file) and elapsed time and stop. Only explicit `--takeover` steals
  a live lease.
- Same for follow-up and single-phase modes (acquire before touching the
  TASK_FILE, release at the end). Locks live outside the repository; never
  commit them.

### Worktree location

Fix worktrees at **`~/.herdr/worktrees/{repo}/{branch}`**. Even manually, use an
absolute path:

```bash
git worktree add "$HOME/.herdr/worktrees/$(basename "$REPO")/$FEATURE" -b "$BRANCH" "origin/$BASE"
```

Never use relative paths like `../myapp-audit`. `herdr-cleanup.sh` only cleans
under `~/.herdr/worktrees`, so worktrees outside are not picked up and the same
repository scatters across two locations (`checks/worktrees.sh` warns).

### Updating `status:` / `updated:` and Linear

When `LINEAR_ID` is `NOLINEAR`, do nothing on the Linear side. Same table as
Claude (`claude/commands/orchestrate.md`, state management); **only the
orchestrator changes status**.

| When | TASK_FILE `status` | Linear status | description update |
|---|---|---|---|
| STEP 2 (create) | `planning` | — | yes |
| After STEP 3 (plan written) | stays `planning` | — | yes |
| STEP 3F F4 / STEP 4 start | `implementing` | "In Progress" | yes |
| STEP 5 start | `reviewing` | — | yes |
| STEP 6 start | `deploying` | — | yes |
| STEP 6b (after deploy returns) | `in-review` | "In Review" | yes (include PR/MR URL) |
| STEP 7 | — (report only) | — | — |

- **Single-phase mode (STEP 3P) does not change Linear status** (it appends to
  an existing task). Update `status:` per STEP 3P and description from the phase
  result.
- Never write `done` yourself (the human sets it after merge).
- **description rule**: fetch the current issue with `get_issue`, rebuild only
  from the line starting with `## 🤖 Orchestrate` to the end from the TASK_FILE,
  and replace that part (never alter human-written text). Pass only description
  to `save_issue` (not title/status).
- Comments and description differ: comments are history, description is the
  latest summary.

### Waiting for humans (Gate 1 / Gate 2)

**Do not sleep while waiting for a human reply** (no `sleep 600` polling loop).
Post and exit; resume when a reply arrives.

```bash
# Post the question and exit (keep comment_id in TASK_FILE Meta)
out=$(~/.local/share/harness/bin/linear-ask.sh --issue "$LINEAR_ID" --body-file /tmp/q.md --post-only)

# Pick up an answer (exit 0 immediately if already answered)
~/.local/share/harness/bin/linear-ask.sh --issue "$LINEAR_ID" --body-file /tmp/q.md \
  --comment-id "$COMMENT_ID" --timeout 1 --interval 1
```

- After posting, set `status: waiting-gate1` (Gate 2:
  `waiting-gate2`), release the lock, and end the turn.
- Without Linear, ask directly with `AskUserQuestion`.
- If proceeding without a reply, record assumptions under
  `#### assumptions (inferred)`.

### Waiting for jobs (background builds / deploys / CI)

**Do not wait with `sleep` + `cat`** (`sleep 60; cat /tmp/x.log` loops only
waste time).

- For a job you started, wait inside the command:
  `timeout 600 pnpm run build; echo "exit=$?"`; read stdout.
- If you must poll, `sleep` **once only**; never loop.
- For CI / MR pipelines, do not wait; check once with `glab mr view` /
  `gh pr view` before moving on. If waiting is required, treat it as a human
  wait.
- Children wait for their own jobs to finish before reporting.

### Resume brief (3 lines at the top of TASK_FILE)

After each phase, rewrite `## Resume brief` right under `## Meta`. Children read
only this first (TASK_FILEs grow to tens of KB quickly; do not make them re-read
everything).

```markdown
## Resume brief
- now: {what is done (including test state)}
- next: {what to do next}
- allowed paths: {paths}
```

## STEP 0: CLASSIFY

Classify tier per `claude/rules/adaptive-execution.md` and report the reasoning
in one line.

| tier | Guide |
|---|---|
| XS | 1 file, no logic change, no risk |
| S | 1-3 files, single pattern, low risk |
| M | 4-10 files, multiple patterns, medium risk; external research if needed |
| L | 11-20 files, architecture change, high risk; external research required |
| XL | 21+ files / multiple repos / staged migration; several systems and migration, high + irreversible risk (production, data, identity); external research required |

Decide **kind** together with tier (`feature | bug-fix | refactor | perf |
docs`). It is the lookup key used by `phase-run.sh` with
`~/.config/harness/phase-map.conf` (seeded from `phase-map.conf.example`). Report in one line (e.g.
`tier=M / kind=feature (multiple files, design decisions)`).

## STEP 1: LINEAR TASK CHECK

Look for `XXX-123` in the arguments. If found, use it as `LINEAR_ID`; if MCP is
available, fetch the description with `get_issue`. If not found and the user
cannot be asked, proceed with `LINEAR_ID=NOLINEAR` (never create issues on your
own). If the user says "create an issue", MCP creation is fine, but **draft the
title/body with `draft.sh --kind=comment` (gemini) and create it yourself**.

## STEP 2: CREATE TASK_FILE

**Acquire the execution lock first** so two sessions never run the same task
("State management" / "Execution lock"). If unavailable, stop and report.

```bash
~/.local/share/harness/bin/task-file.sh lock acquire \
  --linear-id={LINEAR_ID} --feature={feature} --runner={runner}
```

```bash
TASK_FILE=$(~/.local/share/harness/bin/task-file.sh new \
  --linear-id={LINEAR_ID} --feature={feature} --branch={branch})
```

`{feature}` is a short snake_case name from the content. For `NOLINEAR`, omit
`--linear-id` (`task-NOLINEAR-{feature}.md`).

If Linear is available, post **one "start" comment** now (`runner: {runner}`,
TASK_FILE path, execution mode). **Do not change status** ("In Progress" is
STEP 4 / 3F F4).

**Never place the TASK_FILE inside the repository.** Output is an absolute path
under `~/.local/share/harness/tasks/{repo}/` (`{repo}` = main repository name,
shared across worktrees). Legacy files (`{repo}/.claude/docs/decisions/`) are
still readable by `task-file.sh find` / `resolve`.

```markdown
# Task: {LINEAR_ID} — {task description}

## Meta
- linear_id: {LINEAR_ID}
- tier: {tier}
- kind: {kind}
- created: {YYYY-MM-DD HH:MM}
- runner: {runner}
- updated: {YYYY-MM-DD HH:MM}
- status: planning
- branch:
- base:
- issue: {ISSUE_REFS}

## startproject
### Brief

### Design

### Plan

## team-implement

## team-review

## deploy
```

There are only these six `##` headings (kanban derives columns from them). Leave
sections empty at creation.

**`~/.config/harness/phase-map.conf` (seeded from `phase-map.conf.example`) is the single source of truth for runner and model**
(do not copy tier tables here). Inspect the resolution:

```bash
~/.local/share/harness/bin/phase-run.sh --show-map --tier={tier} --kind={kind}
```

`source=` is the winning key, `spec=` the runner and model. Phases without a key
run with the first runner in `fallback` (each CLI's configured model).
`--phase-map` / `--runner` take precedence (one-shot explicit override, e.g.
`--phase-map="startproject=claude:opus,team-implement=pi:ollama-cloud/deepseek-v4.1-flash,team-review=codex:gpt-6-sol,deploy=claude:haiku"`).

**Phases needing MCP must set `--runner=grok[:{model}]` explicitly.** Do not run
Linear / Notion / browser phases with map defaults (codex / pi have almost no
MCP). If only part needs MCP, extract that part to a grok child and collect the
result. If grok fails (login/quota), never silently fall back to a non-MCP CLI
(it will guess without tools). Report with the reason and return to the PM.

## STEP 3: startproject

Whether to launch is decided by the map. Look at `source=` on the
`phase=startproject` line of `--show-map --tier={tier} --kind={kind}`.

### source=none (no startproject row for that tier; XS)

Do not launch a phase; read the code yourself and write `### Brief` /
`### Design` / `### Plan`. If reading reveals it exceeds the tier, raise the
tier, report, and switch to "when source exists".

### source exists

```bash
~/.local/share/harness/bin/phase-run.sh --phase=startproject --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

Read the returned `### RESULT`. `written: yes` means `## startproject` is
already written. For `written: no`, write the `### SECTION` content as
`## startproject`. If `### QUESTIONS` exists, treat it as Gate 1, obtain answers,
and re-run with `--answers-file=`.

Without `--candidate`, `### Brief` / `### Design` / `### Plan` should be written
directly. If only `### option {k}` exists, it was not adopted: promote the latest
`### option {k}` to `### Brief` / `### Design` / `### Plan`, insert
`adopted: {YYYY-MM-DD HH:MM}` right after the `AI:` line, then proceed to STEP 4
(never implement with an unadopted candidate).

## STEP 4: team-implement

Update `status:` in `## Meta` to `implementing`, then launch:

```bash
~/.local/share/harness/bin/phase-run.sh --phase=team-implement --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

- The phase writes `branch:` / `base:` in `## Meta` (if `written: no`, copy from
  `### SECTION`).
- If `### RESULT` has `escalation:`, raise tier, update `tier:` in `## Meta`,
  and redo from STEP 3 (keep work-branch changes).
- Confirm `### round {m}` was added to `## team-implement`, then go to STEP 5.
- Record the implementer's `AI:` (latest `## team-implement` round) for the
  independent review decision in STEP 5.
- When that `AI:` has no model part (e.g. `codex`), use `phase-run.sh` stderr
  `LABEL=` (or `team-implement=` from
  `~/.local/share/harness/bin/task-file.sh ai show --task-file={TASK_FILE}`) as the
  source of truth and overwrite **only the `AI:` line under the heading** (keep
  the timestamp), then proceed to STEP 5 (do not change the body).

## STEP 5: team-review

Update `status:` to `reviewing`, then launch. **team-review must run on a
different model from team-implement** (independent review):

- Read the implementer `AI:` (LABEL) recorded in STEP 4
- Runner and model come from the map (default `~/.config/harness/phase-map.conf`, pass
  `--kind={kind}`). Use `--phase-map` / `--runner` if given
- Only when the resolution is empty, choose a different family yourself (e.g.
  `pi/*` → `--runner=claude:opus`, `opencode2/*` / `opencode/*` →
  `--runner=claude:opus`, `codex/*` / `cline/*` → `--runner=claude:opus`)
- Implementer `AI:` without a model part (e.g. `opencode2`) → cannot prove
  independence → expect BLOCKED
- If every chosen runner fails and ends on the same model → BLOCKED (never guess
  a PASS)
- When passing `--fallback`, use specs with models (a label without a model is
  BLOCKED)

```bash
~/.local/share/harness/bin/phase-run.sh --phase=team-review --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

- Read `verdict:` from `### RESULT` (`PASS` / `FAIL` / `BLOCKED`)
- Write one line `**VERDICT: PASS**` / `**VERDICT: FAIL**` /
  `**VERDICT: BLOCKED**` directly under the latest `### round {m}` in
  `## team-review` (do not duplicate if already present)
- **BLOCKED: report and stop** (not a Gate 2 choice; no deploy). TASK_FILE is
  already written; write the verdict line and finish.
- **FAIL is Gate 2**: present a summary of findings and "1. send back to fix /
  2. stop here" and wait. To send back, set `status:` to `implementing` and go to
  STEP 4 (advance `{m}`). **Max 5 rounds**, then report and stop.
- PASS proceeds to STEP 6.

## STEP 6: deploy (three stages)

Abort unless the latest `## team-review` verdict is `PASS` (`BLOCKED` / `FAIL` /
missing). Do not deploy.

Update `status:` to `deploying`, then run 6a → 6b → 6c.

### 6a: commit / push / PR

```bash
~/.local/share/harness/bin/phase-run.sh --phase=deploy --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

The deploy phase commits only code and **stays on the work branch** (does not
commit the TASK_FILE).

### 6b: record TASK_FILE and status

- Write `## deploy` (if `written: no`, copy from `### SECTION`; in follow-up
  mode append at the end instead of overwriting)
- **Use `draft.sh` for prose**: have
  `~/.local/share/harness/bin/draft.sh --kind=comment` (or `--kind=section`) draft Linear
  comments and `## deploy` summaries, verify, then write them yourself (the
  orchestrator owns posting and recording). Round trip is 1-4 minutes; write
  one-line summaries yourself.
- Set `status:` in `## Meta` to **`in-review`** (write it here)
- If Linear is available: set status to "In Review" and update description per
  state management. Use `save_comment` **only if deploy has not posted already**
  (generic / OpenCode deploy post themselves). Without MCP, skip and report
  "Linear: unavailable".

### 6c: return to base

```bash
git status --short    # git switch fails if uncommitted changes remain
git switch {base}
```

- **The TASK_FILE lives outside the repository; do nothing git-wise to it** (no
  commit, push, stash)
- If you cannot return (e.g. uncommitted changes left by deploy), abort and
  report while **staying on the work branch** (never discard changes)
- The record is already in the TASK_FILE, so it is not lost even if you cannot
  switch

## STEP 7: completion report

Report to the user in the human's language.

```
## Done: {task description}

- Linear: {LINEAR_ID}
- Tier: {tier}
- Task file: {TASK_FILE}
- Mode: normal | follow-up (round {m}) | single phase ({phase})
- Issue: {ISSUE_REFS | none}
- Branch: {branch}

### Per-phase summary
- startproject: {one line} (Gate 1: approved / revised / skipped)
- team-implement: {one line} (AI: {label})
- team-review: {VERDICT and the main findings} (AI: {label})
- deploy: {PR / MR URL} (AI: {label})

### Questions
- {none | phase: question → answer}

### Attention
- {unverified or to confirm}
- reviewed by {REVIEWER from team-review} (or `reviewed by none (no independent review)`)
```

Mark factual claims with `(measured)` / `(derived)` / `(guess)` (measured =
executed or observed, derived = calculation with basis, guess = no basis).

Use the one line from
`~/.local/share/harness/bin/task-file.sh ai show --task-file={TASK_FILE}` for `AI:`
values (`phase-run.sh` appends to `{TASK_FILE}.ai.log` on each success; this
also recovers missed stderr `LABEL=`). Add stderr `AI_MODEL=` for
`external-ask.sh` and `delegate` `MODEL=` for Herdr children (see
`tool-routing.md`, "Record who did the work"). Write `(unknown)` when
unavailable.

```bash
~/.local/share/harness/bin/task-file.sh ai show --task-file={TASK_FILE}
# startproject=claude/opus / team-implement=pi/ollama-cloud/kimi-k3
```

**[MUST]** Release the execution lock at the end of the report:

```bash
~/.local/share/harness/bin/task-file.sh lock release --linear-id={LINEAR_ID} --runner={runner}
```

If aborting/failing before STEP 7, run the same release before ending (never
release a lock you failed to acquire).

## STEP 3F: follow-up mode

1. Read `--task-file` (or the `task-*.md` identified by Linear ID) and restore
   `tier:` / `linear_id:` / `branch:` / `base:` from `## Meta`
2. If `status:` is `in-review`, run `git switch {branch}` first (the TASK_FILE
   lives outside the repo, so switching branches does not lose it)
3. Write `#### follow-up {n}` at the end of `### Plan` (`{n}` = max existing + 1)
4. Set `status:` to `implementing` and run from STEP 4 (skip STEP 3 unless a
   redesign is required)
5. Deploy runs 6a → 6b → 6c (append to `## deploy`, do not overwrite)

## STEP 3P: single-phase mode

1. `--task-file` is required. Restore `tier:` / `linear_id:` from `## Meta`.
2. Run `phase-run.sh --phase={phase} --task-file={TASK_FILE} {--runner=...} [--answers-file=...]`
   (for startproject add `--candidate` to append `### option {k}`)
3. If `written: no`, write `### SECTION` into the corresponding section and put
   `AI: {label}` directly under the heading you wrote
4. Update `status:` to the executed phase's value (startproject → `planning` /
   team-implement → `implementing` / team-review → `reviewing` / deploy →
   `in-review`). **Do not change Linear status** (single-phase appends to an
   existing task)
5. If `--adopt=option {k}` is given, promote `#### Brief` / `#### Design` /
   `#### Plan` of `### option {k}` to `### Brief` / `### Design` / `### Plan` and
   insert `adopted: {YYYY-MM-DD HH:MM}` right after `AI:`
6. If Linear is available, update description per state management. Use
   `save_comment` **only if the executed phase did not post itself** (never
   change status)
7. Write the STEP 7 report for single-phase mode (other phases marked
   "(not run)"; include the next phase and a `phase-run.sh` invocation example)

## Failure handling

| Event | Handling |
|---|---|
| Phase fails | Auto-retry via `phase-run.sh` fallback (conf `fallback`, default codex → cline → pi). If all fail, report and stop (do not write failure into TASK_FILE) |
| Model 429 / auth error | Re-run with explicit `--runner=` / `--phase-map=`. The chain is the map `fallback` (default codex → cline → pi) |
| `### QUESTIONS` returned | Obtain answers and re-run with `--answers-file=`. If unavailable, copy the questions and stop |
| TASK_FILE could not be written | Write from `### SECTION` and note "written on behalf" in the report |
| 5 rework rounds on the same phase | Report and stop (avoid infinite loops) |
