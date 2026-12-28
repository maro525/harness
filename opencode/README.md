# OpenCode Config (Port of Claude Code Workflow)

A port of the Claude Code `orchestrate + 4 subcommands` flow for the OpenCode
CLI.

## Layout

```
opencode/
├── AGENTS.md            # global instructions for OpenCode
├── opencode.jsonc       # main config (model / permission / MCP)
├── agents/              # phase subagent definitions
│   ├── startproject.md
│   ├── team-implement.md
│   ├── team-review.md
│   └── deploy.md
└── commands/            # slash command wrappers
    ├── orchestrate.md   # main orchestrator (driven via @agent)
    ├── startproject.md  # → agents/startproject.md
    ├── team-implement.md
    ├── team-review.md
    └── deploy.md
```

## Deployment

### Global (all projects)

```bash
mkdir -p ~/.config/opencode/{agents,commands}
cp AGENTS.md           ~/.config/opencode/
cp opencode.jsonc      ~/.config/opencode/
cp agents/*.md         ~/.config/opencode/agents/
cp commands/*.md       ~/.config/opencode/commands/
```

Or use `./sync-opencode.sh -n` to copy only the files harness owns.

### Per-project

Place under `.opencode/` at the repository root:

```bash
mkdir -p .opencode/{agents,commands}
cp -r opencode/agents/*.md    .opencode/agents/
cp -r opencode/commands/*.md  .opencode/commands/
```

## Portability Notes

Where the OpenCode port differs from Claude Code:

| Feature | Claude Code | OpenCode version |
|---|---|---|
| Skill chaining | Calls another skill via `Skill` tool | Has a `skill` tool, but phase chaining still uses `@agent-name` mention / `task` |
| `context: fork` / `allowed-tools` | Native | Approximated with `mode: subagent` + `subtask: true` / `permission` |
| UserPromptSubmit hook (`agent-router.py`) | Yes | **No** (automatic skill suggestion is unavailable) |
| `AskUserQuestion` / `TodoWrite` | Yes | `question` / `todowrite` (whether `question` reaches the user from a subagent is unverified) |
| `WebFetch` | Yes | `webfetch`; fall back to `firecrawl_scrape` |
| `Agent` tool | Yes; waits on completion notifications | `task` / `@agent` mention; synchronous, so no notifications/timeout |
| Linear MCP | `mcp__linear-server__*` | Same MCP server |
| TASK_FILE / Linear writer | Commands return OUTPUT; orchestrator writes | Each phase agent writes its section and Linear comments; `status` / `tier` / `#### follow-up {n}` are orchestrator-only |
| Browser checks | Unspecified | Unspecified |
| Design skills (`/simplify`, etc.) | Yes | Not ported |
| Second opinion (team-review) / design consultation (startproject) | `external-review` (one session from another model family via `herdr-agent.sh ensure`, `ask --answer-file`; no chain) | `task` subagent (separate context); report unavailable when it fails |
| Follow-up mode (changes to existing PR) | `/orchestrate` STEP 3F, `/deploy` ad-hoc guard | Same structure ported (`commands/orchestrate.md`, `agents/deploy.md`, `AGENTS.md` GIT RULES) |
| PR / MR issue linking (`--issue`, related section, title ID, branch) | `/orchestrate` writes `issue:` in Meta; `/deploy` writes the body; Linear `links` in STEP 6b | Same rules; `links` attachment in deploy agent 4-1b |
| Shared rules (tier thresholds, Git rules) | `~/.claude/rules/*.md` | Consolidated in `AGENTS.md` |
| Question relay (Linear) | No API key; posts via Linear MCP `save_comment` with a marker and polls with a background `sleep` timer | `~/.local/share/harness/bin/linear-ask.sh` (needs a Linear API key) posts with `--post-only`, then waits in the foreground re-arming `--timeout 540` |

## External model usage

Research uses **gemini (`external-ask.sh --to agy`; gemini runs through the
Antigravity CLI `agy`) first**, falling back to `firecrawl` for sources.
Design consultations and second opinions use `external-review` with one named
model from another family (no automatic chain). Details:
`../claude/rules/tool-routing.md`.

### v1 vs v2 CLI differences

| Item | v1 (`opencode`) | v2 (`opencode2`) |
|---|---|---|
| Approval | `--dangerously-skip-permissions` | `--auto` |
| Model | `-m provider/model` | `-m provider/model#variant` |
| Server | Implicit local server | Background service by default; `--standalone` for dedicated server, `--server <url>` to connect |
| Log level | `--log-level ERROR` | `--log-level error` (lowercase; `all`/`none`, etc.) |
| Log output | One file per session in `~/.local/share/opencode/log/` | Appends to `opencode.log` in the same directory |
| Subcommands | Limited | `models` / `auth` / `service` / `session` / `serve` / `debug` / `plugin` / `mcp` |
| Config keys | `permission: "allow"` / `mcp` directly | Normalized to `permissions[]` / `mcp.servers` (v1 still read) |

Config / data / DB / log paths are shared between v1 and v2 (`opencode2 debug
paths`). Use **v2 (`opencode2`)** when available.

### ollama-cloud provider registration

In `~/.config/opencode/opencode.jsonc`:

```jsonc
{
  "provider": {
    "ollama-cloud": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Ollama Cloud",
      "options": {
        "baseURL": "https://ollama.com/v1",
        "apiKey": "{env:OLLAMA_API_KEY}"
      },
      "models": {
        "deepseek-v4.1-flash": { "name": "deepseek-v4.1-flash" }
      }
    }
  }
}
```

- Export the key from your shell profile (`export OLLAMA_API_KEY=...`); do not
  write it into the OpenCode config.
- Connectivity check:
  `opencode run --agent plan -m ollama-cloud/deepseek-v4.1-flash "Reply with exactly: PONG" < /dev/null`

## Limitations

1. **No automatic routing**: OpenCode has no equivalent of Claude's
   `agent-router.py`; the user must invoke `/orchestrate` explicitly.
2. **No command-to-command calls**: orchestrate drives phases through
   subagent `@` mentions.
3. **`context: fork` cannot be matched exactly**: `subtask: true` approximates
   it.
4. **Claude-only features not ported**: completion-notification waiting, the
   `pgrep` prohibition, `timeout -k 1m 20m` and exit 124 / 137, the `opencode
   run` gotcha list (not applicable since `task` is synchronous), `agent: Plan`,
   `model: opus / best / haiku` (fixed in agent frontmatter), `context: fork`
   and `allowed-tools`.
5. **`question` reachability is unverified**: whether a subagent can ask the
   user via `question` has not been verified; fall back to returning questions
   for re-run.

## Testing

```bash
opencode

# Inside the TUI
/orchestrate PROJ-573 implement the feature
/orchestrate PROJ-573 implement the feature --issue=closes:#12,#34
/startproject add a new feature
/team-review review this

# Follow-up mode (changes to an existing PR / MR)
/orchestrate fix the type errors from review --task-file=~/.local/share/harness/tasks/{repo}/task-PROJ-573-coupon.md
/orchestrate PROJ-573 also add coupon expiry checks
```

## References

- Original Claude Code version: `../claude/commands/`
- OpenCode docs: https://opencode.ai/docs/
