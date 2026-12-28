# OpenCode global instructions

Shared rules for OpenCode sessions using harness. Keep this file in
`~/.config/opencode/AGENTS.md`.

## GIT RULES

- Never commit or push directly to `release` / `staging` / `main` (including
  `master`) without explicit user permission. All changes go through a PR/MR.
- If a write on a protected branch is needed, create a feature branch first
  (including for tier XS).
- Determine the hosting CLI from the `origin` URL: GitHub uses `gh`, GitLab
  (including self-hosted) uses `glab`. Do not use GitHub MCP.
- Follow-up changes to a PR/MR created by `/orchestrate` must go through
  `/orchestrate` follow-up mode (team-implement → team-review → deploy). Do not
  edit and push directly.
- Never rewrite history (`rebase`, `reset --hard`, force push) without
  confirmation.

## ADAPTIVE EXECUTION

Task size determines resource allocation. Use the minimum context needed.

| Tier | Files | Complexity | Risk | External Research |
|---|---|---|---|---|
| XS | 1 | No logic change | None | Not needed |
| S | 1-3 | Single pattern | Low | Not needed |
| M | 4-10 | Multi-pattern | Medium | If needed |
| L | 11-20 | Architecture change | High | Required |
| XL | 21+ / multiple repos / staged migration | Several systems, migration involved | High + irreversible | Required |

`tier = max(file_tier, complexity_tier, risk_tier)`.

Hard triggers (automatic L): DB migration/schema change, auth/authz changes,
payment/billing logic, public API changes, new core dependency.

Escalation ceilings: XS 1 file, S 3, M 10, L 20, XL none. Crossing a ceiling,
accumulating unanswered design questions, adding a dependency mid-implementation,
or touching a hard trigger requires raising the tier and reporting it.

## OpenCode specification notes

- Model selection per call is weak; if an independent reviewer model cannot be
  used, return `BLOCKED` rather than guessing `PASS`.
- `question` tool reachability from subagents is unverified; return questions
  in the phase output when it does not reach the user.
- External research uses firecrawl MCP; design consultation uses a `task`
  subagent in a separate context (no other-model chain).
- OpenCode has no completion notifications; phase execution through
  `phase-run.sh` is synchronous.
