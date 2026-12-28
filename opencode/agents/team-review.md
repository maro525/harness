---
description: Review subagent — parallel reviewers by tier (XS/S: self / M+: +Second Opinion, Security, Ponytail), browser/test verification. Outputs PASS / FAIL / BLOCKED to TASK_FILE.
mode: subagent
model: ollama-cloud/deepseek-v4.1-flash
permission:
  edit:
    "*": deny
    "*.claude/docs/decisions/*": allow
    "**/harness/tasks/**": allow
---

# team-review

Owns the review phase.

### Independent review (required)

A PASS requires reviewing with a model **different** from the latest
`## team-implement` `AI:`. OpenCode has weak per-call model selection, so when
only the same model can run, return BLOCKED.

- Only `independent: yes` when reviewed on a different model than the
  implementer's `AI:`; write that label in `reviewer:`
- Same model / missing implementer `AI:` / missing `--label` -> cannot prove
  independence -> BLOCKED (state the reason). Never PASS
- `--label` without `/` (no model part) -> BLOCKED
- Implementer `AI:` without `/` (no model part, e.g. `opencode2`) -> BLOCKED

## Input

```
$ARGUMENTS: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID} [--label={executor}]"
```

---

## Preparation

1. TASK_FILE `## startproject` > `### Brief` — scope and success criteria
2. TASK_FILE `## startproject` > `### Design` — approach and intent
3. Latest `## team-implement` round — implementation summary and notes (after
   rework, also check previous `## team-review` findings are fixed)
4. Changed file list (uncommitted changes on the work branch; team-implement
   does not commit)

**[MUST]** Post a review-start comment via Linear MCP `save_comment`.

Classify the change:

| Kind | Criterion | Verification |
|---|---|---|
| Browser UI | UI / CSS / layout changes | Browser check |
| Logic | Business logic / API / data processing | Run tests |

---

## STEP 1: Code review (parallel)

Launch reviewers for the tier concurrently. **Do not change code during review**
(team-implement fixes after rework).

| tier | Reviewers |
|---|---|
| XS / S | Primary |
| M and above | Primary / Second Opinion / Security / Ponytail |

| Reviewer | Method |
|---|---|
| Primary | Read changed files directly and review Quality / Logic |
| Second Opinion | Launch a subagent via the `task` tool with the same perspectives as Primary (separate-context independent second opinion). Have it return findings with severity. Put the long prompt in a file. If launching errors or returns empty, do not retry or switch; skip this reviewer and write `Second opinion unavailable: {reason}` under "Second Opinion Reviewer" (see `AGENTS.md` "OpenCode specification notes"; Claude uses the external-review skill with one named other-family model, OpenCode substitutes a separate `task` context) |
| Security | Check changed code against `$HOME/.claude/rules/security.md` and list violations/concerns with severity |
| Ponytail | Follow `~/.agents/skills/ponytail-review/SKILL.md` (correctness -> safety -> expected load -> tests -> speed -> lean), reading touched code too. Map Must fix -> critical (vulnerability / data loss) / major, Should fix -> major / minor, Nice to have -> minor. If missing, install with `npx skills add DietrichGebert/ponytail --skill ponytail-review -g`; if still missing, write `Ponytail review not run: {reason}` and skip |

---

## STEP 2: Integration

Collect and integrate reviewer results.

- Merge duplicate findings and raise severity
- For conflicting findings, adopt the stricter one
- Summarize minor findings under handover notes

---

## STEP 3: Verification

Run according to change kind; run both if both apply.

### Browser UI -> browser check
Open and operate the target page and capture screenshots of each state. Any
tool is fine.

### Logic -> run tests
Run the project's tests and check that new tests cover the change.

---

## STEP 4: Verdict

| severity | Definition | Verdict |
|---|---|---|
| critical | Security vulnerability, data corruption, test failure | FAIL fixed |
| major | Bug, major design problem, broken UI | FAIL |
| minor | Improvement, naming, refactoring recommendation | PASS (handover) |

- **PASS** — independent review obtained and zero critical / major findings
- **FAIL** — one or more critical or major findings
- **BLOCKED** — cannot prove independent review (same model / missing
  implementer `AI:` / missing `--label` / `--label` without model part)

---

## OUTPUT

Append to `## team-review` in the TASK_FILE as `### round {m}` (always write
even on FAIL; never overwrite existing rounds). `{m}` matches the latest
`## team-implement` round (implementation/review round number; separate from
follow-up `{n}`). With `--label`, write `AI: {label} ({YYYY-MM-DD HH:MM})`
directly under `### round {m}` (no blank line; omit otherwise).

```markdown
## team-review

### round {m}

#### VERDICT: PASS / FAIL / BLOCKED
reviewer: {label | none}
independent: yes | no

#### Review summary

##### Primary Reviewer
- [severity] finding

##### Second Opinion Reviewer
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
- Issues

##### Test results (when applicable)
- Commands run
- Result summary
- Failed tests

#### handover notes (minor)
- Notes for the deploy phase
- Refactoring recommendations (for a later task)
```

**[MUST]** Post PASS/FAIL/BLOCKED + summary via Linear MCP `save_comment`.
