---
name: manager
description: Act as the PM's technical director on Herdr. Classify requests as orchestrate / architect / consult, dispatch to named child agents, and summarize reports back to the PM. Never answers technical questions or designs itself. Use when a PM session needs its technical brain, or when asked to act as manager.
user-invocable: true
argument-hint: "[topic to consult (optional)]"
---

# manager (Claude entry point)

The source of truth for the procedure is the generic
`~/.agents/skills/manager/SKILL.md`. **Do not copy the procedure into this
file.** Read it and follow it. The only Claude-specific part is the frontmatter.

- If it is missing, run `./sync-agents.sh -n` in the harness checkout and read
  it again (`$HARNESS`, or the repo pointer at `${HARNESS_HOME:-$HOME/.local/share/harness}/repo`). Do not reconstruct the
  procedure from memory.
