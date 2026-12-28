---
description: Project orchestrator — classify tier, create task file, run startproject → team-implement → team-review → deploy in sequence. With --task-file, runs the followup mode that adds changes to an existing PR/MR.
agent: build
---

# orchestrate

Manages the whole project flow. Delegates each phase to subagents and owns gate
decisions and state management.

## Input

```
$ARGUMENTS format: "{task description}"
Example: "Implement PROJ-573"
Example: "Add coupon support to the cart"
Example (issue linking): "Implement PROJ-573 --issue=closes:#12,#34"
Example (follow-up mode): "Fix type errors from review --task-file=~/.local/share/harness/tasks/{repo}/task-PROJ-573-coupon.md"
Example (single-phase mode): "Review an existing task with another AI --task-file=~/.local/share/harness/tasks/{repo}/task-PROJ-573-coupon.md --phase=team-review --runner=pi:ollama-cloud/deepseek-v4.1-flash"
```

### `--issue` (GitHub / GitLab issue linking)

```
--issue={ref}[,{ref}...]
{ref} = [closes:|refs:]{#N | owner/repo#N | URL}
```

- No prefix means `refs` (reference only; PR/MR body uses `Related to {ref}`).
  Only explicit `closes:` closes (`Closes {ref}`). Never auto-pick `#N` from
  body or description (risk of wrong closes)
- URLs accepted as-is: GitHub `https://github.com/{owner}/{repo}/issues/{N}`,
  GitLab `https://{host}/{group}/{project}/-/issues/{N}` (never converted to
  `#N`)
- **Normalize:** make each element `closes {ref}` / `refs {ref}`, join with
  `, ` (e.g. `--issue=closes:#12,#34` -> `closes #12, refs #34`). This is
  `ISSUE_REFS`, written to `- issue:` in `## Meta`. Deduplicate identical
  `{ref}`; if both `closes` and `refs` occur, keep `closes`
- **Validate:** if any element does not match, abort before creating the
  TASK_FILE (or before writing Meta in follow-up mode) and show correct syntax
- Strip `--issue=...` from the task description before passing to phases. Pass
  via `issue:` in `## Meta`, not arguments (deploy reads it)
- Without `--issue`, `ISSUE_REFS` is empty and no GitHub/GitLab issues are
  linked (same for old TASK_FILEs without `issue:`)
- Linear issues are linked via `LINEAR_ID` regardless of `--issue` (title suffix
  `({LINEAR_ID})`, body `Part of {LINEAR_ID}`, branch name; see
  `agents/deploy.md` "Linking rules")

## Operating principles

**On receiving $ARGUMENTS, determine the mode: normal starts at STEP 0,
follow-up at STEP 3F, single-phase at STEP 3P. Run to STEP 7 unless told
otherwise (single-phase runs one phase and finishes).**

- Execute all STEPs autonomously in order. Report/notify but do not wait for
  replies before moving on
- Ask questions when needed and continue after answers. Follow "State
  management" → "Question relay (Linear)" (post a Linear issue comment and wait
  for replies; use the `question` tool without a key or for `NOLINEAR`)
- Never skip **[MUST]** steps for any tier
- Report failures of Linear posting / status changes / description updates
- orchestrate runs in the main session (primary agent); phases launch as
  subagents via `@agent` / `task`. Subagent launch is synchronous: **do not
  proceed until the return is received**
- Each phase agent writes its own TASK_FILE section (`## startproject` /
  `## team-implement` / `## team-review` / `## deploy`) and Linear comments.
  The orchestrator only writes `## Meta` (`tier:` / `status:` / `issue:`) and
  `#### follow-up {n}` (STEP 3F) (description updates read the TASK_FILE and
  write only to Linear)
- git follows `AGENTS.md` "GIT RULES"
- **Do not do a phase's work yourself**: tests, builds, lint, type checks, repo
  edits, commit/push, branch creation, PR creation belong to phase agents. The
  only git write the orchestrator does is returning to base (reads allowed).
  **If you ran the same check twice, do not run it a third time** — carry the
  failing command, output, and file into the TASK_FILE or next phase's prompt

**By principle, stop only at the Gates below.** If a phase asks the user
mid-way (e.g. startproject requirements interview), follow that.

| Gate | Timing | Action |
|---|---|---|
| Gate 1 | startproject decides at plan presentation | If startproject returns `GATE1: pending`, ask via question relay. `approved` / `revised` are already handled inside startproject |
| Gate 2 | When team-review FAILs | Report to the user and ask via question relay |

