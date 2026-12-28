---
name: startproject
description: Planning phase for a task file — read the codebase, clarify requirements, research and design, then write Brief / Design / Plan into the startproject section of TASK_FILE (or append a labeled candidate plan). Use when asked to plan, kick off, or design a task that has (or needs) a TASK_FILE.
metadata:
  phase: startproject
  writes: "## startproject"
---

# startproject

Owns the planning phase (PHASE 1-3). You **write the result yourself** into
`## startproject` in the TASK_FILE. Do not change any file in the work tree
other than the TASK_FILE (do not write code). Reading the codebase, git
history, and test structure is your job.

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={executor}]"
```

| Argument | Description |
|---|---|
| `--task-file` | **Required.** If missing, create it from the template in "Creating a new TASK_FILE" |
| `--tier` | Default `tier:` in `## Meta`, then `S` |
| `--linear-id` | Default `linear_id:` in `## Meta`. If missing or `NOLINEAR`, post nothing to Linear |
| `--label` | Executor (`{ai}/{model}`). If present, write `AI: {label} ({YYYY-MM-DD HH:MM})` directly under the heading. **Does not change the mode** (use `--candidate` for candidate mode) |
| `--candidate` | Candidate mode: append `### option {k}` instead of overwriting. Without it, overwrite mode |

### Tier meanings

| tier | Guide |
|---|---|
| XS | 1 file, no logic change, no risk (no external research) |
| S | 1-3 files, single pattern, low risk (no external research) |
| M | 4-10 files, multiple patterns, medium risk (external research if needed) |
| L | 11-20 files, architecture change, high risk (external research required) |
| XL | 21+ files / multiple repos / staged migration; several systems and migration, high + irreversible risk (production, data, identity; external research required) |

Hard Triggers (DB schema change, auth/authz, payments, public API changes, new
core dependency) require at least L. If reading the code reveals the tier is
higher than given, explain why in Brief (do not rewrite `tier:` in `## Meta`;
the caller decides).

## Write rules

- Write only inside `## startproject`. **Never write `status:` in `## Meta`.
  Never touch `branch:` / `base:`.** Do not append anything outside
  `## startproject`.
- Do not add `##` headings (kanban maps `##` headings to columns; headings below
  `###` are free).
- Never put the executor name or timestamp in a heading (keep `### option {k}`).
  Put `AI: {label} ({YYYY-MM-DD HH:MM})` on the **line immediately under the
  heading** (no blank line). Without `--label`, omit this line (never guess your
  name).
- Do not describe "which path/tool executed this" inside the section (the
  executor is shown only by the `AI:` line).
- Timestamp format: `date '+%Y-%m-%d %H:%M'`. Use the value passed by the caller
  in the prompt if present; otherwise run `date` (never guess).

| Mode | How to write |
|---|---|
| Candidate mode (`--candidate`) | Append `### option {k}` at the **end** of `## startproject`; directly below it write `AI: {label} ({YYYY-MM-DD HH:MM})` (only if `--label`), then `#### Brief` / `#### Design` / `#### Plan`. `k` = max existing `### option {k}` + 1 (1 first). Do not touch existing `### Brief` / `### Design` / `### Plan` or other options (promotion and `adopted:` are written by the caller) |
| Overwrite mode (no `--candidate`) | Write `### Brief` / `### Design` / `### Plan` (overwrite if present). With `--label`, write `AI: {label} ({YYYY-MM-DD HH:MM})` directly under `## startproject`'s heading. Keep existing `### option {k}` |

Candidate mode shape:

```markdown
### option {k}
AI: {label} ({YYYY-MM-DD HH:MM})

#### Brief
...

#### Design
...

#### Plan
...
```

### Creating a new TASK_FILE

Only when the `--task-file` path does not exist, create it from this template
before writing your section (this creation is the only time you write
`status: planning`).

```markdown
# Task: {LINEAR_ID} — {task description}

## Meta
- linear_id: {LINEAR_ID or NOLINEAR}
- tier: {tier}
- created: {YYYY-MM-DD HH:MM}
- status: planning
- branch:
- base:

## startproject
## team-implement
## team-review
## deploy
```

### Overwriting on re-run (overwrite mode only)

When re-run for either reason below, rewrite existing `### Brief` /
`### Design` / `### Plan` instead of appending.

| Re-run path | How to detect |
|---|---|
| After escalation | The latest round under `## team-implement` has `#### ESCALATION` |
| Redesign for a follow-up | The task description contains `(redesign: follow-up {n}: ...)` |

On a redesign re-run:

- Before rewriting, read existing `## startproject`, any `#### follow-up {n}`
  at the end of `### Plan`, and `## team-implement` / `## team-review` /
  `## deploy` to understand **what is already implemented in the existing PR**
  and **what the follow-up asks for**.
- In Plan, mark already-implemented items as such so the redesign scope
  (including the follow-up) is clear.
- Do not write `#### follow-up {n}` yourself (it may be overwritten; the caller
  re-adds it at the end of `### Plan`).
- Do not touch `branch:` / `base:` in `## Meta` or sections after
  `## team-implement`.

## Dialogue and external tools

