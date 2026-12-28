---
name: harness-status
description: Read-only overview of the current harness state in the terminal — Herdr server/agents, session records, locks, task files, worktrees, unread inbox, and check results in one shot. Use when the user asks "what's the status", "harness status", "what's running", "anything piling up", or wants an overview before tidying up.
metadata:
  kind: status
  writes: "none (read-only; never creates buckets, acks inbox or closes sessions)"
---

# harness-status

Answer "how is harness doing right now?". Numbers come from
`~/.local/share/harness/bin/harness-status.py`. **Do not paste its output verbatim; read
it and explain what needs attention.**

## Procedure

```bash
~/.local/share/harness/bin/harness-status.py                  # counts per repo + action items
~/.local/share/harness/bin/harness-status.py --repo harness   # filter by repo (inbox is per boss, not filtered)
~/.local/share/harness/bin/harness-status.py --all            # show everything, not just action items
~/.local/share/harness/bin/harness-status.py --no-checks      # skip checks (faster)
```

## Reading the output

| Section | How to read |
|---|---|
| **Herdr** | `unavailable` only means the connection failed, not that Herdr stopped. Session records also become `unavailable` then |
| **Session records** | `gone` = record exists but no live Herdr entity. `live` is not listed individually by default |
| **Locks** | `expired` = lease not refreshed past its TTL. `*.lock.guard` (0-byte flock files) are not counted |
| **Task files** | One line: `status  title (content)  [repo]  ai=<CLI/model>`. Title comes from the TASK_FILE `# Task: ...` (fallback filename, truncated at 110 chars); `ai=` comes from the last `AI:` line (fallback `runner:` in Meta); omit each when absent. Listed individually: planning / implementing / reviewing / deploying and waiting gates (`waiting-gate1` / `waiting-gate2`); others show counts only |
| **Worktrees** | `orphan` = worktree without a record (clean / dirty noted). `in-use` is hidden by default |
| **Inbox** | Unread report count per boss. Never marks read |
| **Checks** | Distinguish pass / fail / skip / unavailable. Failure includes the first NG line |

## Cleanup is a different skill

status **only reads**. Never auto-close or delete `gone` / `expired` / `orphan`
/ unread items. Show them to the human; for cleanup suggest `herdr-cleanup`
(default report; `--apply` only after approval), and for unread reports
`herdr-agent.sh inbox <boss> read`.
