# Naming rules (sessions / branches / workspaces)

Herdr uses the session name directly as the agent name, tab name, and — for
worktrees and managers — workspace name. Consistent names make
`herdr-agent.sh list` and `close` reliable.

## 1. Basic form

```
<kind>-<target>[-<detail>]
```

- Characters: lowercase ASCII letters, digits, and hyphens (`[a-z0-9-]`).
  Uppercase is not allowed (lowercase IDs).
- Spaces and `/` are **forbidden** (`herdr-agent.sh` rejects them).
- Maximum length: **32 characters** (a warning is printed when exceeded).
- Join words with `-`. Do not start or end with `-`.

## 2. Forms by kind

| Target | Format | Example |
|---|---|---|
| consult (legacy consult.sh sessions; no longer created) | `consult` / `consult-<role>` / `consult-codex[-<role>]` | `consult-review`, `consult-codex` |
| external-review (independent review from another model family; one Herdr session) | `<kind>-review-<id>` | `codex-review-1234`, `pi-review-1234` |
| Parallel orchestrate / `work=orchestrate` child | `orchestrate-<linear-id lowercase>[-<feature>]` | `orchestrate-proj-1234` |
| Orchestrate without an issue | `orchestrate-noissue-<feature>` | `orchestrate-noissue-quick-fix` |
| Work child (`herdr-agent.sh worker` / `ensure --work`) | `<work>-<purpose>` (assigned by manager; same name inside a worktree) | `architect-api-shape`, `consult-cache`, `orchestrate-proj-1234` |
| manager (PM's technical intermediary; runs as a tab in the shared `managers` worktree) | `manager-<label>[-<suffix>]` (`<label>` defaults to the calling repo name; override with `--label`) | `manager-myapp`, `manager-myapp-9305` |
| Child manager (started by a manager with `--parent`; multiple allowed) | `manager-<label>[-<suffix>]` (`<label>` is required; the parent name is not included) | `manager-api`, `manager-web-4f2a` |
| PM (`pm-mode`) | `pm-<repo>[-<suffix>]` | `pm-myapp`, `pm-myapp-9305` (inherits the manager's suffix) |
| Temporary session | `<kind>-<purpose>-<short id>` | `pi-repro-4f2a` |

external-review session names include the CLI name (`codex`, `pi`, `claude`) so
multiple model families reviewing the same issue can be told apart in the
sidebar.

A work child's `<work>` is the job type chosen by the manager:
`orchestrate` / `architect` / `consult` only. The CLI is recorded in
`kind` and the report's `AI:` line, not the name. Only new children use this
form; do not rename existing sessions such as `claude-review-1983`.

### Handling the 32-character limit

When `orchestrate-<id>-<feature>` exceeds 32 characters, **drop the feature
first** (`orchestrate-proj-1234`). If still too long, trim whole trailing
words.

`manager-<label>-<suffix>` reserves `-` plus a 4-character suffix, so labels
derived from repository names are cut at 19 characters by
`herdr-agent.sh manager`. Do not construct these names yourself. Labels passed
via `--label` are **not** truncated: keep them within 19 characters to leave
room for `-<suffix>`; longer labels are an error. Child manager labels follow
the same rule.

## 3. Branches

| Use | Format | Example |
|---|---|---|
| orchestrate (including parallel) | `feature/<linear-id lowercase>-<slug>` | `feature/proj-1983-ci-cache` |
| No issue | `feature/<slug>` | `feature/quick-fix` |
| Manual delegate / worktree | `<type>/<slug>` (`type`: `feature` / `fix` / `chore` / `docs`) | `fix/model-path-filter` |
| `ensure --topology worktree` without `--branch` (`worker` too) | **`feature/<session name>`** (script default) | `feature/claude-help-page-access` |

- Linear IDs are lowercase in branch names (deploy verifies the link).
- `orchestrate-parallel.sh` generates `feature/` + ID + slug automatically;
  override with `--prefix`.
- Herdr creates worktrees at `~/.herdr/worktrees/<repo>/<branch with / → ->`.
  Do not hardcode paths.
- **Do not use `herdr/` or `cursor/` prefixes.** `herdr/` is easily confused
  with Herdr's own default worktree branch (`worktree/<random>`), and `cursor/`
  proliferates per executor. Scripts warn if `--branch` receives them.
- Existing `herdr/*` branches are left as-is; only new branches use
  `feature/*` (renaming checked-out or pushed branches breaks worktrees and MR
  references).

## 4. Other artifacts

| Artifact | Format | Example |
|---|---|---|
| TASK_FILE | `task-<LINEAR_ID\|NOLINEAR>-<feature>.md` | `task-PROJ-1983-ci-cache.md` |
| Execution lock | `<repo>-<LINEAR_ID>.lock` / `<repo>-task-<feature>.lock` / `<repo>-repo.lock` | `myapp-PROJ-1983.lock` |
| Inbox | `~/.cache/harness/inbox/<boss>/` | `~/.cache/harness/inbox/manager-myapp/` |
| Answer files | `external-review`: path passed to `ask --answer-file` / `external-ask.sh`: `$TMPDIR/external-ask-<target>-<timestamp>.md` | — |

TASK_FILE names and locks keep **uppercase IDs** (only branches lowercase),
matching `task-file.sh` / `lock` behavior.

State files (`~/.cache/harness/herdr-agents/<name>.json`) store `session`
(`pane:<pane id>` or `proc:<pid>:<starttime>`) and `manager_repo` (the
manager's working directory). A live manager for the same session is reused.

Child manager records carry three more fields: `parent` (the manager that
started it), `boss` (where reports go; same as `parent`, read by `delegate`,
watchers, and `herdr-cleanup.sh`), and `depth` (0 = direct child of PM, 1 =
child of a child; capped by `HARNESS_MANAGER_MAX_DEPTH`, default 3). A manager
record without `parent` is directly under the PM and eligible for session
reuse.

## 5. Enforcement

| Situation | Mechanism |
|---|---|
| `herdr-agent.sh ensure` / `restart` / `delegate` | Validates names: spaces or `/` are errors; uppercase or >32 chars warn. |
| `herdr-agent.sh worker` / `ensure --work` | Validates the work type (`orchestrate` / `architect` / `consult`) and requires names to start with `<work>-`. Records `work`; `delegate` appends the type-specific contract to the request. |
| `herdr-agent.sh manager` | Chooses the manager name itself (a tab in the shared `managers` worktree, `manager-<label>`, adding `-<suffix>` if taken). `--label` only selects the subject; location, topology, and suffix are script-controlled. `--topology` / `--workspace` do not apply to managers. |
| `herdr-agent.sh worker` | Decides where work children go (repo checkout tab if free, otherwise a worktree). |
| `herdr-agent.sh ensure` (external-review) | Caller picks the name (`<kind>-review-<id>`); receives the answer synchronously via `ask --answer-file`. |
| `orchestrate-parallel.sh` | Generates `orchestrate-<id>[-<feature>]` and `feature/<id>-<feature>` automatically. |
| Manual `ensure` | Follow the tables in this document. |

## 6. Why names matter

- `herdr-agent.sh list` / `close` / `reap` select targets by name; drift causes
  closing the wrong session or leaving it open.
- Matching workspace, tab, and session names make the Herdr sidebar readable.
- Lowercase IDs in branch names make deploy's link check (`branch:` vs
  `linear_id:` in `Meta`) pass mechanically.
