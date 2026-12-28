---
name: team-review
description: Review phase of a task file workflow. Reads the task file's Brief, Design and latest team-implement entry, reviews the uncommitted changes on the work branch from Quality/Logic, Security and Ponytail viewpoints, runs tests or a browser check, and appends a PASS/FAIL entry to the team-review section. Use when asked to review an implementation recorded in a task file.
metadata:
  phase: team-review
  writes: "## team-review"
---

# team-review

Owns the review phase. Read the implementation recorded in `## team-implement`
as uncommitted changes on the work branch, and write the verdict yourself into
`## team-review`.

**Do not modify code during review.** Write only `## team-review` in the
TASK_FILE. Fixes happen in team-implement after a rework.

### Independent review (required)

A PASS requires reviewing with a `--label` **different** from the latest
`## team-implement` `AI:` (independent).

- Missing `--label` / missing implementer `AI:` / same model → cannot prove
  independence
- Compare the **model part** of labels (after the first `/`). A different CLI
  name alone (`codex/X` vs `pi/X`) is not independent
- `--label` without `/` (e.g. `opencode2`) → cannot prove independence → BLOCKED
- Implementer `AI:` without `/` (e.g. `opencode2`) → BLOCKED
- Cannot prove independence → `**VERDICT: BLOCKED**` +
  `##### independent review unavailable` (reason) + RESULT `verdict: BLOCKED`.
  Never PASS
- Only a second opinion from **another label (another model)** can rescue
  independence, and only when its result is applied; write that label in
  `reviewer:`
- A same-model second opinion may be taken but keeps `independent: no` (cannot
  PASS; BLOCKED) and is not written in `reviewer:`
- BLOCKED is neither PASS nor FAIL (no deploy)

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={executor}]"
```

| Argument | Description |
|---|---|
| `--task-file` | **Required.** If missing, stop and report |
| `--tier` | Default `tier:` in `## Meta`, then `S` |
| `--linear-id` | Default `linear_id:` in `## Meta`. If missing or `NOLINEAR`, post nothing to Linear |
| `--label` | Executor (`{ai}/{model}`). Written on the `AI:` line under the heading. Supplied by the caller; optional for direct calls |

## Write rules

- Write only the `## team-review` section. **Never write `status:` in
  `## Meta`.** Do not add `##` headings (kanban maps them to columns; `###` and
  below are free). Nothing outside `## team-review`.
- Never overwrite existing rounds. Append at the **end** of `## team-review`.
- Heading is `### round {m}`. No executor or timestamp in headings. `{m}` is the
  latest round number in `## team-implement` (1 if none). Another executor may
  re-review the same `m`; identical headings simply appear side by side
  (distinguished by the `AI:` line).
- With `--label`, write `AI: {label} ({YYYY-MM-DD HH:MM})` on the **line
  immediately under the heading** (no blank line). Otherwise omit (never guess
  your name).
- Do not explain "which path/tool executed this" in the section (the executor is
  shown only by the `AI:` line).
- **Always write even on FAIL** (keep the rework history).
- Timestamp format: `date '+%Y-%m-%d %H:%M'`. Use the caller-provided value if
  present; otherwise run `date` (never guess).

## Dialogue and external tools

- Ask the user when possible. When not possible (non-interactive), continue
  with reasonable assumptions and record them in `#### assumptions (inferred)`.
- Subagents, browsers, and Linear: use if available, otherwise do it yourself
  and say so in the section.
- For review by an external AI, follow `~/.agents/skills/external-review/SKILL.md`
  (start one other-family model via `herdr-agent.sh ensure`, receive
  synchronously via `ask --answer-file`). Invocation:
  `$HOME/.claude/rules/tool-routing.md` "external-review". On failure, write
  `Second opinion unavailable: {reason}` and do not switch models.
- Linear: if tools exist, post a review-result comment to `LINEAR_ID`;
  otherwise do not post. Never change Linear status.

---

## Preparation

Before reviewing, always read:

1. `## startproject` > `### Brief` — scope and success criteria
2. `## startproject` > `### Design` — approach and intent
3. Latest round of `## team-implement` — summary and notes (after rework, also
   check whether previous critical / major findings are fixed)
4. Changed file list — **uncommitted** changes on the work branch (team-implement
   does not commit)

```bash
git branch --show-current          # if different from branch: in Meta, git switch {branch} first
git status --porcelain
git diff                           # tracked changes; read untracked files individually
```

Reading and working-directory discipline:

- **Locate files with `grep -n` and read only the needed range.** Never stream
  whole files into context with `cat` / `sed` (`cat` as a command argument is
  allowed).
- **Run commands from the given working directory.** On a wrong-cwd failure, do
  not retry with `cd <dir> &&`; use `git -C {repo}` or `cd {repo}` once.
- **Context budget:** stay within the runner's default window (do not widen
  it). Split by module when reading would exceed the window (roughly >20 files
  or >100k tokens).

Switching branches is the only exception to "do not modify code" (to align the
review target). If uncommitted changes prevent switching, do not stash or drop;
stop and report.

Excluded from review (note what was excluded and why in the section):

- The TASK_FILE itself
- Out-of-scope uncommitted changes (files outside the Brief, carry-overs from
  other tasks)

Classify the change (multiple may apply):

| Kind | Criterion | Verification |
|---|---|---|
| Browser UI | UI component / CSS / layout changes | Browser check |
| Logic | Business logic / API / data processing | Run tests |

---

## STEP 1: Code review (perspectives, sequential)

Do not use parallel reviewers; review **on one model, perspective by
perspective, in order**. The number of perspectives depends on tier.

| tier | Perspectives |
|---|---|
| XS / S | Quality / Logic |
| M and above | Quality / Logic, Security, Ponytail |

List findings per perspective with severity (critical / major / minor).

### Quality / Logic

Read the changed files directly and check correctness, readability, consistency
with existing patterns, and test adequacy.

- If a Plan step is `- skip:`, check that a reason is given (a reasonless skip
  is minor).

As a fallback when an independent review (another model) is unavailable, you may
take a same-perspective second opinion once via a subagent (separate context) if
available (same model, so `independent: no`; cannot PASS → BLOCKED; not written
in `reviewer:`). Put the long prompt in a file. If unavailable, errored, or
empty, do not retry; write `Second opinion unavailable: {reason}` under
`##### second opinion`.

### Security (tier M and above)

Check the changed code against this checklist and list violations/concerns with
severity.

- [ ] No hardcoded secrets (API keys, passwords); read from environment
- [ ] External inputs (requests, files, environment) are validated
- [ ] SQL uses parameterized queries, not string concatenation
- [ ] User input is escaped before HTML embedding (template auto-escape on)
- [ ] Error messages do not leak connection strings or internal paths to
      attackers (details go to logs)
- [ ] Logs contain no secrets or personal data
- [ ] New dependencies are pinned (`==`); no unnecessary dependencies added

### Ponytail (tier M and above)

Review the change following `~/.agents/skills/ponytail-review/SKILL.md`. Read
not just the diff but the touched code (callers, callees, tests). Perspectives:
correctness → safety → expected load → tests → speed → lean (unnecessary code).
Read expected load from the repository (README, deploy config) and state
assumptions in the section.

Keep Ponytail's categories (Must fix / Should fix / Nice to have) and map them
to severity:

| Ponytail category | severity |
|---|---|
| Must fix (bug / security / data loss / breaks under expected load) | critical (vulnerability / data loss) or major |
| Should fix (risky untested code / real slowness / duplication / overloaded function / code that should not exist) | major (bug / design problem) or minor |
| Nice to have (small speedup / shorter form) | minor |

- Accept only findings with a concrete example (this input / this situation /
  this error). Drop findings without one. Do not include style preferences.
- Excessive complexity, duplication, reuse of existing code (old Simplify
  perspectives) go under lean. **Do not edit code** (findings only).