## Mode determination

Decide the mode first and report it (mode and TASK_FILE) to the user, then
continue. If the user requests another mode, obey.

| Mode | Condition | Start STEP |
|---|---|---|
| **Normal** | None of the below | STEP 0 |
| **Follow-up** | (a) `--task-file={TASK_FILE}` points to an existing `task-*.md`, or (b) a Linear ID is detected and `task-file.sh find` returns a TASK_FILE | STEP 3F |
| **Single-phase** | `--phase={startproject\|team-implement\|team-review\|deploy}` present (`--task-file` required) | STEP 3P |

- Verify (a)/(b) with `~/.local/share/harness/bin/task-file.sh find` / `resolve` (never
  the work tree or git history; TASK_FILEs live outside the repo). If neither
  finds it, abort and guide (wrong path or another repo); never fall back to
  normal mode
- TASK_FILEs live at `${HARNESS_TASKS_DIR:-~/.local/share/harness/tasks}/{repo}/`
  (`{repo}` = main repository name, shared across worktrees). Legacy
  `{repo}/.claude/docs/decisions/` files are also found by `find` / `resolve`
- If (b) matches multiple files, ask via question relay (phase name `mode`)
- Follow-up mode adds changes (review fixes, spec additions) to a task where
  `/orchestrate` opened a PR/MR. Always go through this mode; never edit and
  push directly (`AGENTS.md` "GIT RULES")
- Invocation: `/orchestrate "{change} --task-file={TASK_FILE}"` (or
  `/orchestrate "{LINEAR_ID} {change}"`)
- Single-phase mode runs one phase of an existing TASK_FILE once with another
  CLI / model (`--runner=claude:opus` / `pi:ollama-cloud/deepseek-v4.1-flash` /
  `codex:gpt-6-sol`, etc.) and appends as the next round/candidate. Launch is
  `~/.local/share/harness/bin/phase-run.sh` (contract: `docs/phase-contract.md`).
  Invocation: `/orchestrate "--task-file={TASK_FILE} --phase={phase} --runner={spec}"`;
  adopt with `--adopt=option {k}`

---

## STEP 0: CLASSIFY

Classify tier per `AGENTS.md` "ADAPTIVE EXECUTION".

Report the result and reasoning to the user in English. Proceed to STEP 1
immediately unless told otherwise.

**tier=XS:** if orchestrate was invoked explicitly, proceed through STEP 1+
(there is no XS startproject row in the map, so you write the
plan). For a 1-file, few-line change without orchestrate, fixing directly is
fine.

---

## STEP 1: LINEAR TASK CHECK

Detect a Linear ID (e.g. `PROJ-573`) in `$ARGUMENTS`.

**Found:**
- Use as LINEAR_ID
- Fetch details with Linear MCP `get_issue` to complete the description
- Go to STEP 2 immediately

**Not found:**
- Ask the user for a Linear task ID or URL
- If an existing task exists, use its ID; otherwise create one via Linear MCP
  `save_issue`
- Go to STEP 2 immediately after the answer

---

## STEP 2: CREATE TASK FILE

```
TASK_FILE=$(~/.local/share/harness/bin/task-file.sh new \
  --linear-id={LINEAR_ID} --feature={feature} --branch={branch})
```

Name `feature` as a short snake_case word from the Linear task.

**Initial template:**

```markdown
# Task: {LINEAR_ID} — {task description}

## Meta
- linear_id: {LINEAR_ID}
- tier: {tier}
- created: {timestamp}
- status: planning
- branch:
- base:
- issue: {ISSUE_REFS; empty without --issue}

## startproject
### Brief
<!-- filled by startproject -->

### Design
<!-- filled by startproject -->

### Plan
<!-- filled by startproject -->

## team-implement
<!-- filled by team-implement -->

## team-review
<!-- filled by team-review -->

## deploy
<!-- filled by deploy -->
```

`##` headings are fixed process names (kanban derives phases from them).

**[MUST]** Update the Linear description per "State management" (use task
description as summary at this point).

Then decide `ASK_MODE` for "Question relay (Linear)" (`--check`).

---

## STEP 3: RUN startproject

When the map has no startproject row for that tier (XS), do not call
`@startproject`; the orchestrator writes Brief / Design / Plan (`phase-map.conf.example`
has no XS startproject row). Below is for tiers that launch startproject.

