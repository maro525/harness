---
name: harness-daily
description: Daily retrospective. Reconciles the day's sessions (parents/children), commands run by the coordinator vs children, failures, role drift (when a parent did a child's work), delegation ratio, and leftovers, then proposes up to three improvements for tomorrow. Use when the user asks for a retrospective, daily/weekly review, "how was yesterday", or "retro".
metadata:
  kind: review
  writes: "none in the repo (reads transcripts; writes nothing)"
---

# harness-daily

Use for "today's retrospective", "how was yesterday", "how was this week".
Numbers come from `~/.local/share/harness/bin/harness-daily.py`. **Do not paste them
verbatim; interpret what they mean.**

## Procedure

```bash
~/.local/share/harness/bin/harness-daily.py                    # today (JST)
~/.local/share/harness/bin/harness-daily.py --date 2026-11-18
~/.local/share/harness/bin/harness-daily.py --days 7           # last 7 days
~/.local/share/harness/bin/harness-daily.py --repo myapp       # filter by repository
```

1. First output the **overall** view (`--days 1`). If too large (>30 sessions or
   >100 drifts), re-run filtered with `--repo`.
2. Read the numbers (see below).
3. Present **at most three improvements**, at an actionable granularity (e.g.
   "hand tests to an orchestrate child"; "requests in `/tmp` are fine for the
   PM").

## Reading the output

| Section | What to look at |
|---|---|
| **Sessions** | Who did the work (PM / manager / orchestrator) and what children did (`orchestrate` implement→PR / `architect` design / `consult` investigate and report / `no role`). **Prefer the manager-assigned type (`work` record)** (`herdr-agent.sh worker --work`). Only for records without a type, infer from commands (marked with `?`). Many `no role` means many sessions worked without a manager |
| **Who started whom** | owner / boss from harness records. Shows the PM → manager → child tree (orchestrate / architect / consult; `work` record, or a guess from the name). Works even when the PM is Cursor without transcripts |
| **Failed commands** | exit ≠ 0 / `error`. Repeated identical failures point to a procedure or environment problem. MCP failures show as `error` without an exit code |
| **Role drift** | Count of repo edits / test-build-lint / git writes / PR creation done by PM / manager / orchestrator. **Children (orchestrate / architect / consult) doing them is their job and not counted.** Writing request files in `/tmp` or PR bodies is not drift (PM's job). If concentrated in one session, that session's process is the problem |
| **Instruction-flow efficiency** | Delegation ratio (share of child work in harness records; unrecorded children count as self) — 50%+ is the target. Zero `ensure`/`delegate`/`external-ask` means doing everything yourself. Repetition (`git status` ×12) is wasted steps |
| **Tokens and cost** | Per-model input (including cache reads), cache rate, output, `$`, `$` / step. `$` is the amount recorded by Claude Code and pi; Codex shows list price. Per-model `+` means some sessions have unknown cost. **Never compare raw token counts across models** (cache accounting differs; the script normalizes; Claude splits one response across lines and dedups by `message.id`). If cache rate is below 90%, shrink the window or context. For high $/step sessions, check whether the result justified the steps |
| **Drafting** | Count of `draft.sh` (gemini) drafts vs outward-document operations (Linear / PR / MR / commit). Many outward docs with zero drafts means the rule (`tool-routing.md`, drafting outward text) is not being followed |
| **Leftovers** | Session records / worktrees / locks (+ unmanaged worktrees and lock guards). If non-zero, suggest `herdr-cleanup.sh` (**only run `--apply` after user approval**). Unmanaged worktrees (outside `~/.herdr/worktrees`) are not picked up by cleanup; mention fixing their location. `*.lock.guard` files are 0-byte flock files, not state: count them as task count, not leftovers |

## Output shape

```
# Summary (3-4 numbers, not all; include one cost figure)
# What went well (manager delegated to children, few failures, ...)
# What to fix (1-2 from drift/failures/repetition; include a one-line cause)
# Tomorrow's actions (up to 3, actionable)
```

- **Never invent numbers** (do not report counts absent from the script).
- Roles are decided from **records and executed commands**. checkout (repo root)
  is shared by PM and managers in parallel, so names are not inferred from cwd.
  Do not name sessions that have no name.
- Judge drift **by context**: writing request files, PR bodies, reads
  (`git status` / `gh pr view`), and `/tmp` writes are PM work.
- Do not blame children's failures; suspect **underspecified requests**
  (unclear completion criteria or allowed paths).
- If one day shows no trend, look at `--days 7`. Do not treat a one-off failure
  as a trend.

## Do not

- Do not delete leftovers yourself (`herdr-cleanup.sh` is report-only by
  default; `--apply` only after approval).
- Do not rewrite scripts or transcripts.
- Do not fill `$` estimates (write "unknown" when unrecorded; no currency
  conversion).
- Do not stop at "delegate more" — specify **which work, to which kind of
  child, and how to hand it over**.
