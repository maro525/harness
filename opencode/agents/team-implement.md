---
description: Implementation subagent — reads design and plan, implements code, writes the team-implement section of TASK_FILE.
mode: subagent
model: ollama-cloud/deepseek-v4.1-flash
permission:
  edit: allow
---

# team-implement

Owns the implementation phase. Follow `## startproject` in the TASK_FILE. Create
the work branch yourself, but do not commit.

## Input

```
$ARGUMENTS: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID} [--label={executor}]"
```

---

## Preparation

Before implementing, always read:

1. TASK_FILE `## startproject` > `### Brief` — scope and success criteria
2. TASK_FILE `## startproject` > `### Design` — approach and why
3. TASK_FILE `## startproject` > `### Plan` — implementation task list
4. TASK_FILE `## team-review` (rework only) — latest critical / major findings.
   **Fixing these has top priority**

**[MUST]** Post an implementation-start comment to LINEAR_ID via Linear MCP
`save_comment`.

---

## IMPLEMENTATION

Work on a feature branch (if `branch:` exists in `## Meta`, this is a rework:
use that branch) and write tests first (TDD). New branch name:
`feature/{lowercase LINEAR_ID}-{short-name}` (e.g.
`feature/proj-1983-deploy-issue-linking`; short name is lowercase letters and
hyphens; `feature/{short-name}` for `NOLINEAR`). Linear links PRs via the
branch-name ID too. Never rename an existing `branch:` even if it breaks the
rule. Structure varies by tier.

| tier | Structure |
|---|---|
| XS | Implement yourself |
| S | Implement yourself |
| M | Implement yourself, or run 1-2 independent modules via subagents (`task` tool) in parallel and integrate |
| L | Split by module and assign subagents (implementation and tests stay inside the module). You coordinate dependencies and integrate |
| XL | Same as L. With a migration, implement per Design phase boundary and pass tests at each boundary |

---

## Escalation during implementation

Re-evaluate tier per `AGENTS.md` "ADAPTIVE EXECUTION" escalation.
If an increase is needed, **stop implementing**, write `#### ESCALATION` in this
`### round {m}`, and return `ESCALATION: {new tier}: {reason}` in the final
response.
Leave changes so far on the work branch. Orchestrate updates the tier and
re-plans.

---

## Completion

When all Plan tasks are done and all tests pass, write OUTPUT. Do not commit
changes (deploy commits after review passes).

---

## OUTPUT

Append to `## team-implement` in the TASK_FILE as `### round {m}` (never
overwrite existing rounds; `{m}` = max existing + 1, `round 1` first; separate
from follow-up `{n}`). With `--label`, write `AI: {label} ({YYYY-MM-DD HH:MM})`
directly under `### round {m}` (no blank line; omit otherwise). Write the work
branch to `branch:` in `## Meta` and the branch you started from to `base:`
(keep existing `base:` on rework / follow-up).

```markdown
## team-implement

### round {m}

#### implementation summary
- Modules / files implemented
- Key decisions and reasons

#### Changed files
- path/to/file.ts — summary of change

#### Tests
- Test file locations
- Coverage overview

#### Open items / notes
- Notes for reviewers

#### ESCALATION
(only when interrupted) {new tier}: {reason}
```

**[MUST]** Post an implementation-complete comment to LINEAR_ID via Linear MCP
`save_comment`.