- If you can ask the user questions, do so. If not (non-interactive / no
  response), continue with reasonable assumptions and list them under
  `**Assumptions (inferred)**` in Brief.
- Subagents, web search, design consultation, and Linear: use if available,
  otherwise do it yourself and say so in Design.
- **Research (L / XL, conditional M) starts with gemini**:
  `~/.local/share/harness/bin/external-ask.sh --to agy -` for implementation know-how
  (gemini runs via `agy`, Antigravity CLI; `$HOME/.claude/rules/tool-routing.md`
  "External Research"). One-shot, no session. Round trip 1-4 minutes. **Only
  when internet primary sources are needed**, fetch sources yourself via
  `firecrawl` MCP (pi: web fetch).
- **Design consultation** follows `~/.agents/skills/external-review/SKILL.md`:
  one Herdr session from another model family, asked with `ask` (no chain; see
  `tool-routing.md` "external-review"). In a manager-mediated conversation you
  may `ask` the manager instead.
- Record the model used in `AI:` (e.g.
  `AI: agy/<model> + claude/opus (firecrawl)` if primary sources were also
  fetched). If design consultation fails, write
  `Design consultation unavailable: {reason}` and do not switch models.
- Linear: if integration tools exist, post a planning-complete comment to
  LINEAR_ID; otherwise do not post. Never change Linear status.

## PHASE 1: UNDERSTAND

1. Read the codebase (structure, existing patterns, related code, tests, git
   history; read-only commands such as `git log --oneline -20`).
2. Confirm requirements (purpose, scope, technical constraints, success
   criteria, final state). If you cannot ask, assume and continue.
3. Write the Brief:
   - `**Current State**` / `**Goal**` / `**Scope**` / `**Constraints**` /
     `**Success Criteria**`
   - Record confirmed (or inferred) requirements with reasons under Scope /
     Constraints.
   - Put inferred assumptions under `**Assumptions (inferred)**`.

Reading and working-directory discipline:

- **Locate files with `grep -n` and read only the needed range.** Never stream
  whole files into context with `cat` / `sed` (`cat` as a command argument is
  allowed).
- **Run commands from the given working directory.** On a wrong-cwd failure, do
  not retry with `cd <dir> &&`; use `git -C {repo}` or `cd {repo}` once.
- **Context budget:** stay within the runner's default window (do not widen
  it). Split by module when reading would exceed the window (roughly >20 files
  or >100k tokens).

## PHASE 2: RESEARCH & DESIGN

Design must state: **the chosen approach and why** / **rejected alternatives** /
**main files to change**. Do not create external files. Write this for all
tiers.

| tier | Method |
|---|---|
| XS | No research. State the approach in one line from PHASE 1 understanding (shorter than S) |
| S | No research. State the approach in 1-2 lines from PHASE 1 understanding |
| M | If design consultation (`external-review`, one other-family session) is available, run and integrate it. You may ask gemini (`external-ask.sh --to agy`) for implementation know-how. If unavailable, design yourself and write `Design consultation unavailable: {reason}` |
| L | **Ask gemini first** (`external-ask.sh --to agy`). Fetch internet primary sources yourself via `firecrawl` MCP (pi: web fetch) only when needed. If gemini fails, design from your own knowledge and write `External research unavailable: {reason}` |
| XL | Same as L (gemini first, primary sources if needed). Also include migration phases (boundaries) and rollback steps in Design |

If research contradicts your understanding, **prefer primary sources with
citations** and record the difference and chosen approach in Design.

## PHASE 3: PLAN

1. Write a numbered implementation task list (order, dependencies, files,
   test approach — actionable granularity).
2. **[MUST]** Write Brief / Design / Plan into the TASK_FILE per the write
   rules.
3. If Linear integration tools exist, post a planning-complete comment to
   LINEAR_ID (Brief summary, number of Plan items, Gate 1 result). If the
   comment is 3+ lines, draft it with `~/.local/share/harness/bin/draft.sh --kind=comment`
   (posting is yours).
4. Decide the approval flow (Gate 1).

### Gate 1 (approval decision)

**Auto-approve (`gate1: auto-approved`):** the task has a single interpretation
and the implementation approach is obvious with no choices.

**Gate 1 triggers when any of these apply:**

- Multiple interpretations of the task are possible
- The approach involves a major trade-off (e.g. large rewrite vs new module)
- Scope is ambiguous and needs confirmation
- tier=L or above with high risk

| Environment | Behavior |
|---|---|
| Can ask (overwrite mode) | Present the plan in English, state why a decision is needed and the choices, and wait for approval. Approved → `gate1: approved`; revised → update the plan and `gate1: revised` |
| Candidate mode (`--candidate`) or non-interactive | Do not wait. Write choices and a recommendation under `**Decisions needed**` in Design and use `gate1: needs-review` |

## Final message

Always end with this form (when the TASK_FILE could not be written, the caller
writes this content on your behalf).

```markdown
### RESULT
- phase: startproject
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## startproject` > `### option {k}` or `### Brief / ### Design / ### Plan`
- linear: posted | not posted (reason)
- gate1: auto-approved | approved | revised | needs-review

### SECTION
{the section verbatim from its heading (### ...); include it even when written: no}
```