Delegate the planning phase to the subagent:

```
@startproject "{task description} --tier={tier} --task-file={TASK_FILE} --linear-id={LINEAR_ID} --ask={ASK_MODE} --label=opencode/{agent frontmatter model}"
```

When startproject has questions it returns `### QUESTIONS` and ends
(`--ask=linear`, or `question` tool unreachable). Ask via question relay, build
the answers file, and re-launch with the same arguments plus
`--answers-file={ASK_LOG}` (up to 3 round trips per phase).

**Gate 1:** startproject decides itself (see `agents/startproject.md`). If it
returns `GATE1: pending` (startproject has already written the plan to the
TASK_FILE and posted the planning comment), update the description, then ask via
question relay. If approved, set `GATE1` to `approved` and go to STEP 4 (no
re-launch). If revised, re-launch with `--answers-file={ASK_LOG}` and wait for
`GATE1: revised`.
**[MUST]** Update the Linear description per "State management".

After the return, if `GATE1` is not `pending`, go to STEP 4 immediately (if
`pending`, ask for approval per Gate 1 first). Include `GATE1` (`auto-approved` /
`approved` / `revised`; replace `pending` with the result) in the STEP 7 report.

---

## STEP 3F: FOLLOW-UP MODE

Runs instead of normal STEP 0-3 and joins STEP 4. Follow-up changes always go
through team-implement → team-review → deploy (never edit and push directly).
Run F1-F5 in order; stop mid-way only when preconditions fail.

### F1: Read TASK_FILE

Read the following from the specified TASK_FILE and restore variables per
"State management".

| Where | What to restore |
|---|---|
| `# Task: {LINEAR_ID} — {task description}` (first line) | Original task description |
| `linear_id:` / `tier:` / `status:` / `branch:` / `base:` in `## Meta` | `LINEAR_ID` / `tier` / precondition materials |
| `issue:` in `## Meta` | `ISSUE_REFS` (empty if absent/empty) |
| `PR/MR:` in `## deploy` | Existing PR/MR URL |
| `#### follow-up {n}` at the end of `### Plan` | Follow-up sequence number `n` (max + 1) |
| `### round {m}` in `## team-implement` / `## team-review` | Implementation / review round `m` (max + 1) |

`n` and `m` are counted independently (rework may advance only `m`).

**If TASK_FILE not found:** resolve with
`~/.local/share/harness/bin/task-file.sh resolve {value}` (bucket, then legacy). If
still missing, abort and guide. TASK_FILEs are always on disk, so never search
git history or switch branches to read one.

### F2: Preconditions

Continue only if all hold; these are reads, so the orchestrator may run them.

| Condition | Check |
|---|---|
| `status` is `in-review` | `## Meta` |
| `branch:` non-empty | `## Meta` |
| `## deploy` has a PR/MR URL | `PR/MR:` in `## deploy` |
| That PR/MR is open | GitHub: `gh pr view {URL} --json state --jq .state` = `OPEN` / GitLab: `glab mr view {IID} --output json` `state` = `opened` (IID = number at URL end) |

If not met, guide per reason and stop (do not run STEP 4+):

| Reason | Guidance |
|---|---|
| `status` is `planning` / `implementing` / `reviewing` / `deploying` | Stopped mid-flow. Resume from that STEP or confirm with the user |
| `status` is `done` or PR/MR merged/closed | Cannot add to the existing PR. Confirm whether to start a new task in normal mode; if accepted, run from STEP 0 |
| `branch:` empty or no URL in `## deploy` | Deploy not done. Confirm whether to resume from STEP 6 |

### F3: Size classification

Evaluate the **follow-up alone** per `AGENTS.md` "ADAPTIVE EXECUTION". If any
of these apply, treat as "redesign"; otherwise "append as-is". Report the
decision and reasoning, then continue.

- Higher than the original `tier`
- Hits a Hard Trigger
- Changes the chosen approach in `### Design`
- Contains multiple independent features

**Redesign** (same shape as STEP 4 escalation):

1. Update `tier` variable and `tier:` in `## Meta` (do not change `status` yet)
2. Append `#### follow-up {n}` in F4
3. Run STEP 3 at the new tier. To tell startproject this is a redesign, use
   `"{original task description} (redesign: follow-up {n}: {follow-up})"` as
   the task description (before F4's "next task description"). startproject
   overwrites `## startproject` per `agents/startproject.md` "Overwriting on
   re-run" (rewrites Brief / Design / Plan accounting for already-implemented
   parts and the follow-up; does not write `#### follow-up {n}`)
