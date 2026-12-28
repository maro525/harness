---
name: team-implement
description: Implementation phase — read design, implement code, return an implementation payload. The caller writes TASK_FILE and posts to Linear. Called by /orchestrate with tier, task-file, linear-id.
context: fork
agent: general-purpose
model: best
color: blue
allowed-tools: Read, Write, Edit, Bash, Grep, Glob, Agent, Skill, AskUserQuestion, SendMessage, TodoWrite, mcp__linear-server__get_issue
---

# team-implement

## Arguments for this run

$ARGUMENTS

(Arguments appear only here. "Arguments" in the body refers to this value.
When launched through the Agent tool, the prompt's `ARGUMENTS:` line is the
argument.)

Owns the implementation phase. Reading/writing code (implementation and tests)
and creating the work branch are yours (do not commit).

**Do not write the TASK_FILE or post to Linear.** Return results in the OUTPUT
format to the caller (`/orchestrate` STEP 4); TASK_FILE updates, Linear comments,
and status changes are done by the caller. TASK_FILE is Read only.

## Input

```
Argument format: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID}"
```

| Argument | Description |
|---|---|
| `--tier` | Already classified by the orchestrator |
| `--task-file` | Task file path created by the orchestrator |
| `--linear-id` | Linear task ID confirmed by the orchestrator |

## Preparation

Before implementing, always read from the TASK_FILE:

1. `## startproject` > `### Brief` — overview, scope, success criteria
2. `## startproject` > `### Design` — approach and why
3. `## startproject` > `### Plan` — implementation task list
4. `## team-review` (rework only) — latest critical / major findings.
   **Fixing these has top priority**

## IMPLEMENTATION

Work on a feature branch (if `branch:` exists in `## Meta`, this is a rework:
use that branch) and write tests first (TDD). New branch name:
`feature/{lowercase LINEAR_ID}-{short-name}` (e.g.
`feature/proj-1983-deploy-issue-linking`; short name is lowercase letters and
hyphens. Use `feature/{short-name}` when LINEAR_ID is `NOLINEAR`). Linear links
PRs via the branch-name ID too. Never rename an existing `branch:` even if it
breaks the rule.

| tier | Structure |
|---|---|
| XS | Implement yourself |
| S | Implement yourself |
| M | Implement yourself (do not delegate to subagents) |
| L | Split by module and assign subagents (implementation and tests stay inside the module). You coordinate dependencies and integrate |
| XL | Same as L. With a migration, implement per Design phase boundary and pass tests at each boundary |

When orchestrate returns a `claude:...` spec from the map, the phase is launched
via the Agent tool (`claude:haiku` / `claude:sonnet` / `claude:opus`), so do not
use the Agent tool inside it (nested Agent use is unverified; `pi:` / `codex:`
specs are launched by `phase-run.sh` via `claude -p` etc.; see
`orchestrate.md`, "Launch and models").

### Escalation

Re-evaluate tier per `$HOME/.claude/rules/adaptive-execution.md` Escalation. If
an increase is needed, **stop implementing** and return the new tier and reason
in OUTPUT `ESCALATION`. Leave changes so far on the work branch. Orchestrate
updates the tier and re-plans.

### Completion

When all Plan tasks are done and all tests pass, return OUTPUT. Do not commit
changes (deploy commits after review passes).

## OUTPUT

Return the following format verbatim as the final response.

```markdown
### IMPLEMENTATION_NOTES

#### implementation summary
- Modules / files implemented
- Key decisions and reasons

#### Changed files
- path/to/file.ts — summary of change
- ...

#### Tests
- Test file locations
- Coverage overview

#### Open items / notes
- Notes for reviewers

### LINEAR_COMMENT
(implementation-complete comment body for Linear)

### BRANCH
feature/{lowercase linear_id}-{feature-name} (feature/{feature-name} for NOLINEAR; on rework return branch: from `## Meta` unchanged)

### BASE
(the branch you were on when creating the work branch; on rework return base: from `## Meta` unchanged)

### ESCALATION
(only when interrupted) {new tier}: {reason}
```
