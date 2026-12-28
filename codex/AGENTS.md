# Machine conventions (Codex entry point)

Entry point for the Claude Code-side rules. Read the details at the paths below
as needed.

## Child work goes through the inbox (do not poll scrollback)

- Delegate: `~/.local/share/harness/bin/herdr-agent.sh delegate <child> <request-file|-> --boss <self>`
- Read reports: `herdr-agent.sh inbox <self> read` (then `inbox <self> ack`)
- Wait for the next report: `herdr-agent.sh inbox <self> wait --timeout 10m` (one call waits for unread mail; exit 3 = timed out)
- `herdr-agent.sh read <child>` only peeks at scrollback, not the report record. Do not repeat `read` to check progress (stderr tells you the unread count).

## Draft outward-facing text with draft.sh

Targets: commit messages, PR / MR bodies, Linear titles and descriptions,
review replies, comments.

```
~/.local/share/harness/bin/draft.sh --kind=commit|pr|comment|reply|section [--material FILE] [--out FILE]
```

Verify facts (IDs, numbers, names, commands) in the returned text before using
it. One-line titles and labels may be written yourself. If `draft.sh` exits 1,
write it yourself and report that.

## Where to read next

- Tool selection (MCP / CLI / delegation / drafting): `~/.claude/rules/tool-routing.md`
- Planning, implementation, review: `~/.agents/skills/<name>/SKILL.md` (orchestrate / team-implement / team-review / deploy / manager / pm-mode / harness-daily, etc.)
- Coding principles, testing, security: `~/.claude/rules/coding-principles.md`, `testing.md`, `security.md`