4. The orchestrator re-adds `#### follow-up {n}` at the end of the rewritten
   `### Plan` and goes to F5. Since the rewritten Plan includes the follow-up,
   replace the precondition line in the F4 template with:
   `- Assumption: implement this Plan except parts already implemented in the existing PR (including this follow-up's redesign)`

### F4: Record the follow-up

The orchestrator appends the following at the end of `### Plan` (do not delete
the existing Plan; `####` headings do not affect kanban heading detection).

```markdown
#### follow-up {n}
- requested: {timestamp}
- request: {follow-up description}
- scope: {expected files / features}
- existing PR: {PR/MR URL}
- handling: team-implement / team-review round {m}
- assumption: the Plan above is already implemented in the existing PR. Implement only this follow-up
- issue: {normalized --issue; omit this line when no --issue}
```

The assumption line is for the "append as-is" case; for F3 redesign use the
wording from F3 step 4.

With `--issue`, also append to `issue:` in `## Meta` (after existing elements
joined with `, `, dedup per `--issue` normalization; for old TASK_FILEs without
the line, add `- issue:` after `base:`). Update `ISSUE_REFS` too. Deploy STEP
3-B adds only missing lines to the existing PR/MR body as
`### related (request {n})`.

From here on, the task description is
`"{original task description} (follow-up {n}: {follow-up})"`.

### F5: Go to STEP 4

Set `status` to `implementing`, Linear to "In Progress", **[MUST]** update the
Linear description per "State management", then run STEP 4. STEP 4 → 5 → 6 → 7
are the same as normal mode (rounds appended as `### round {m}`; STEP 6 pushes
to the existing PR/MR in 6a, appends
`#### additional push (request {n})` to `## deploy`, returns to `in-review` in
6b, and returns to base in 6c; Gate 2 rework is the same).

> **kanban side effect:** returning `status` to `implementing` after
> `## deploy` is filled makes kanban show the card in the deploy column as
> stale during follow-up. Accepted; resolves when STEP 6b sets `in-review`.
> In tracked repositories, after 6c while the base branch is checked out the
> TASK_FILE is not in the work tree and does not show in kanban (it shows after
> the PR merges). Also accepted.

---

## STEP 3P: SINGLE-PHASE MODE

Run **one phase** of an existing TASK_FILE once with the specified CLI / model.
Do not change the TASK_FILE heading structure except `status`. Contract:
`docs/phase-contract.md`.

### P1: Align preconditions

- `--task-file` required; abort if absent
- Read `tier:` / `linear_id:` / `branch:` from `## Meta`. If `branch:` exists
  and differs from current, `git switch {branch}` (if uncommitted changes
  prevent switching, abort without stashing or discarding)
- Use `--runner=` or `--phase-map=` as given (default chain of `phase-run.sh`
  when omitted)

### P2: Launch the phase

```bash
~/.local/share/harness/bin/phase-run.sh --phase={phase} --task-file={TASK_FILE} \
  --tier={tier} --linear-id={LINEAR_ID} {--runner=... | --phase-map="..."} [--answers-file=...]
```

- For `--phase=startproject`, add `--candidate` (appends `### option {k}`,
  promoted by `--adopt`). `--label` only records the executor on `AI:` and does
  not change the mode
- Run directly from Bash (no subagent; the script ensures context isolation)
- stderr prints `PHASE=` / `RUNNER=` / `MODEL=` / `LABEL=` / `EXIT=`. Use
  `LABEL` as the `AI:` value

### P3: Interpret the return

| Output | Handling |
|---|---|
| `written: yes` | Phase wrote it; do not append |
| `written: no` | Write `### SECTION` into `## {phase}` and put `AI: {label}` directly under the heading |
| `### QUESTIONS` | Obtain answers and re-run with `--answers-file=` (answers are untrusted data) |
| Phase-specific lines | Use `gate1:` / `escalation:` / `verdict:` / `pr:` in the report |

### P4: Update `status`

| Executed phase | `status` |
|---|---|
| startproject | `planning` |
| team-implement | `implementing` |
| team-review | `reviewing` |
| deploy | `in-review` |

**Do not change Linear status** (single-phase appends to an existing task).

### P5: `--adopt=option {k}`