- If `~/.agents/skills/ponytail-review/SKILL.md` is unreadable, install it with
  `npx skills add DietrichGebert/ponytail --skill ponytail-review -g`. If that
  fails, write `Ponytail review not run: {reason}` under `##### Ponytail` and
  skip only this perspective (PASS / FAIL still decided by the others).

---

## STEP 2: Integration

- Merge duplicate findings and raise their severity.
- For conflicting findings, adopt the stricter one.
- Summarize minor findings under handover notes.

---

## STEP 3: Verification

Run according to the change kind (both if both apply).

- **Browser UI:** open and operate the target page and check each state. Any
  tool is fine. If the environment cannot drive a browser, write
  `Not run: {reason}`.
- **After checking, close everything you started ([MUST]).** Always stop
  headless browsers (`agent-browser close`) and dev servers started for
  verification (`next dev` / `pnpm dev` / `vite`, etc.). Leftovers linger a day
  and consume memory. Verify with `ss -ltnp | grep -E 'next|vite'` and
  `ps -eo pid,args | grep -c agent-browser/browsers` being 0 for your processes.
  **Never report while they are still running.**
- **Logic:** run the project's tests and check that new tests cover the change.
  If tests are absent or cannot run, write `Not run: {reason}`.

XS may skip verification (write `Not run: XS`).

---

## STEP 4: Verdict

Decide from the integrated review and verification results.

| severity | Definition | Effect on verdict |
|---|---|---|
| critical | Security vulnerability, data corruption risk, test failure | FAIL fixed |
| major | Bug, major design problem, broken UI | FAIL |
| minor | Improvement suggestion, naming, style, refactoring | PASS (recorded as handover) |

- **PASS** — independent review obtained and zero critical / major findings
- **FAIL** — one or more critical or major findings
- **BLOCKED** — independence cannot be proven (missing `--label` / missing
  implementer `AI:` / same model). Not FAIL (no rework)

---

## STEP 5: Writing

**[MUST]** Append the following to the end of `## team-review` in the TASK_FILE
(always write even on FAIL).

```markdown
### round {m}
AI: {label} ({YYYY-MM-DD HH:MM})

#### VERDICT: PASS / FAIL / BLOCKED

##### independent review unavailable
(BLOCKED only; state the reason)

#### assumptions (inferred)
(only when assumptions were made non-interactively)

#### Review summary

##### Quality / Logic
- [severity] finding

##### second opinion
- [severity] finding (or `Second opinion unavailable: {reason}`)

##### Security
- [severity] finding (`Not applicable` below tier M)

##### Ponytail
- [severity] finding (Ponytail's Must fix / Should fix / Nice to have mapped to severity; `Not applicable` below tier M)

##### Integrated summary
- Findings shared by multiple perspectives (raised severity)
- Individual findings
- Excluded files and reasons

#### Verification results

##### Browser check (when applicable)
- Pages and states checked
- Issues (if any) / Not run: {reason}
- Cleanup: browser closed / dev server stopped (port and PID)

##### Test results (when applicable)
- Commands run
- Result summary
- Failed tests (if any)

#### handover notes (minor)
- Notes for the deploy phase
- Refactoring suggestions (for a later task)
```

**[MUST]** If Linear integration tools exist, post PASS / FAIL and a summary
as a comment on `LINEAR_ID` (never change status).

If the comment is 3+ lines, draft it with
`~/.local/share/harness/bin/draft.sh --kind=reply` (posting is yours; verify facts and
numbers before use). Same for review replies. If used, add `Draft: pi/<model>`
to `AI:`.

---

## Final message

Always end with this form. If the TASK_FILE could not be written (sandbox,
etc.), use `written: no` and the caller writes the `SECTION` content on your
behalf.

```markdown
### RESULT
- phase: team-review
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## team-review` > `### round {m}`
- linear: posted | not posted (reason)
- verdict: PASS | FAIL | BLOCKED
- reviewer: {label | none}
- independent: yes | no

### SECTION
{the section verbatim from its heading (### ...); include it even when written: no}
```
