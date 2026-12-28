---
name: external-review
description: Get an independent review from a different model family through Herdr, without consult.sh. Use it for a team-review second opinion, a design objection, or any "what does a different model think" check. Names the model, records REVIEWER and AI_MODEL, and leaves the repository untouched.
metadata:
  kind: review
  writes: "none in the repository (prompt and answer live in $TMPDIR)"
---

# external-review (independent review from another family)

Have a model from a different family read the diff and design and give an
independent verdict. Creates one Herdr session; does not use `consult.sh`.
Consultations (design/policy brainstorming) are not this skill's job — ask a
manager with `ask`.

## Prerequisites

- `~/.local/share/harness/bin/herdr-agent.sh` (installed by `./sync-claude.sh`), `herdr`,
  `jq`
- The repository under review and a base ref (`origin/main`, etc.)
- The implementer's `AI:` (`{cli}/{model}`), read from `## team-implement` in
  the TASK_FILE

## When to use

- The independent review from another family required for team-review PASS
- When you want an opposing opinion on a design or policy
- The only independent verdict when the implementer's `AI:` has no model part
  (e.g. `claude/best`)

## Procedure

1. Do not pick the implementer's family. For `claude/*` implementations use
   codex or pi; for `codex/*` use claude or pi. **A different CLI name alone is
   not independence** (`claude/opus` and `claude/sonnet` are the same family).
   Name the model ID explicitly.
2. Choose the session name: `<kind>-review-<id>` (e.g. `codex-review-proj-1983`),
   within Herdr's 32-character limit (`docs/naming.md`).
3. Start the session read-only.

```bash
# codex
~/.local/share/harness/bin/herdr-agent.sh ensure codex-review-1983 --kind codex \
  --repo <repo> -- -s read-only -a never -m gpt-6-sol
# claude
~/.local/share/harness/bin/herdr-agent.sh ensure claude-review-1983 --kind claude \
  --repo <repo> -- --permission-mode auto --model opus
# pi (e.g. an ollama-cloud model)
~/.local/share/harness/bin/herdr-agent.sh ensure pi-review-1983 --kind pi \
  --repo <repo> -- -m ollama-cloud/kimi-k3.1-pro
# agy (gemini; --model is an id from agy models)
~/.local/share/harness/bin/herdr-agent.sh ensure agy-review-1983 --kind agy \
  --repo <repo> -- --model gemini-4-neon-high
```

`ensure` stderr `MODEL=` is this session's model name; record it as
`AI_MODEL=<kind>/<model>`.

4. Write the request to a file. Always include:

- Scope (`git -C <repo> diff --stat <base>...HEAD` and absolute paths of files
  to read)
- Design summary (paste the Design from `## startproject` in the TASK_FILE)
- Perspectives to judge (correctness, missing branches, broken assumptions,
  test sufficiency)
- Output shape (start with `VERDICT: PASS | FAIL | BLOCKED`, then reasons, then
  bullet findings)
- **Do not edit the repository** (read only)

5. Send and wait. Have the answer written to a file.

```bash
~/.local/share/harness/bin/herdr-agent.sh ask codex-review-1983 /tmp/review-1983.md \
  --answer-file /tmp/review-1983.answer.md --timeout 20m
```

`ask` waits until the session settles and prints the answer on stdout (or the
content of `--answer-file`). Extend timeouts with `--timeout`.

6. Verify the repository is clean: compare `git -C <repo> status --porcelain`
   before and after. If it changed, treat the review as failed and discard the
   changes. Read-only sessions should not cause this, but claude uses
   `--permission-mode auto`, so always check.

7. Record. Leave these three lines in the team-review result:

```
REVIEWER: {kind}/{model}
INDEPENDENT: yes (different family from implementer {AI})
AI: {kind}/{model}
```

8. Clean up with `~/.local/share/harness/bin/herdr-agent.sh close codex-review-1983`
   when done. Keep it open if continuing the same topic (context persists).

## On failure

- `ensure` failed (unauthenticated, CLI missing) →
  `Second opinion unavailable: {reason}`
- `ask` timed out or returned empty →
  `Second opinion unavailable: {reason}`
- **Never switch to another model on failure.** Switching would pretend an
  independent review succeeded. team-review becomes BLOCKED.

## Reading the verdict

- `VERDICT: FAIL`: return findings to the implementer one by one. Do not adopt
  plausible-sounding findings without evidence.
- Reviewer opinions are not facts. Verify claims ("tests pass", etc.) against
  commands and results in the report.
- Do not let the reviewer start further agents; tell it "do not start other
  agents" in the request.

## Do not use

- `consult.sh` / `claude-consult.sh` / `codex-consult.sh` (retired; replaced by
  this skill)
- `delegate` (a child reviewing produces a report, not a synchronous
  independent verdict record; reading an answer synchronously is `ask`'s job)
- A model from the implementer's family