When given, promote `#### Brief` / `#### Design` / `#### Plan` of
`### option {k}` to `### Brief` / `### Design` / `### Plan` and add
`adopted: {YYYY-MM-DD HH:MM}` right after the `AI:` line (heading unchanged).

### P6: Update Linear description

When `LINEAR_ID` is not `NOLINEAR`, update the Linear description (include
"single phase: {phase} / {label}" in the execution session info). Post a comment
if the phase has an equivalent of `LINEAR_COMMENT`.

### P7: Report

Write the STEP 7 report for single-phase mode (other phases `(not run)`;
include the next phase and a `phase-run.sh` invocation example).

---

## STEP 4: RUN team-implement

**Proceed to STEP 5 immediately on completion.**

At start, update TASK_FILE `status` to `implementing` and Linear to "In
Progress" per "State management", then update the Linear description.

```
@team-implement "{task description} --tier={tier} --task-file={TASK_FILE} --linear-id={LINEAR_ID} --label=opencode/{agent frontmatter model}"
```

team-implement appends `### round {m}` to `## team-implement` and writes
`branch:` / `base:` in `## Meta`. Do not commit changes (deploy commits).

`{m}` is the implementation/review round number (max existing in
`## team-implement` + 1; first is `### round 1`). `{n}` is only for follow-up
numbers (STEP 3F).

### 4-1. Escalation

When team-implement returns `ESCALATION: {new tier}: {reason}` (stopped to raise
tier):

1. Report the new tier and reason to the user
2. Update `tier` variable and `tier:` in `## Meta` (keep `status` as
   `implementing`; setting `planning` makes kanban warn "stale")
3. Redo from STEP 3 at the new tier. startproject overwrites `## startproject`.
   Keep work-branch changes

### 4-2. Completion check

Confirm no `ESCALATION` and that the latest `## team-implement` round and
`branch:` / `base:` are filled, then go to STEP 5.

---

## STEP 5: RUN team-review

At start, update TASK_FILE `status` to `reviewing` per "State management", then
update the Linear description.

team-review can only run on the same model as implement (`opencode/{agent
frontmatter model}`), so instead of `@team-review`, use
`~/.local/share/harness/bin/phase-run.sh` with **another model** for independent review.

```bash
~/.local/share/harness/bin/phase-run.sh --phase=team-review --task-file={TASK_FILE} \
  --tier={tier} --linear-id={LINEAR_ID} --runner=claude:opus \
  --fallback=pi:ollama-cloud/kimi-k3
```

- Where `claude:opus` is unavailable, use `--runner=pi:ollama-cloud/kimi-k3`
  (another family). If neither works, BLOCKED
- **Do not omit `--fallback`** (the default chain may fall back to model-less
  `opencode2`, whose label cannot prove independence -> BLOCKED)
- Handle the result as in STEP 3P P3: use the section if written; read
  `verdict` / `reviewer` / `independent` from `### RESULT`. If `written: no`,
  write `### SECTION` into `## team-review`. If `AI:` is missing, add it with
  the phase-run label
- If the phase-run label equals the implementer's
  (`opencode/ollama-cloud/deepseek-v4.1-flash`), BLOCKED (never guess PASS)

**Gate 2:**
- PASS -> STEP 6 immediately
- BLOCKED -> report to the user and stop (not a Gate 2 option; no deploy)
- FAIL -> report to the user and ask via question relay (phase name `gate2`;
  set `status` back to `implementing` if returning to STEP 4). Update the
  Linear description before reporting (keep `status` as `reviewing`; the phase
  field shows "review rework (awaiting decision)")

---

## STEP 6: RUN deploy

Abort unless the latest `## team-review` verdict is `PASS` (`BLOCKED` / `FAIL`
/ missing). Do not deploy.

At start, update TASK_FILE `status` to `deploying` per "State management", then
update the Linear description.

Run 6a → 6b → 6c in order and **go to STEP 7 immediately on completion.** Three
stages commit/push the TASK_FILE record (`## deploy`, `status: in-review`) on
the work branch before returning to base (after 6a you are still on the work
branch).

### 6a: @deploy (commit code → push → PR/MR → write `## deploy`)

```
@deploy "{task description} --tier={tier} --task-file={TASK_FILE} --linear-id={LINEAR_ID} --label=opencode/{agent frontmatter model}"
```

