# Tool Routing Rules

**Defines which operations go to which tool or agent.**

External research starts with **gemini first** (gemini runs via `agy`, the
Antigravity CLI; do not use pi's gemini). Pull internet primary sources with
firecrawl / WebFetch (pi: web fetch) only when needed. Design consultations and
second opinions go to `external-review` (one Herdr session from another model
family, one named target, no chain). Whether to use them at all is decided by
tier (`$HOME/.claude/rules/adaptive-execution.md`, "External Research" /
"OpenCode Design Consultation"). This file defines the destination once the
decision is to use them.

**One-shot work runs directly in the main session, not in a subagent.** This
includes research, OpenCode, Linear, docker/uv/ruff, and script writing.
Subagents are used only by `/orchestrate` workflows (startproject /
team-implement / team-review / deploy) and where their commands define it.

## Responding to the Skill Routing hook

`agent-router.py` (UserPromptSubmit hook) emits `[Skill Routing]` /
`[Agent Routing]` into additionalContext. Treat it as a soft suggestion.

- **Follow** when it matches the prompt's intent and does not contradict explicit
  user instructions. Say in one line that you are following it, then start
  (`[Skill Routing]`: Skill tool; `[Agent Routing]`: run the suggested firecrawl
  / OpenCode directly in the main session).
- **May ignore** when the user said something else, the task is too small for
  the suggested skill (XS, etc.), or it is a follow-up question inside an
  ongoing workflow.
- If a suggestion seems wrong, tell the user why and confirm.

## Routing Table

| Operation | Delegate To | Method |
|-----------|-------------|--------|
| External research | **gemini first + firecrawl only if needed** | Ask gemini, fetch primary sources only when required |
| Article (1 URL) | **WebFetch** | Use firecrawl (`firecrawl_scrape`) for unreadable pages |
| PDF (URL) / multiple pages | **firecrawl MCP** | `firecrawl_parse` / `firecrawl_scrape` |
| Audio / video | **Unsupported** | No delegate; ask the user how to handle it |
| Library research | **gemini first + firecrawl only if needed** | `external-ask.sh --to agy` for implementation know-how; `firecrawl_search` only for primary sources |
| Design decisions | **external-review (one named model from another family)** | `~/.agents/skills/external-review/SKILL.md` |
| Git (writes) | **`/deploy` skill** | Ad-hoc Git mode. Reads may be run directly by Claude |
| Follow-up changes to a PR created by `/orchestrate` | **`/orchestrate` follow-up mode** | `/orchestrate "{change} --task-file={TASK_FILE}"`. Do not edit and push ad hoc |
| docker / ruff / uv | **Direct** | Run in Bash (`run_in_background: true` for long commands) |
| Linear MCP | **Direct** | Call Linear MCP tools directly |
| Work that requires MCP | **grok** | `--kind grok` / `--runner grok`. codex and agy have few or no MCP servers |
| GitHub operations | **`gh` CLI** | Do not use GitHub MCP (unstable) |

## Work requiring MCP goes to grok

**Hand work that cannot finish without MCP server tools to grok.** codex and
agy have few or no usable MCP tools. grok can call MCP tools inside a session.

- Measured (2026-12-23): `agy` had empty `mcpServers`, `codex` had 6 configured
  but only a few usable, and `grok mcp list` showed 0 entries yet **MCP tools
  were callable once a chat opened** (`grok mcp list` only lists extra configured
  servers and is not a reachability check).
- Targets: Linear issue/comment operations, Notion page operations, browser
  automation (playwright), cua-style GUI operations.
- Not targets: implementation / review / research without MCP (use claude / pi
  / codex as usual).

| Where | Invocation |
|---|---|
| orchestrate phase | `phase-run.sh --phase=<phase> --runner=grok[:<model>][@level]`. When orchestrate determines a phase needs MCP, route that phase to grok (or extract just the MCP-requiring part into a grok child and collect the result) |
| manager child | `herdr-agent.sh worker <work>-<purpose> --kind grok --repo <repo>` (`--work consult` for read-only) |
| One-shot consultation / research | `herdr-agent.sh ensure grok-tools --kind grok --repo "$PWD"` → `ask --answer-file` |

```bash
# Run a phase with grok (MCP needed; fallback must also have MCP)
~/.local/share/harness/bin/phase-run.sh --phase=team-implement --task-file="$TASK_FILE" \
  --runner=grok:grok-4.7 --fallback=claude:opus

# Start a grok child
herdr-agent.sh worker consult-linear-export --kind grok --work consult --repo <repo>
```

- Check models with `grok models` (default `grok-4.7`). Record the stderr
  `MODEL=` from `delegate` / `ensure`; when omitted write
  `AI: grok default`.
- **Watch the fallback.** The default `phase-run.sh` chain
  (`claude:sonnet, pi:...`) includes CLIs without MCP. When MCP is needed,
  build `--fallback=` only from MCP-capable CLIs (an empty `--fallback=` falls
  back to the conf default).
- `@level` maps to `--reasoning-effort`: grok accepts only `low` / `medium` /
  `high` / `xhigh`; `@minimal` becomes `low` and `@max` becomes `xhigh`
  (`phase-run.sh` handles this).
- **If grok fails, never silently fall back to a non-MCP CLI.** On login
  expiry, quota, or MCP failure, report the reason to the human (otherwise the
  fallback CLI guesses without calling tools).
- Tell the child in the request that it may use MCP; otherwise it may try to
  reproduce the call by hand.

## External agents run only inside Herdr

**Every session that does work must be created through Herdr.**

| Goal | Use | Avoid |
|---|---|---|
| Consult another agent | `external-review` (one other-family Herdr session) / drafts with `external-ask.sh --to agy` | Starting `claude`/`codex` via `tmux new-session` |
| Prepare a PM's manager (one per session; name/location script-owned) | `herdr-agent.sh manager` | Constructing `ensure manager-<repo>` yourself |
| Split a manager's scope into child managers | `herdr-agent.sh manager --parent <self> --label <purpose>` + `delegate` | Constructing `ensure manager-<purpose>` yourself (no `parent` record; reports/cleanup break) |
| Dispatch work to children | `herdr-agent.sh ensure` + `delegate` | `tmux` / `screen` / `nohup` / `claude --bg` |
| Start a work child inside the target repo | `herdr-agent.sh worker <name> --kind K --repo <repo>` (checkout if free, else worktree) | Choosing `ensure --topology tab` yourself |
| Run in parallel (managers only; PMs ask a manager) | `orchestrate-parallel.sh` (separate worktrees) | Laying out terminals by hand |
| Run a phase | `phase-run.sh` (creates no tab) | Lining up `claude -p` by hand |

Names, state, reports (inbox), and cleanup (`close` / `reap` /
`herdr-cleanup.sh`) are **unified in Herdr's records**. Sessions started with
tmux etc. leave no record and escape cleanup.

- If Herdr is unavailable, **stop and confirm** (never silently fall back to
  tmux). One-shot drafting may use `external-ask.sh --to agy` (calls `agy -p`
  internally).
- Do not use `tmux` except for Claude status display hooks.

## External Research: gemini first, primary sources only when needed

Research starts by asking **gemini**. gemini returns implementation know-how
(design tips, pitfalls, comparisons). **Only when internet primary sources are
needed** do you fetch sources yourself.

| Kind | Responsible | Condition |
|------|-------------|-----------|
| **Implementation know-how** | **gemini** (`external-ask.sh --to agy`) | Always first |
| **Primary sources** | **Yourself** (firecrawl MCP / `WebFetch` / `curl`; pi: web fetch) | When source URLs are needed / checking latest releases, official specs / verifying gemini's answer |

When they disagree, **primary sources win**; record the disagreement and the
choice in the artifact (`/startproject`: OUTPUT `DESIGN`).

### Research invocation

Ask gemini first (no material required yet):

```bash
~/.local/share/harness/bin/external-ask.sh --to agy - <<'EOF'
{research question}
EOF
```

Fetch primary sources only when internet information is needed:

- **Claude Code / Cursor**: `firecrawl` MCP (`firecrawl_search` /
  `firecrawl_scrape`); fall back to `WebFetch` or `curl`.
- **pi**: `web_fetch` / `web_search` tools.
- You may ask gemini again with the fetched material attached (gemini is
  synchronous).
- `agy` in print mode **has tools** (no flag equivalent to `pi -p --no-tools`;
  it can touch the working directory and run commands). `external-ask.sh` runs
  it in a temporary directory so stray writes do not land in the caller's
  repository. Do not ask it to edit files.
- Without `-m`, the model follows `agy`'s default
  (`~/.gemini/antigravity-cli/settings.json` `model`). Pin only when necessary
  (`-m <id from agy models>`). **IDs change**: during 2026-12-01,
  `gemini-3.8-flash-*` disappeared and pinned calls broke. Verify with
  `agy models` before pinning.
- **If gemini fails with 429 / auth error / empty output, do not switch to
  another model.** Write the reason and continue with your own knowledge
  (`External research unavailable: {reason}`).
- Record in `AI:` which one was used (e.g. `AI: agy/<AI_MODEL>`, `agy/default`
  without `-m`; `+ claude/opus (firecrawl)` if primary sources were fetched).

### external-review (independent review / design consultation)

Design consultations (startproject) and second opinions (team-review) follow
`~/.agents/skills/external-review/SKILL.md`: **name one model from another
family and ask once**. No model chain. One read-only Herdr session, received
synchronously via `ask --answer-file`.

```bash
# Session (codex example; pick a family different from the implementer)
~/.local/share/harness/bin/herdr-agent.sh ensure codex-review-{purpose} --kind codex \
  --repo "$PWD" -- -s read-only -a never -m gpt-6-sol

# Consultation / second opinion
~/.local/share/harness/bin/herdr-agent.sh ask codex-review-{purpose} /tmp/question.md \
  --answer-file /tmp/question.answer.md --timeout 20m
```

- Pick a target from a **different family than the CLI running the phase
  (`--label`)**. If unknown, use `codex`.
- Do not take CLI answers at face value; verify evidence yourself before
  adopting.
- One attempt only. On failure (unauthenticated / quota / timeout / empty),
  **do not switch models**. Write `Design consultation unavailable: {reason}` /
  `Second opinion unavailable: {reason}` and skip the phase or proceed with your own
  judgment.
- Write `ensure` stderr `MODEL=` into `AI:` as `<kind>/<model>` (capture before
  `ask`).
- Even in a manager-mediated conversation, do not have the manager answer a
  design consultation itself; the manager delegates to an `architect` child and
  relays its design memo.
- Without Herdr, use `external-ask.sh` (one-shot, no session).

### Scope

Latest library/framework specs and official docs / release notes and
changelogs / deprecations / known bugs, vulnerabilities, workarounds /
implementation examples, benchmarks, comparisons.

### Tools (firecrawl family)

| Tool | Purpose |
|------|---------|
| `firecrawl_search` | Web search (with body extraction); prefer this first |
| `firecrawl_scrape` | Fetch a known URL as Markdown |
| `firecrawl_map` | List URLs within a site (docs exploration) |
| `firecrawl_extract` | Extract structured data across pages |
| `firecrawl_parse` | Parse URL documents such as PDFs |

### Do not scrape in quick succession (free tier: 15 req/min)

firecrawl's free tier is **15 req/min**. Firing without waiting returns 429,
and during the body's `retry after 37s` nothing succeeds. On 2026-11-25, 90
scrapes in one day failed with 429 because they were fired back-to-back.

- Wait **4 seconds** between consecutive fetches. Sitemaps and static HTML can
  use `curl`.
- When 429 arrives, **wait exactly the delay in the body/header** then retry
  once. Never fire again immediately.
- For 3+ fetches or batches, use `~/.local/share/harness/bin/firecrawl.sh` instead of
  MCP; it enforces spacing, 429 waits, and a 6h cache.

```bash
~/.local/share/harness/bin/firecrawl.sh scrape "https://docs.example.com/api"    # markdown to stdout
~/.local/share/harness/bin/firecrawl.sh scrape "https://docs.example.com/api" --json
~/.local/share/harness/bin/firecrawl.sh batch /tmp/urls.txt --out /tmp/sources   # one by one, spaced
```

- Two consecutive 429s: do not keep chasing that URL. Continue with `curl` /
  gemini (`external-ask.sh --to agy`) / your own knowledge and leave
  `External research unavailable: {reason}`.
- API key: `$FIRECRAWL_API_KEY` (same as MCP). `/v1/scrape` is deprecated
  (shut down 2026-12-10); use `/v2/scrape` for direct REST calls.

### Where research notes go

**Store research outside the repository at
`~/.local/share/harness/tasks/{repo}/research/`.** Same bucket as TASK_FILEs
(`{repo}/task-*.md`), so switching worktrees keeps everything in one place and
off git.

- `{repo}` is printed by `~/.local/share/harness/bin/task-file.sh dir` (derived from
  `basename $(git rev-parse --git-common-dir)` minus `.git`; same bucket even
  in worktrees). The script creates the bucket but not `research/`; run
  `mkdir -p` first.
- Use descriptive names: `{topic}-gemini.md` (implementation know-how) /
  `{topic}-sources.md` (primary sources).
- `.claude/docs/research/` is the legacy location (removed from git on
  2026-11-10); do not write new files there.

### How to Route

Run in the main session, not a subagent.

1. **Ask gemini first**: run `~/.local/share/harness/bin/external-ask.sh --to agy -` in
   Bash and save the output to
   `~/.local/share/harness/tasks/{repo}/research/{topic}-gemini.md` (record
   stderr `AI_MODEL` as `AI:`).
2. **Only when internet primary sources are needed**: `firecrawl_search` →
   `firecrawl_scrape` official docs/release notes (pi: web fetch). Keep a
   source URL per claim in `{topic}-sources.md`.
3. If both exist, reconcile them (primary sources win on disagreement). If
   gemini fails, proceed with primary sources and record the reason.

### Triggers

| User Input | Action |
|------------|--------|
| "Investigate", "research", "what's the latest version", "how to use X" | gemini first, then firecrawl if needed |
| "Check the official docs", "verify the spec" | firecrawl primary (gemini optional) |
| "Any known bugs?", "check vulnerabilities" | gemini + primary sources |

For "current facts" such as version numbers, firecrawl results are authoritative.

## Git Operations

**Writes go through `/deploy` (ad-hoc Git mode); reads may run directly.**

| Kind | Commands | Executor |
|------|----------|----------|
| **Write** | `add`, `commit`, `push`, `pull`, `merge`, `rebase`, `cherry-pick`, `tag` (create), `stash` (push/pop/apply), `reset`, `revert`, `branch` (create), `checkout`, `switch` | `/deploy` |
| **Read** | `status`, `log`, `diff`, `show`, `blame`, `branch` (list), `fetch`, `stash list/show`, `rev-parse`, `config --get` | Claude directly |

Inside `/team-implement` `/team-review` `/deploy` forks, writes may also run
directly.

### Follow-up changes to a PR created by /orchestrate

**Any code change to a branch where `/orchestrate` opened a PR/MR must go
through `/orchestrate` follow-up mode (STEP 3F) and pass team-implement →
team-review → deploy.**

- Criterion: the target branch matches `## Meta` `branch:` in a TASK_FILE
  (`~/.local/share/harness/tasks/{repo}/task-*.md`, found with
  `~/.local/share/harness/bin/task-file.sh find`) and its `## deploy` contains a PR/MR
  URL.
- Forbidden: the orchestrator or main session editing files directly and
  committing/pushing via `/deploy` ad-hoc mode; unreviewed changes end up in the
  PR.
- Invocation: `/orchestrate "{change} --task-file={TASK_FILE}"` (or
  `/orchestrate "{LINEAR_ID} {change}"`).
- `/deploy` ad-hoc mode detects such a branch, refuses, and suggests follow-up
  mode.
- Exceptions (no follow-up mode): non-code operations — editing PR/MR body or
  title, labels, reviewers, read-only git, deleting merged branches. If the
  user explicitly accepts an ad-hoc run, run it but report that it skipped
  review.

### Protected branches

- **Never commit or push directly to `release` / `staging` / `main` (including
  `master`) without explicit user permission.** All changes go through a PR/MR.
- If a write on a protected branch is needed, create a feature branch first
  (including for XS).

### Hosting CLI

Determine from the `origin` remote URL: GitLab (including self-hosted) uses
`glab`, GitHub uses `gh`. Do not use GitHub MCP (unstable).

## Record who did the work

When delegating to children or external models, **write the AI used into
reports, PR bodies, and the TASK_FILE `AI:` line** (never guess; take from
these three sources).

| Delegated to | Source |
|---|---|
| Phase (`phase-run.sh`) | One line from `~/.local/share/harness/bin/task-file.sh ai show --task-file={TASK_FILE}` (e.g. `startproject=claude/opus / team-implement=pi/...`). `phase-run.sh` appends to `{TASK_FILE}.ai.log` on each success |
| consult / draft (gemini, claude, codex) | stderr `AI_MODEL=` (`draft.sh` also prints `Draft: agy/<model>`) |
| Herdr child (`herdr-agent.sh`) | stderr `MODEL=` from `delegate` / `ensure`, and the child report's `AI:` |

- Report format:
  `AI: startproject=claude/opus / team-implement=pi/... / team-review=codex/gpt-6-sol`
- If unavailable, write `AI: (unknown)` (never leave blank or guess).
- Readers care which model did which task and at what cost; the child tab name
  alone is not enough.

## Drafting outward-facing text (`draft.sh`)

**Draft outward-facing text with `draft.sh` (gemini).** Targets:

- Linear issue bodies/descriptions and comments (3+ lines)
- Notion / GitHub / GitLab: PR/MR bodies, review replies
- Commit messages (only when the **body** is 3+ lines; write subject-only
  yourself)
- TASK_FILE sections such as `## deploy`

```bash
~/.local/share/harness/bin/draft.sh --kind=pr --material /tmp/notes.md > /tmp/draft.md
~/.local/share/harness/bin/draft.sh --kind=comment < /tmp/notes.md   # body on stdout
```

- kind: `pr` / `comment` / `commit` / `section` / `reply`. stdout is the body;
  stderr has `ANSWER_FILE=` and `Draft: agy/<model>`.
- **Creation and posting are done by the main session.** Do not give MCP to the
  drafting model. Since `agy` can have tools, `draft.sh` runs it in a temp
  directory and you verify the returned text before use.
- Verify facts/numbers/names yourself.
- Add `Draft: agy/<model>` to the record (`AI:` / `### RESULT` / PR body).
- **Latency is 1-4 minutes** (66-232s measured). Write one-line summaries,
  labels, and boilerplate yourself.
- On failure, `draft.sh` exits 1; skip drafting and write it yourself.
- When not using it, leave a one-line reason (e.g. "subject only, wrote it
  myself").

## Linear MCP Operations

Call Linear MCP tools directly from the main session. Search for duplicates
before creating an issue. Draft text per the `draft.sh` section above.

## Operational Commands

Dependency management (`uv`), lint/format (`ruff`), Docker, environment setup,
file cleanup, shell scripts, changelog generation run directly in the main
session. For long output, filter with `tail` / `grep` or use
`run_in_background: true` and read only the needed parts of the log.

## Reading files (grep + offset; no cat/sed dumps)

**Locate with `grep -n` and read only the required range. Do not stream whole
files into context with `cat` / `sed`.**

- Use `grep -n {pattern} {file}` to find line numbers, then `read` with
  offset/limit (or `sed -n '{a},{b}p'`).
- Do not put whole-file `cat` / `sed` output into context.
- `cat` as a command argument (`glab mr create ... "$(cat body.md)"`) is fine.

## Working directory discipline

**Run commands from the given working directory (`phase-run.sh` `Working
directory`). Do not prefix a wrong-cwd failure with `cd <dir> &&` and retry.**

- Check cwd before running; run from the repository root where the phase was
  launched.
- On a cwd failure, use `git -C {repo}` or `cd {repo}` once, then continue (do
  not pay twice with `cd <dir> &&`).
