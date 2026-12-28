---
name: pm-start
description: >-
  Open a PM chat, name it, and start exactly one manager. Use when the user
  says to name the chat, start a manager, initialize, pm-start, or asks to
  open a named PM chat.
metadata:
  kind: pm
  writes: "none in the repo (starts one Herdr manager tab and renames the PM pane)"
disable-model-invocation: true
---

# pm-start

Give the chat the name the human chose and start one manager for that topic.
Do not implement anything. Follow [pm-mode](../pm-mode/SKILL.md) for subsequent
work.

## Name

Use the human's name verbatim as the chat name. If the host has a chat-rename
tool (Cursor's `rename-chat`, etc.), rename only this conversation; otherwise
just report the name back.

Herdr's `--label` accepts only lowercase letters, digits, and hyphens. If empty,
ask once. For labels longer than 19 characters, use a human-shortened form
(`--label` is not truncated; over 32 characters is an error). Never construct
`manager-` or `pm-` prefixes yourself.

## Manager

Stop if Herdr is unavailable. Do not create a substitute session.

```bash
~/.local/share/harness/bin/herdr-agent.sh manager --label <label>
```

Run once. stdout is the manager name; stderr `PM=` is this session's name,
`REPO=` is the manager's working directory (the shared `managers` worktree for
new starts), `STATE=` is `started` or `reused`.

- Inside a Herdr pane: rename the pane to `PM=` with
  `herdr agent rename "$HERDR_PANE_ID" <PM=>`.
- Outside a pane: pass `--boss <PM=>` to subsequent `ask` calls.
- If it fails to start, run `herdr-agent.sh manager --explain` and show
  `SESSION=` / `SOURCE=` / `ANCESTORS=` verbatim to the human. If still stuck,
  pass `--session <token>`.

Only when `STATE=started`, tell the manager on the first `ask`:
"Read `~/.agents/skills/manager/SKILL.md`. Your boss is `<PM=>`." Do nothing
extra when `STATE=reused`.

Reply to the human with one line: chat name, `PM=`, manager name, and whether
it was `started` or `reused`.