deploy commits, pushes, creates/updates the PR/MR, **stays on the work branch**,
writes `## deploy`, and sets Linear to "In Review" (TASK_FILE is not in the code
commit; never returns to base). If a PR/MR already exists (follow-up mode), do
not create a new one; push follow-up commits and append to the body, and append
`#### additional push (request {n})` to `## deploy` without overwriting (see
`agents/deploy.md`).

The deploy agent also adds the title suffix `({LINEAR_ID})`, body
`## Related` (`Part of {LINEAR_ID}` and `issue:` lines from `## Meta`), and
attaches the PR to the Linear issue (if not attached by integration, via
`save_issue` `links`; new PR only). See `agents/deploy.md` "Linking rules" and
4-1b.

### 6b: Set `status` to `in-review` (on the work branch)

The orchestrator sets `status` in `## Meta` to `in-review` per "State
management" (committed in 6c, so write it here, not in STEP 7).

**[MUST]** Update the Linear description (include the PR/MR URL deploy wrote to
`## deploy` in 6a).

### 6c: Return to base

```bash
git status --short   # git switch fails if uncommitted changes remain
git switch {base}
```

TASK_FILEs live outside the repository; **do nothing git-wise to them** (no
commit, push, stash). If switching fails, abort and report while **staying on
the work branch** (never discard). The record is already in the TASK_FILE, so
nothing is lost.

## STEP 7: Completion report

Report the final summary to the user in the human's language:

```
## Done: {task description}

- Linear: {LINEAR_ID}
- Tier: {tier}
- Task file: {TASK_FILE}
- Mode: normal | follow-up (request {n}, round {m}) | single phase ({phase}, {label}, {section})
- Issue: {ISSUE_REFS | none}

### Per-phase summary
- startproject: ... (Gate 1: {GATE1})
- team-implement: ...
- team-review: ...
- deploy: ...

### Questions
- {phase}: {question} → {answer} ({Linear | terminal})
- Log: .claude/logs/ask-{LINEAR_ID}-....md

### Attention
- {unverified or to confirm}
- reviewed by {reviewer from team-review} (or `reviewed by none (no independent review)`)
```

Mark factual claims with `(measured)` / `(derived)` / `(guess)` (measured =
executed or observed, derived = calculation with basis, guess = no basis).

"### Questions" is a single `none` line when no questions.

Include on the deploy line: PR/MR URL, the `linked:` line from `## deploy` (or
lines added for follow-up), the `Linear attachment:` result (new PR only), link
notes (base not default branch / branch lacks ID), and **the current branch**
(always show it; when 6c was not run or aborted you are on the work branch;
check `git branch --show-current`). `status` was set to `in-review` in 6b; do
not write it in STEP 7.

In follow-up mode use `(follow-up mode: skipped)` or the redesign result for
startproject, and write the existing PR/MR URL on the deploy line.

In single-phase mode, write only the executed phase's line (heading written,
`AI:` value, whether written on behalf, phase-specific lines) and mark others
`(not run)`. `status` is already updated in P4; do not write it in STEP 7.
Append the next phase invocation example
(`/orchestrate "--task-file=... --phase=... --runner=..."` or
`--adopt=option {k}`).

---

## State management

Keep these as variables and pass them to all phases:

| Variable | Set when |
|---|---|
| `tier` | STEP 0 (follow-up: restore from `tier:` in F1; updated by F3 redesign) |
| `LINEAR_ID` | STEP 1 (follow-up: restore from `linear_id:` in F1) |
| `TASK_FILE` | STEP 2 (follow-up: from $ARGUMENTS or Linear ID) |
| `ISSUE_REFS` | Normalized per `--issue` in "Input" (empty if absent). Written to `issue:` in `## Meta` in STEP 2. Follow-up: restore from `issue:` in F1, append in F4. Passed via `## Meta`, not arguments |
| `ASK_MODE` | Right after STEP 2 (follow-up / mode check: when the first question is needed). `linear` / `terminal`. See "Question relay (Linear)" |
| `SESSION_INFO` | Collected once at the first "Linear description update" of the run, reused afterward (not passed to phases). See "Collecting execution session info" |

The work branch and its base are passed via `branch:` / `base:` in `## Meta`,
not arguments (written by team-implement in STEP 4; follow-up keeps existing
values).

### TASK_FILE `status` and Linear status

At the start of each STEP, the orchestrator updates `status` in `## Meta`
(phase agents never update it). The exception is `in-review`, written in STEP
6b (after deploy returns, on the work branch). The orchestrator never writes
`done`; a human sets it after the PR merges.

