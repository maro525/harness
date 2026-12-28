# Agent-general phase skills

[Agent Skills](https://agentskills.io/specification) definitions that let
the four `/orchestrate` phases (startproject / team-implement / team-review /
deploy) run on **CLIs other than Claude** (pi / Cline / OpenCode / Codex /
Cursor). Claude commands (`../claude/commands/*.md`) return OUTPUT and the
orchestrator writes the TASK_FILE; these skills **write their own section of
the TASK_FILE**.

`orchestrate/` is the orchestrator itself (it can run a whole task from pi /
Cline / Codex). Phase launches go through `phase-run.sh`, which absorbs
CLI/model differences.

The main use is `/orchestrate` **single-phase mode** (STEP 3P in
`../claude/commands/orchestrate.md`): run one phase of an existing TASK_FILE
with another AI and append it as an alternative (`### option {k}`) or another
review round (`### round {m}`). Headings match Claude's normal mode; the model
that ran is recorded on the `AI:` line directly under the heading.

## Layout

```
agents/
├── README.md
└── skills/
    ├── startproject/SKILL.md    # plan: Brief / Design / Plan (with --label: ### option {k} + AI line)
    ├── team-implement/SKILL.md  # implementation: feature branch + TDD, ### round {m}, branch/base in Meta
    ├── team-review/SKILL.md     # review: Quality/Logic → Security → Ponytail, PASS/FAIL
    ├── manager/SKILL.md         # not a phase. PM's technical intermediary: classifies requests into orchestrate / architect / consult and delegates to named children, then reports to the PM (herdr-agent.sh worker --work / delegate / report / inbox)
    ├── external-review/SKILL.md # not a phase. Independent review / design consultation from another model family (one read-only Herdr session, ask --answer-file)
    ├── herdr-cleanup/SKILL.md   # not a phase. Reconcile recorded sessions, expired locks, orphan worktrees (report-only by default)
    ├── harness-daily/SKILL.md   # not a phase. Daily review (sessions, failures, role drift, delegation ratio, leftovers)
    ├── harness-status/SKILL.md  # not a phase. Read-only overview of harness state
    ├── pm-mode/SKILL.md         # not a phase. PM-only: does no hands-on work (not even reading code); delegates decisions and execution
    ├── pm-start/SKILL.md        # not a phase. PM entry point: name the chat and start one manager, returning PM= and the manager name
    ├── approval-watch/SKILL.md  # not a phase. 5-minute watch started by pm-mode in the same turn it hands work to a manager
    └── deploy/SKILL.md          # commit → push → PR/MR (gh / glab), #### PR / MR + AI line + link lines. Stays on the work branch (returning to base is the caller's job)
```

Installed to `~/.agents/skills/{name}/` by `./sync-agents.sh`. Cline reads
`~/.cline/skills/{name}` symlinked to `~/.agents/skills/{name}`. WSL Cursor
gets `~/.cursor/skills/{name}` symlinks for the same reason. `.serena/`
(created by Serena) is excluded from sync.

## Shared conventions

Phase SKILL.md files (all except external-review / manager / pm-mode / pm-start
/ approval-watch) follow the same conventions:

| Item | Convention |
|---|---|
| frontmatter | Only `name` (must match directory) / `description` / `metadata.phase` / `metadata.writes`. No CLI-specific keys. |
| arguments | `"{task description} --task-file={TASK_FILE} [--tier=XS\|S\|M\|L\|XL] [--linear-id={ID}] [--label={executor}]"`. `--tier` / `--linear-id` default from `## Meta`. |
| where to write | Only your own `##` section; nothing outside it. Never write `status:` in `## Meta` (only team-implement writes `branch:` / `base:`). Do not add `##` headings (kanban maps them to columns). |
| headings | Same as Claude normal mode. startproject: with `--label` → `### option {k}` + `#### Brief/Design/Plan`; without → overwrite `### Brief/Design/Plan`. team-implement / team-review: `### round {m}`. deploy: `#### PR / MR` (follow-up: `#### additional push (...)`)`. Never put the executor or timestamp in a heading. |
| AI line | With `--label`, write `AI: {label} ({YYYY-MM-DD HH:MM})` immediately under the heading (no blank line; deploy uses `AI: {label}` since it has a separate date line). Omit when no label. Distinguishes multiple runs under the same heading. Do not add runner explanations in the section body. |
| interaction | When questions cannot be asked, assume and proceed, recording `Assumptions (estimated)` in the section. Gate 1 is skipped in candidate mode / non-interactive (`gate1: needs confirmation`). |
| external tools | Subagents, web search, and Linear are "use if available, otherwise do it yourself and say so". Phases only **return `linear:`**; never modify Linear status/description (orchestrator does). |
| reading | Locate with `grep -n` and read only needed ranges. Whole-file dumps via `cat` / `sed` are forbidden (`cat` as a command argument is allowed). |
| cwd / context | Run commands from the specified working directory; never prefix `cd <dir> &&` to retry a wrong-cwd failure (use `git -C {repo}` or `cd {repo}` once). Keep phase output within the default window (do not widen it). Split by module when reading would exceed the window (roughly >20 files or >100k tokens). |
| final message | `### RESULT` (phase / task_file / written / section / linear / phase-specific lines) + `### SECTION` (verbatim copy of what was written). The orchestrator writes it when the phase could not. |

Claude-only features (`context: fork`, `agent:`, `allowed-tools`, `model:`,
AskUserQuestion, Agent tool, hooks, `$HOME/.claude/rules`) are not used. Shared
rules (tier semantics, security perspectives, protected branches) are embedded
in each SKILL.md.

## Where each CLI looks for skills

| CLI | Search paths (primary sources) |
|---|---|
| pi | `~/.agents/skills/`, `.agents/skills/` (cwd up to repo root). **First match wins** (`~/.pi/agent/skills` comes first) — [docs/skills.md](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md) |
| cline | Project `.cline/skills/`, `.clinerules/skills/`, `.claude/skills/`. Global `~/.cline/skills/` — [Skills](https://docs.cline.bot/customization/skills) |
| opencode | `.opencode/skills`, `~/.config/opencode/skills`, `.claude/skills`, `~/.claude/skills`, `.agents/skills`, `~/.agents/skills` — [Agent Skills](https://opencode.ai/docs/skills/) |
| codex | `$CWD/.agents/skills`, `$CWD/../.agents/skills`, `$REPO_ROOT/.agents/skills`, `$HOME/.agents/skills`, `/etc/codex/skills` — [Build skills](https://developers.openai.com/codex/skills) |
| cursor | `.agents/skills`, `.cursor/skills` (project), `~/.agents/skills`, `~/.cursor/skills` (user). Also reads `.claude/skills` / `.codex/skills` — [Agent Skills](https://cursor.com/docs/skills) |

Cursor reads `~/.agents/skills` directly, so no symlink is needed (CLI 2026.11
/ Cursor 2.4+). Headless `cursor-agent -p` reportedly does not read skills; in
that case pass `Read ~/.agents/skills/{name}/SKILL.md and follow it` explicitly.

Single-phase mode passes `Read {abs path}/SKILL.md and follow it` explicitly to
absorb discovery differences (see "External CLI phase execution" below).

## When to use which tool

Two boundaries only: **wait for an answer (synchronous) = ask or
external-review**; **dispatch without waiting (asynchronous) = delegate**.
Even a manager session prefers synchronous tools for consultations.

| Goal | Use | Avoid |
|---|---|---|
| Delegate design/research to a manager | `herdr-agent.sh worker <work>-<purpose> --work=architect｜consult` + `delegate` | Answering yourself as manager |
| Fresh model-family review (one sync round) | `external-review` (one Herdr session + `ask --answer-file`) | `delegate` |
| Implement on the same branch and receive the result | `herdr-agent.sh worker` + `delegate` | Treating it as a sync consultation |
| Implement on another branch/worktree in parallel | `ensure --topology worktree --branch feature/<name>` + `delegate` | Treating it as a sync consultation |
| Run the four phases | `phase-run.sh` (via orchestrate) | Calling `delegate` / `ask` directly |
| Act as PM (no hands-on work) | `pm-mode` routing (`ask` a manager) | Reading/editing code or running tests yourself |
| Prepare a PM's manager (one per session; script picks name/location) | `herdr-agent.sh manager` (shared `managers` worktree) | Constructing `ensure manager-<repo>` yourself |
| Only name the chat and start one manager | `pm-start` | Walking through all of `pm-mode` |
| Watch work handed to a manager | `approval-watch` (every 5 minutes) | Polling every pane yourself |
| Start a work child inside the target repository | `herdr-agent.sh worker <name> --kind K --repo <repo>` | Picking `ensure --topology tab` yourself |
| Start any session | **Through Herdr** (`herdr-agent.sh ensure`, external-review, orchestrate-parallel.sh) | `tmux` / `screen` / `nohup` / `claude --bg` |
| External research | Yourself (firecrawl / `curl`) + gemini (`external-ask.sh --to agy`) | Delegating all research to another model |
| Writing/polishing to gemini | `herdr-agent.sh ensure --kind agy --preset writing` (video: `--preset video`) | Using the default pi model for prose |
| Drafting (commit msg / Linear or Notion text / PR body / TASK_FILE section) | `draft.sh --kind=pr｜comment｜commit｜section｜reply` | Letting the model write/publish (use MCP-capable caller) |

- gemini runs through **`agy` (Antigravity CLI)**. One-shot questions use
  `external-ask.sh --to agy`; session-based writing uses `--kind agy --preset
  writing`. Model defaults to agy's default (`agy models`; ids change).
- pi's default in this repo is an ollama-cloud model; you can configure a
  writing preset, but gemini's default is agy.
- `--preset` is for `--kind agy` (gemini) and `--kind pi` only.
- `delegate` does not wait and does not look at the child's screen; evidence is
  the inbox report. To watch the process, use `ask` or `external-review`.
- Delegated and consulted sessions persist until closed. Close at the end with
  `herdr-agent.sh close {name}` / `reap`.

## External CLI phase execution

How single-phase mode (`../claude/commands/orchestrate.md` STEP 3P) invokes an
external CLI for one phase. Target CLIs: **pi / cline / opencode / codex**
(Claude's other models are out of scope: `context: fork` commands take
frontmatter `model`, not `--model`). Definitions are read from
`~/.agents/skills/{phase}/SKILL.md` (installed by `../sync-agents.sh`).

**This section is the single definition of CLI flags, permissions, final
message extraction, and common rules.** Execution is centralized in
`scripts/phase-run.sh` (installed by `sync-claude.sh`), whose commands
match the table below.

### How orchestrate finds this section

This README is not synced into `~/.claude`. Orchestrate STEP 3P locates the
harness checkout in this order and reads this section from
`{HARNESS}/agents/README.md`:

1. `$HARNESS/agents/README.md` if `HARNESS` is set;
2. the repo pointer written by `sync-claude.sh`
   (`${HARNESS_HOME:-$HOME/.local/share/harness}/repo`);
3. otherwise stop and ask the user for the harness path.

Set `HARNESS` if you cloned elsewhere.

### Launch table

**All phases run with the same options (not read-only).** `{prompt}` is the
prompt file content, `{repo}` is the target repository's absolute path, and
`{last}` is `.last.md` next to `{log_file}`.

| ai | Launch (all phases) | Model (`--ai={ai}:{model}`) |
|---|---|---|
| `pi` | `pi -p --no-session "{prompt}"` | `--model {model}` (`provider/id` allowed) |
| `cline` | `cline --json --auto-approve true -t 1800 "{prompt}"` | `-m {model}` (add `-P {provider}` to change provider) |
| `opencode` | `opencode run --agent build --dangerously-skip-permissions "{prompt}"` | `-m {provider/model}` |
| `opencode2` | `opencode2 run --standalone --agent build --auto "{prompt}"` | `-m {provider/model}#{variant}` |
| `claude` | `claude -p --model {model} --permission-mode auto "--allowedTools={tools}" "{prompt}"` | `--model {model}` |
| `codex` | `codex exec -s workspace-write -c 'sandbox_workspace_write.writable_roots=[<roots>]' -o {last} "{prompt}"`; `<roots>` are the deduplicated absolute paths from `git -C {repo} rev-parse --path-format=absolute --git-dir --git-common-dir`; deploy adds `-c 'sandbox_workspace_write.network_access=true'` | `-m {model}` |

- Pass model names **verbatim**; the user picks names each CLI accepts.
- **Pass claude's `--allowedTools` with `=`** (`--allowedTools=Read,Write,...`);
  a space-separated list swallows the prompt.
- **claude uses `--permission-mode auto`** so it does not stop on approval
  dialogs. Do not use `--dangerously-skip-permissions`.
- **Do not use `-s danger-full-access` with codex.** `workspace-write` makes
  `.git` read-only inside writable roots, breaking `git checkout -b` / `commit`;
  add the git dirs to `writable_roots` instead (normal checkout: one path
  `{repo}/.git`; worktree: both `--git-dir` and `--git-common-dir`). Fall back
  to `{repo}/.git` if rev-parse fails. Re-verify config key names after codex
  upgrades (`codex exec --help` and the config reference).
- codex final message comes from `-o {last}`; stdout mixes event logs.
- If `which -a codex` finds multiple binaries (e.g. Windows npm codex first in
  WSL), check `codex --version` for the PATH head before use.
- cline `--json` is a one-object-per-line stream; the final message is `text`
  of the `"type":"run_result"` line.
- Every phase lets the CLI write the TASK_FILE directly (`written: yes`). Only
  when writing failed (`written: no`) does orchestrate write from
  `### SECTION` (STEP 3P P4). For startproject / team-review, compare work
  tree / HEAD / refs / stash before and after and report changes outside the
  TASK_FILE (P5).
- Update old codex versions before use (`npm i -g @openai/codex@latest`);
  outdated builds can fail every model.
- opencode quota (429) looks like empty output; check
  `~/.local/share/opencode/log/` for 429 first and re-run with `--ai=pi:{model}`.
- **v1 vs v2 flags differ**: v2 (`opencode2`) uses `--auto` (v1:
  `--dangerously-skip-permissions`), lowercase `--log-level`, and
  `provider/model#variant`. Prefer v2 when available.
- **pi permission allowlist**: pi rejects commands not in
  `~/.pi/agent/extensions/permissions/` when there is no TTY. Include the
  workflow scripts (`~/.local/share/harness/bin/**` or your install path) and
  `git switch`.

### Permissions

**All phases run with the same permissions (not read-only).** Restricting
read-only phases did not match actual CLI behavior and broke `date`, `git`, and
tests. Startproject / team-review avoid changing files outside the TASK_FILE
through SKILL.md instructions, and orchestrate reports unexpected changes by
comparing before/after. Treat untrusted repositories with caution.

### Extracting the final message (STEP 3P P4)

| ai | Final message |
|---|---|
| `pi` / `opencode` | Tail of `{log_file}` (plain text) |
| `codex` | `{last}` (written by `-o`) |
| `cline` | `grep '"type":"run_result"' {log_file} \| tail -n 1 \| jq -r .text` (or Python fallback) |

Extract from `### SECTION` onward:
`awk '/^### SECTION/{f=1;next} f'` (do not append `### RESULT`).

### Common rules

| Element | Reason |
|---|---|
| `< /dev/null` **required** | Open stdin pipes hang pi / opencode / codex (codex reads stdin when no prompt). |
| `timeout -k 1m 30m` | Implementation phases exceed 10 minutes; Bash's 10-minute default kills them. |
| **Background execution required** | Wait on completion notification; do not poll with `pgrep` or read logs early. |
| Do not add `2>/dev/null` | Some CLIs exit 0 with errors on stderr; keep `> {log} 2>&1`. |
| cwd = target repository | CLIs discover repo rules/skills from cwd; opencode hangs in non-git dirs. |
| Logs in `.claude/logs/phase-{phase}-{ai}-{timestamp}.log` | Prompt in `.prompt.txt`, codex final message in `.last.md` (`.claude/` is gitignored). |

```bash
timeout -k 1m 30m {command from table} "$(cat {prompt_file})" < /dev/null > {log_file} 2>&1
```

Failure detection is orchestrate's job (exit ≠ 0 / 124 / 137 / no section or
`### SECTION`). Report failures rather than retrying automatically.

## Distribution and setup

```bash
./sync-agents.sh          # interactive
./sync-agents.sh -n       # repo → ~/.agents/skills
./sync-agents.sh -n --to-repo  # HOME → repo
```

`sync-agents.sh` only touches skills listed in `AGENT_SKILLS` (other entries
are managed by `npx skills`; `.skill-lock.json` is untouched). Add new skills
to that array (`checks/phases.sh` detects omissions). After syncing:

1. **Cline symlinks**: `~/.cline/skills/{name}` → `~/.agents/skills/{name}`.
   Existing entries are skipped with a warning.
2. **Cursor (WSL) symlinks**: `~/.cursor/skills/{name}` → `~/.agents/skills/{name}`.
   Real directories are not replaced.
3. **Old pi copies**: if
   `~/.pi/agent/skills/{startproject,team-implement,team-review,deploy,orchestrate}`
   contain old copies, pi picks them first and ignores `~/.agents/skills`. The
   script only warns. Verify and remove them manually:

   ```bash
   for s in startproject team-implement team-review deploy orchestrate; do
     diff -q ~/.pi/agent/skills/$s/SKILL.md ~/.agents/skills/$s/SKILL.md 2>&1 | head -1
   done
   rm -r ~/.pi/agent/skills/{startproject,team-implement,team-review,deploy,orchestrate}
   ```

4. Do not install these skills into `~/.claude/skills` (they duplicate Claude's
   `/startproject` etc.).

## Differences from the Claude version

| Item | Claude (`claude/commands/*.md`) | Generic (`agents/skills/*/SKILL.md`) |
|---|---|---|
| TASK_FILE writer | orchestrate (commands return OUTPUT) | Each phase itself (`written: no` → orchestrator writes) |
| Orchestrator | `claude/commands/orchestrate.md` (`/orchestrate`) | `agents/skills/orchestrate/SKILL.md` (runs from pi / Cline / Codex; phases via `phase-run.sh`) |
| Linear | orchestrator posts comments / status / description | Same (phases only return `linear:`); continues with "Linear: unavailable" when MCP is missing |
| `status:` | orchestrator updates at each STEP | Phases never write it (single-phase mode updates it in STEP 3P P4) |
| Rounds / candidates | `### round {m}` | Same; startproject uses `### option {k}`. Executor is recorded on the `AI:` line. |
| Gate 1 | Waits via AskUserQuestion | Waits if possible; candidate/non-interactive uses `gate1: needs confirmation` |
| Parallel reviewers (team-review) | Claude / OpenCode / Security / Ponytail in parallel | Sequential perspectives on one model (Quality/Logic → Security → Ponytail); second opinion optional |
| External research / consultation | firecrawl + `opencode run` | Use available tools; otherwise "unavailable: {reason}" |
| Deploy ad-hoc Git mode | Yes | No (Deploy Workflow only) |
| Return to base branch | deploy stays on work branch; caller runs `git switch {base}` | Same (P7 via orchestrate, or manually) |
| PR / MR issue linking | deploy writes title ID, `## Related`, `linked:`; orchestrator attaches Linear `links` in STEP 6b | Same rules; no `links` attachment (orchestrate does it in STEP 3P P6); branch `feature/{lowercase id}-{short name}`; `--issue` written to Meta by orchestrate |
| Shared rules | `$HOME/.claude/rules/*.md` | Embedded in each SKILL.md |

Do not generate generic skills from Claude commands (structures differ). When
changing Claude commands, update the corresponding SKILL.md manually using
this table.

## Single-phase flow (orchestrate STEP 3P)

```
/orchestrate "--task-file=~/.local/share/harness/tasks/{repo}/task-X-feature.md --phase=startproject --ai=pi:provider/model"
   → appends ### option 2 under ## startproject (AI: ... directly below)
/orchestrate "--task-file=... --phase=startproject --adopt=option 2"
   → promotes #### Brief/Design/Plan of option 2 to ### Brief/Design/Plan (adds adopted: ...)
/orchestrate "--task-file=... --phase=team-review --ai=codex"
   → appends ### round 1 under ## team-review (AI: codex (...))
/orchestrate "--task-file=... --phase=deploy --ai=pi"
   → appends #### PR / MR under ## deploy; CLI stays on work branch; P7 switches back to base
```

Every phase runs with the same permissions and writes the TASK_FILE directly.
Orchestrate passes the execution timestamp in the prompt. If the expected
heading count for the phase did not increase, orchestrate writes from
`### SECTION`; if it increased without an `AI:` line, orchestrate adds it.
Then orchestrate updates `## Meta` `status:` for the executed phase.

## Validation

```bash
# Generic definitions contain no Claude-specific words or single-phase references; name matches directory
grep -nE 'context: fork|agent:|allowed-tools|model:|AskUserQuestion|hook|TodoWrite|mcp__|\.claude/rules|AGENTS\.md|CLAUDE\.md|subagent|opencode run|firecrawl|single phase' \
  agents/skills/{startproject,team-implement,team-review,deploy}/SKILL.md
for d in agents/skills/*/; do n=$(basename "$d"); grep -q "^name: $n$" "$d/SKILL.md" || echo "name mismatch: $n"; done

# Reading / cwd / context-budget discipline present in all four phases
for s in startproject team-implement team-review deploy; do
  grep -q 'Context budget' "agents/skills/$s/SKILL.md" || echo "missing Context budget: $s"
done

# No executor name/date in headings (moved to AI line)
grep -nE '### (option \{k\}|round \{m\})（|executor:' agents/skills/*/SKILL.md

# kanban column decisions unaffected by ### option / ### round {m} / AI lines
cd kanban && uv run pytest
```
