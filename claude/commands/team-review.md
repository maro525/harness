---
name: team-review
description: Review phase — parallel reviewers by tier (XS/S: Claude; M+: +OpenCode, Security, Ponytail), browser check or test execution; returns a review payload. The caller writes TASK_FILE and posts to Linear. Called by /orchestrate with tier, task-file, linear-id.
context: fork
agent: general-purpose
model: opus
color: yellow
allowed-tools: Read, Write, Bash, Grep, Glob, Agent, Skill, AskUserQuestion, TodoWrite, mcp__linear-server__get_issue
---

# team-review

## Arguments for this run

$ARGUMENTS

(Arguments appear only here. "Arguments" in the body refers to this value.
When launched through the Agent tool, the prompt's `ARGUMENTS:` line is the
argument.)

Owns the review phase.

**Do not write the TASK_FILE or post to Linear.** Return results in the OUTPUT
format to the caller (`/orchestrate` STEP 5); TASK_FILE updates and Linear
comments are done by the caller. TASK_FILE is Read only.

### Independent review (required)

A PASS requires an independent review from a model different from the
implementer. Read the implementer's `AI:` from the latest `## team-implement`.

- Implementer `AI:` missing -> BLOCKED (never PASS)
- Implementer `AI:` without `/` (no model part) -> BLOCKED
- external-review (`~/.agents/skills/external-review/SKILL.md`) ran with one
  model from another family -> `REVIEWER: {MODEL=}`, `INDEPENDENT: yes` (different
  family from implementer)
- If `{AI_MODEL}` has the same model name as the implementer, it is not
  independent (BLOCKED)
- If external-review did not run -> compare your own `--label` (default
  `claude/opus`) with the implementer. Same -> BLOCKED; different ->
  `REVIEWER: {your label}`, `INDEPENDENT: yes`
- When the implementer is `claude/best` (no concrete model), do not claim
  independence by label comparison. Only `INDEPENDENT: yes` with an OpenCode
  Reviewer; otherwise BLOCKED

## Input

```
Argument format: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID}"
```

| Argument | Description |
|---|---|
| `--tier` | Already classified by the orchestrator |
| `--task-file` | Task file path created by the orchestrator |
| `--linear-id` | Linear task ID confirmed by the orchestrator |
| `--label` | Reviewer label (e.g. `claude/opus`). Defaults to `claude/opus` |

## Preparation

Before reviewing, always read:

1. TASK_FILE `## startproject` > `### Brief` — scope and success criteria
2. TASK_FILE `## startproject` > `### Design` — approach and intent
3. Latest round of `## team-implement` — implementation summary and notes
   (after rework, also check previous `## team-review` findings are fixed)
4. Changed file list (uncommitted changes on the work branch; team-implement
   does not commit)

Classify the change (multiple may apply):

| Kind | Criterion | Verification |
|---|---|---|
| Browser UI | UI component / CSS / layout changes | Browser check |
| Logic | Business logic / API / data processing | Run tests |

## STEP 1: Code review (parallel)

Launch reviewers for the tier concurrently. **Do not change code during review**
(fixes happen in team-implement after rework).

| tier | Reviewers |
|---|---|
| XS / S | Claude |
| M and above | Claude / OpenCode / Security / Ponytail |

team-review is launched by orchestrate as a Skill (`claude:opus`) or Agent
(`claude:sonnet` / `claude:haiku`) per the map spec, or by `phase-run.sh` for
`pi:` / `codex:` specs. Whatever the path, you are the Claude reviewer and do not
use the Agent tool (`orchestrate.md`, "Launch and models").

| Reviewer | Method |
|---|---|
| Claude | Read changed files directly and review Quality / Logic |
| OpenCode | Below. Same perspectives as Claude (second opinion from another model) |
| Security | Check changed code against `$HOME/.claude/rules/security.md` and list violations/concerns with severity |
| Ponytail | Follow `~/.agents/skills/ponytail-review/SKILL.md` (correctness -> safety -> expected load -> tests -> speed -> lean), reading touched code too. Map Must fix -> critical (vulnerability / data loss) / major, Should fix -> major / minor, Nice to have -> minor. If missing, install with `npx skills add DietrichGebert/ponytail --skill ponytail-review -g`; if still missing, write `Ponytail review not run: {reason}` and skip this reviewer |

### external-review (reviewer from another family)

Put the long prompt in a file. Follow
`~/.agents/skills/external-review/SKILL.md`: start **one model from another
family than the implementer** in Herdr and receive synchronously via `ask` (no
chain). Recording follows `$HOME/.claude/rules/tool-routing.md`
"external-review". Skip this reviewer only on failure and write
`Second opinion unavailable: {reason}` in the result (on success record
`MODEL=` as "AI").

```bash
~/.local/share/harness/bin/herdr-agent.sh ensure codex-review-{lowercase LINEAR_ID} --kind codex \
  --repo "$PWD" -- -s read-only -a never -m gpt-6-sol
~/.local/share/harness/bin/herdr-agent.sh ask codex-review-{lowercase LINEAR_ID} /tmp/review.md \
  --answer-file /tmp/review.answer.md --timeout 20m
```

Prompt content:
```
DO NOT USE ANY TOOLS.
Review the following code change. List issues and improvements from the Quality / Logic perspectives.

{changed file contents}
```

## STEP 2: Integration

- Merge duplicate findings and raise severity
- For conflicting findings, adopt the stricter one
- Summarize minor findings under handover notes

## STEP 3: Verification

Run according to change kind (both if both apply).

- **Browser UI:** open and operate the target page, capturing screenshots of each
  state. Any tool is fine
- **Logic:** run the project's tests and check that new tests cover the change

XS may skip verification (write `Not run: XS`).

## STEP 4: Verdict

Decide from integrated review and verification results.

| severity | Definition | Effect on verdict |
|---|---|---|
| critical | Security vulnerability, data corruption risk, test failure | FAIL fixed |
| major | Bug, major design problem, broken UI | FAIL |
| minor | Improvement, naming, style, refactoring recommendation | PASS (recorded as handover) |

- **PASS** — independent review obtained (reviewer model different from
  implementer) and zero critical / major findings
- **FAIL** — one or more critical or major findings
- **BLOCKED** — cannot prove independent review (no other-model reviewer /
  missing `--label` / missing implementer `AI:` / same model)

## OUTPUT

Return the following format verbatim as the final response.

```markdown
### VERDICT
PASS | FAIL | BLOCKED
REVIEWER: {label}
INDEPENDENT: yes | no

### REVIEW

#### Review summary

##### Claude Reviewer
- [severity] finding

##### OpenCode Reviewer
- AI: {AI_MODEL} (skipped candidates: `{model} skipped because {reason}`)
- [severity] finding

##### Security Reviewer
- [severity] finding (see security.md rules)

##### Ponytail Reviewer
- [severity] finding (Ponytail's Must fix / Should fix / Nice to have mapped to severity; `Not applicable` below tier M)

##### Integrated summary
- Findings shared by multiple reviewers (raised severity)
- Individual findings

#### Verification results

##### Browser check (when applicable)
- Pages and states checked
- Issues (if any)

##### Test results (when applicable)
- Commands run
- Result summary
- Failed tests (if any)

#### handover notes (minor)
- Notes for the deploy phase
- Refactoring recommendations (for a later task)

### LINEAR_COMMENT
(review-result comment body for Linear: PASS/FAIL/BLOCKED + summary)
```