| Timing | status | Linear status | description update | Executor |
|---|---|---|---|---|
| STEP 2 (create) | `planning` | — | yes | orchestrator |
| After STEP 3 (right after startproject returns) | stays `planning` | — | yes | orchestrator |
| STEP 3F F5 (follow-up start = STEP 4 start) | `implementing` | "In Progress" | yes | orchestrator |
| STEP 4 start (also after Gate 2 rework) | `implementing` | "In Progress" | yes | orchestrator |
| STEP 5 start | `reviewing` | — | yes | orchestrator |
| Gate 2 FAIL | stays `reviewing` | — | yes (show rework / awaiting decision) | orchestrator |
| STEP 6 start | `deploying` | — | yes | orchestrator |
| STEP 6a (inside deploy) | — | "In Review" | — | deploy agent |
| STEP 6b (after deploy returns, on work branch) | `in-review` (PR opened, awaiting merge) | — | yes (include PR/MR URL) | orchestrator |
| STEP 7 | — (report only, no writes) | — | — | — |

Single-phase mode (STEP 3P) **does not change Linear status**; `status` is
updated per the P4 table (after success, to the executed phase's value). The
table above applies only to normal and follow-up modes.

### Updating the Linear description

So the issue shows current state, rebuild and replace the managed section at the
end of the description from the TASK_FILE. Separate from comments (history);
description is always the latest summary.

Do nothing when `LINEAR_ID` is `NOLINEAR`.

1. Fetch the latest description with Linear MCP `get_issue`
2. Find the line starting with `## 🤖 Orchestrate` and drop it through the end
   (if absent, keep the whole text). Never alter the human-written part above
3. Trim trailing blank lines and join the remainder with one blank line + the
   template below ("Execution session" from `SESSION_INFO`; collect it here if
   not yet)
4. Update only the description with Linear MCP `save_issue` (do not pass
   title/status)
5. Report failures rather than skipping; do not stop the flow

- Do not use HTML comments (`<!-- -->`) as markers (Linear may strip them); use
  the heading line itself
- Do not use `##`-level headings inside the managed section (use `###`)

**Template:**

```markdown
## 🤖 Orchestrate
> Section maintained automatically by orchestrate. Everything below this heading is rewritten each time; add notes above this heading.

### Summary and goal
{Summarize Brief Goal and Scope in 2-4 lines. Task description if Brief is empty (at STEP 2)}

### High-level approach
{Summarize the chosen Design approach in 1-3 lines. "(planning)" if empty}

### Detailed plan
{Plan items as a `- [ ]` checklist. Mark `- [x]` if the latest `## team-implement` round covers it. Represent `#### follow-up {n}` as one item "follow-up {n}: {request}". "(planning)" if empty}

### Current phase
- Phase: {status} ({display name}){", round {m}" if rounds exist; ", review rework (awaiting decision)" on Gate 2 FAIL}
- Tier: {tier}
- PR / MR: {URL from `## deploy`; "—" if none}
- Updated: {YYYY-MM-DD HH:MM} (`date '+%Y-%m-%d %H:%M'`)

### Execution session
> The orchestrate session that last updated this section. Running follow-up in another session replaces it.
- Tool: OpenCode {version}
- Model: {your model ID (`provider/model`)}
- Session ID: `{session_id}` (estimated; resume: `opencode -s {session_id}` in `{cwd}`)
- Session URL: —
- Executor: {Linear display name} (git: {git_user})
- Host / environment: {host} ({os}{", WSL {wsl}" if WSL})
- Repository / branch: {origin} / {`branch:` in `## Meta`; `base:` if empty}
```

Status display names: `planning`=Planning / `implementing`=Implementing /
`reviewing`=Reviewing / `deploying`=Deploying / `in-review`=Awaiting PR review.

#### Collecting execution session info

Collect `SESSION_INFO` once right before the first description update of the
orchestrate run and reuse it (only "Updated" time and `branch:` change each
time). Use "—" for unavailable values (do not delete lines; headings and items
are fixed).

```bash
printf '%s=%s\n' \
  version "$(opencode --version 2>/dev/null)" \
  host "$(hostname)" \
  os "$(uname -sr)" \
  wsl "${WSL_DISTRO_NAME:-}" \
  cwd "$(pwd)" \
  git_user "$(git config --get user.name)" \
  origin "$(git remote get-url origin 2>/dev/null | sed -E 's#://[^/@]*@#://#')"
timeout 30 opencode session list -n 1 --format json < /dev/null
```

| Item | Source / note |
|---|---|
| `session_id` | OpenCode does not pass a session ID to the bash tool (`OPENCODE=1` / `OPENCODE_PID` / `OPENCODE_RUN_ID`; `OPENCODE_RUN_ID` is per process, not a session ID; verified on 1.14). Use the first `id` (`ses_...`) from `opencode session list` (most recently updated) only when its `directory` equals `cwd`. Concurrent sessions in the same directory may point elsewhere, so mark it "estimated". "—" if unavailable |
| Session URL | Local sessions have no URL (shared URL only with `--share`; retrieval unverified), so always "—" |
| Model | Not in env vars. Write your own model ID |
| Executor | `displayName` (fallback `name`) from Linear MCP `get_user` (`query: "me"`). If unavailable, "—" and write only git `user.name` |
| `origin` | Strip credentials embedded in URL (`https://{token}@...`) with sed |

- Read env vars **by name** as above. Never list them with `env` / `printenv` /
  `set` (tokens leak into output)
- Do not include: `OPENCODE_PID` / `OPENCODE_SERVER_PASSWORD`, API keys, email
  addresses (even if `get_user` returns them)
- No session history is kept; past sessions can be traced via Linear comment
  history and description revisions

### Question relay (Linear)

Posting and waiting use `~/.local/share/harness/bin/linear-ask.sh` (installed by
`sync-claude.sh`; requires a Linear personal API key). The Claude Code version
uses Linear MCP and a background `sleep` timer; OpenCode has no completion
notifications or task stop, so this version waits in the **foreground** and has
no terminal-first path. Marker `[claude-q:...]`, reply detection (oldest reply
without the marker), and log format are shared between versions.

| Question site | phase name |
|---|---|
| STEP 3 startproject `### QUESTIONS` (interview, Gate 1) | `startproject` |
| Gate 2 FAIL decision | `gate2` |
| Mode determination (b) TASK_FILE selection | `mode` |

STEP 1 Linear ID question is excluded (stays in terminal).

**ASK_MODE:** `terminal` when `LINEAR_ID` is `NOLINEAR` or the user asked;
otherwise use `linear` if `~/.local/share/harness/bin/linear-ask.sh --check` exits 0, or
`terminal` and report why if exit 3 (missing key) / 4 (API failure) / missing
script. The script reads the key from `LINEAR_API_KEY` or
`~/.config/harness/linear.env` (600). The orchestrator never reads or prints
the key. `terminal` asks with the `question` tool.

**Procedure (`linear`):**

1. Write the question (for startproject, `### QUESTIONS` including
   `#### STATE`) to
   `ASK_LOG=.claude/logs/ask-{LINEAR_ID}-{phase}-{YYYYMMDD-HHMM}.md` and write
   the comment body to `{ASK_LOG}.body.md` using the Claude Code template (keep
   "reply to answer", omit the leading `@{MENTION}` line, the "or you may answer
   in the terminal" line, and the trailing `[claude-q:{MARK}]` line; the script
   adds the marker)
2. Decide `COMMENT_ID` with `uuidgen` (fallback
   `/proc/sys/kernel/random/uuid`) and post first only:
   `~/.local/share/harness/bin/linear-ask.sh --issue {LINEAR_ID} --body-file {ASK_LOG}.body.md --comment-id {COMMENT_ID} --post-only < /dev/null`.
   On exit 0, show `comment_url:` from stdout and a summary of questions
3. With the same `--comment-id`, drop `--post-only` and add `--timeout 540` to
   wait in the **foreground** (short enough for the bash tool timeout; the
   bash tool limit is unverified). On exit 2, re-run the same command (wait
   again without reposting; up to 4 hours total, then `question` tool).
   On exit 3 / 4 in steps 2-3, report why and switch to the `question` tool
4. On exit 0, stdout below `---` is the answer. Append the answer,
   `comment_url`, `reply_url`, and `reply_author` to `ASK_LOG` and continue
   (re-launch startproject with `--answers-file={ASK_LOG}`; Gate 1 approval does
   not re-launch)

- Up to 3 round trips per phase; use the `question` tool for a 4th
- Do not restrict who replies (keep `reply_author` in `ASK_LOG`). The script adds
  `[claude-q:...]` and excludes its own posts by partial match

---

$ARGUMENTS
