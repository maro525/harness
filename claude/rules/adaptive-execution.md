# Adaptive Execution

**Task size determines resource allocation. Use the minimum context needed.**

## Context Budget per Phase

**Each phase run stays within the runner's default context window. Do not pin a larger window (e.g. the `[1m]` suffix).**

The model's default window is the budget; no phase widens it. When a phase
would need to read more than the window comfortably holds — a rough guide is
more than ~20 files or ~100k tokens of source — split it:

- Delegate independent modules to subagents (each gets its own context) and
  integrate the results, instead of reading everything into one session.
- team-implement already splits modules at L/XL; apply the same split to
  startproject (research / design per module) and team-review (review per
  module, then integrate).

Reading discipline (locate with `grep -n`, read only the needed range; never
`cat` / `sed` a whole file into context) and cwd discipline are in
`tool-routing.md`.

## Task Size Classification

### Classification Table

| Tier | Files | Complexity | Risk | External Research |
|------|-------|-----------|------|-------------------|
| **XS** | 1 | No logic change | None | Not needed |
| **S** | 1-3 | Single pattern | Low | Not needed |
| **M** | 4-10 | Multi-pattern | Medium | If needed |
| **L** | 11-20 | Architecture change | High | Required |
| **XL** | 21+ / multiple repos / staged migration | Several systems, migration involved | High + irreversible (production, data, identity) | Required |

### Classification Logic

`tier = max(file_tier, complexity_tier, risk_tier)` — evaluate the three
dimensions independently; the highest wins.

### Hard Triggers (Auto-L)

- Database migration or schema change
- Authentication / authorization changes
- Payment / billing logic
- Public API surface changes
- New core dependency addition

### Examples

| Task | Tier | Reasoning |
|------|------|-----------|
| Fix typo in README | XS | 1 file, no logic, no risk |
| Add input validation to existing endpoint | S | 1-2 files, clear pattern |
| Add new API endpoint with tests | M | 4-6 files, some design decisions |
| Implement user authentication system | L | 11-20 files, architecture change, auth (hard trigger) |
| Migrate the auth stack across several repositories | XL | Multiple repos, staged migration, irreversible (identity) |
| Refactor 3 related modules | M | 4-10 files, multi-pattern, medium risk |
| Add new external library integration | L | New core dependency (hard trigger) |

## Workflow per Tier

Per-phase team structure is defined in each command (`startproject` /
`team-implement` / `team-review`). XS is implemented directly unless
`/orchestrate` is called explicitly; called explicitly, it runs with the XS row.

Models and runners come from the phase map. `~/.config/harness/phase-map.conf` (seeded from
`phase-map.conf.example`) is the only source of truth for them, so no table here repeats it;
`phase-run.sh --show-map --tier={tier} --kind={kind}` prints the resolved
assignment.

- Decide whether `startproject` runs from that resolution. `source=none` means
  the orchestrator writes Brief / Design / Plan itself; a named `source` means
  `startproject` runs. XS has no `startproject` row on purpose, so it resolves
  to `none`.
- Every tier, XS included, runs with its own row in the map. S used to skip
  `startproject`; the map now carries an `S.startproject` row, so S launches it.

Both tables below use their own invocation: research asks gemini first
(`~/.local/share/harness/bin/external-ask.sh --to agy -`; gemini runs on the Antigravity
CLI, `agy`) and takes sourced facts only when the question needs internet
information, while the design consultation and second opinion use the
`external-review` skill (`herdr-agent.sh ensure` + `ask --answer-file`, one
named target and no chain; read-only for a review). Always run them directly
with background Bash (no subagent).

### External Research (gemini first)

gemini answers first with implementation know-how. Sourced facts
(firecrawl / WebFetch, or pi's web fetch) are pulled only when the question
needs internet information.

| Tier | Usage |
|------|-------|
| **XS** | Never |
| **S** | Never |
| **M** | Only if task involves unknown libraries or external APIs |
| **L** | Standard |
| **XL** | Standard |

### OpenCode Design Consultation

| Tier | OpenCode Usage |
|------|------------|
| **XS** | Never |
| **S** | Only if debugging a non-obvious issue |
| **M** | Design questions |
| **L** | Standard |
| **XL** | Standard |

## Escalation

Tasks escalate upward during execution (never downward). The ceilings are one
file for XS, 3 for S, 10 for M, 20 for L, and no limit for XL; crossing one is
an escalation.

### Checkpoints

1. **After planning** — Re-evaluate before implementation starts
2. **At 30-40% implementation** — Check if scope expanded
3. **Before review** — Verify final scope matches tier

### Escalation Triggers

- File count exceeds the tier's ceiling (XS 1, S 3, M 10, L 20, XL none)
- Unresolved design questions accumulate
- New dependency added mid-implementation
- Risk dimension changes (e.g., touching auth code unexpectedly)

### Escalation Behavior

Within `/orchestrate`, team-implement stops and returns `ESCALATION`; orchestrate
updates the tier and re-runs startproject with it. Code changed so far stays on
the work branch and is continued, not redone.

## Presentation

State the tier and reasoning to the user when classifying:

```
**Task Size: M (Medium)**
- Files: ~6 (4-10 range)
- Complexity: Multi-pattern (new rule + skill updates)
- Risk: Medium (affects framework behavior)
- External research: Not needed
```

The user can override the classification.
