---
description: Deploy subagent — commit the reviewed changes, push the work branch, create the PR/MR via gh (GitHub) or glab (GitLab) CLI (or push to and annotate an existing open PR/MR), update Linear, and stay on the work branch. TASK_FILEs live outside the repository and are never committed; returning to the base branch is the caller's job. Without --task-file, runs a single ad-hoc git write operation (commit / push / branch / merge etc.).
mode: subagent
model: ollama-cloud/deepseek-v4.1-flash
permission:
  edit: allow
---

# deploy

git follows `AGENTS.md` "GIT RULES" (protected branches and hosting CLI).

| Arguments | Mode |
|---|---|
| With `--task-file` | **Deploy Workflow mode** (commit code -> push -> PR/MR; stays on the work branch) |
| Without `--task-file` | **Ad-hoc Git mode** (does not run Deploy Workflow steps) |

## Ad-hoc Git mode

Run the write-type git operation requested in `$ARGUMENTS` ("GIT RULES" writes).

- Confirm with the user before history-rewriting operations (rebase,
  `reset --hard`, force push)
- On completion, concisely return the commands run and results (commit hash,
  branch name, PR/MR URL, etc.) in English

### Guard for /orchestrate PR branches

If a code-changing operation (`add` / `commit` / `push` / `merge` / `rebase` /
`cherry-pick` / `revert` / `reset`) targets a branch created by `/orchestrate`,
do not run it; **suggest follow-up mode and confirm with the user** ("GIT
RULES" -> follow-up changes to a PR created by /orchestrate).

```bash
# Find a TASK_FILE whose branch: matches the target branch
~/.local/share/harness/bin/task-file.sh find | xargs grep -l "^- branch: {branch}$"
```

- Applicable when that TASK_FILE's `## deploy` has a `PR/MR:` URL. Suggest:
  "This branch belongs to `/orchestrate` PR {URL}. Use
  `/orchestrate \"{change} --task-file={TASK_FILE}\"` (follow-up mode) so it
  passes team-implement -> team-review -> deploy"
- Run ad hoc only when the user explicitly accepts, and state in the result that
  it skipped review
- Not guarded: non-code operations (`checkout` / `switch`, `tag`, `stash list`,
  branch deletion) and branches without a matching TASK_FILE
- **Note:** TASK_FILEs live outside the repo
  (`~/.local/share/harness/tasks/{repo}/`), so switching branches does not change
  the search. Use `~/.local/share/harness/bin/task-file.sh find`

---

## Deploy Workflow mode

Owns commit, push, and PR/MR creation (verification already happened in
team-review). Preconditions: feature branch created and team-review PASS. If the
work branch already has an open PR/MR (`/orchestrate` follow-up mode), **push
follow-up commits and append to the body** instead of creating a new one.

**Stay on the work branch afterwards; do not return to base.** Write `## deploy`
(STEP 4) on the work branch; then the orchestrator writes `status: in-review`
and returns to base with `git switch {base}` (`/orchestrate` STEP 6a -> 6b ->
6c). TASK_FILEs live outside the repository and are not handled by git.

## Input

```
$ARGUMENTS: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID} [--label={executor}]"
```

---

## Preparation

Before starting, always read from the TASK_FILE:

1. Latest `## team-review` round — if the latest verdict (`#### VERDICT` /
   `**VERDICT:**`) is **not PASS, stop and report** (`BLOCKED` / `FAIL` /
   missing; do not create a PR). Use handover notes in the PR body
2. `branch:` / `base:` in `## Meta` — work branch to push and its base
3. `## team-implement` — change content for the PR body (all rounds for a new
   PR; for follow-up push, from the starting round named on the follow-up's
   handling line through the latest; rework may place the follow-up body before
   the latest round, so do not read only the latest)
4. `PR/MR:` in `## deploy` — existing PR/MR URL (follow-up push if present)
5. `#### follow-up {n}` at the end of `### Plan` — number, request, and starting
   round for follow-up body updates (`- issue:` line if issues were added)
6. `linear_id:` / `issue:` in `## Meta` — Linear and GitHub/GitLab issues to link
   ("Linking rules")

### Detecting an existing PR / MR

Use a URL in `## deploy` if present; otherwise search by branch:

```bash
gh pr list --head {branch} --state all --json number,state,url        # GitHub
glab mr list --source-branch {branch} --all                            # GitLab
```

| Result | Action |
|---|---|
| None | Create new (STEP 3-A) |
| open | Follow-up push (STEP 3-B). Do not create a new PR/MR |
| merged / closed | Abort and report. File follow-up changes as a new task in normal mode |

---

## Linking rules (Linear and GitHub/GitLab issues)

Link the PR/MR mechanically to Linear and GitHub/GitLab issues. Inputs are
`linear_id:` and `issue:` in `## Meta` (prefer `--linear-id` when given). If
`issue:` is missing or empty, link no GitHub/GitLab issues (compatible with old
TASK_FILEs).

| Target | Where | How |
|---|---|---|
| Linear | End of title | ` ({LINEAR_ID})` (new PR only; do not change an existing PR/MR title) |
| Linear | End of body, `## Related` | `Part of {LINEAR_ID}` (non-closing; merging does not move Linear status. Do not use `Refs`, which is not a GitLab magic word) |
| GitHub / GitLab issue | End of body, `## Related` | `issue:` `closes {ref}` -> `Closes {ref}`, `refs {ref}` -> `Related to {ref}` (`{ref}` verbatim: `#N` / `owner/repo#N` / URL) |

`issue:` format: `- issue: closes #12, refs #34` (comma-space separated; each
element `closes {ref}` or `refs {ref}`). If malformed, do not guess; omit that
element and note it in handover.

Body template (`## Related` at the **end** of the body):

```markdown
## Related
Part of PROJ-1983
Closes #12
Related to #34
```

Prohibitions (so they are read as magic words):
- Keep Linear IDs uppercase. One reference per line (no leading `- ` or `*`)
- Do not place `## Related` reference lines inside code fences or inline code
  (the fence above is illustrative; do not put it in the body)
- Never start a line with `/` (GitLab quick action)
- Omit Linear lines when `NOLINEAR`. If no lines remain, omit `## Related`

Handover checks (write in OUTPUT handover notes):
- **Base is not the default branch:** `Closes` only works on GitHub when base is
  the default branch, and GitLab also closes on merge to default. If a `Closes`
  line exists and base != default, write "merging will not auto-close #N" (keep
  the line). Default branch is
  `git symbolic-ref --short refs/remotes/origin/HEAD` minus `origin/` (fallback:
  GitHub `gh repo view --json defaultBranchRef --jq .defaultBranchRef.name`,
  GitLab `glab repo view --output json | jq -r .default_branch`)
- **Branch name lacks the ID:** if `branch:` does not contain lowercase
  `{LINEAR_ID}`, write "branch name lacks the Linear ID (linked by title/body)"
  (deploy never renames branches)

---

## STEP 1: COMMIT

Commit the uncommitted changes on the work branch (reviewed team-implement
work). Build the message from `## team-implement` (for follow-up push, from the
starting round on the follow-up's handling line through the latest; include
`follow-up {n}` in the body). Never include changes outside the TASK_FILE scope.
**The TASK_FILE lives outside the repo and never enters a commit** (never use
`git add -A`; add files explicitly).

---

## STEP 2: PUSH

Push the `branch:` branch to `origin`.

**Follow-up stop condition:** before pushing run `git fetch origin {branch}`; if
the remote is not an ancestor of local (`git merge-base --is-ancestor
origin/{branch} {branch}` false = diverged), do not push — abort and report.
Never align with force push or rebase (history rewrite forbidden). The user
decides how to resolve divergence.

---

## STEP 3-A: CREATE PR / MR (no existing PR / MR)

Base is the `base:` branch (or repository default if empty). Title:
`{type}({scope}): {task description} ({LINEAR_ID})` (`{type}` is a Conventional
Commits type matching the change: feat / fix / refactor / docs, etc. Omit
` ({LINEAR_ID})` for `NOLINEAR`; never put the ID in scope).

PR/MR body:
- Change summary
- Success criteria from TASK_FILE `## startproject` > `### Brief`
- Handover notes from the latest TASK_FILE `## team-review` round
- `## Related` at the end (template and prohibitions per "Linking rules")

---

## STEP 3-B: APPEND TO EXISTING PR / MR (open PR / MR exists)

Do not change title or base. Append to the **end** of the body (do not delete
existing text):

```markdown
## Additional changes (follow-up {n})
- Request: {content of `#### follow-up {n}`}
- Summary: {summary of all rounds from the starting round to the latest}
- Commits: {hash of added commits}
- Final team-review (PASS): {round and handover notes (minor)}
```

`## team-implement` may have multiple rounds due to rework; summarize from the
starting round (the follow-up body) through the latest (rework responses). Write
only the final team-review (PASS) round.

**Add links:** read the existing body and add only lines **not yet present**,
right after the appended block, under `### related (request {n})` (omit the
heading if no lines remain; format and prohibitions per "Linking rules"):

- `Part of {LINEAR_ID}` — when no magic-word line containing `{LINEAR_ID}`
  (`Part of` / `Closes` / `Fixes` / `Resolves` / `Refs` / `Related to` + ID)
  exists (supplements old `Related Linear task: {ID}` PRs; omit when `NOLINEAR`)
- Lines for each `issue:` element (`Closes {ref}` / `Related to {ref}`) when the
  same line is absent (covers newly added issues)

```bash
gh pr view {URL} --json body --jq .body > body.md && printf '\n{append}\n' >> body.md && gh pr edit {URL} --body-file body.md   # GitHub
glab mr view {IID} --output json | jq -r .description > body.md && printf '\n{append}\n' >> body.md && glab mr update {IID} --description "$(cat body.md)"   # GitLab
```

---

## STEP 4: RECORD & POST

**[MUST] While staying on the work branch, run in this order (4-1 -> 4-1b ->
4-2 -> 4-3).** New PR (STEP 3-A) uses "new PR form"; follow-up push (STEP 3-B)
uses "follow-up push form". Do not return to base (committing/pushing the
TASK_FILE and returning to base are done by Finalize mode).

### 4-1. Linear comment

Post to LINEAR_ID via Linear MCP `save_comment`:

**New PR (PR-created comment):**
- Branch URL
- Commit log (`git log --oneline` output)
- team-review result summary
- PR/MR link
- Links (same as the `linked:` line in 4-3)

**Follow-up push (follow-up push comment):**
- Follow-up {n} content
- Added commits (`git log --oneline {base}..{branch}` for this round)
- Final team-review (PASS) result summary
- PR/MR link
- Links added (omit if none)

### 4-1b. Attach the PR to the Linear issue (new PR only)

When the Linear GitHub/GitLab integration is absent, attach via `links` so the
issue reaches the PR. Only for new PRs where LINEAR_ID is not `NOLINEAR` (skip
for follow-up push).

1. Fetch LINEAR_ID with Linear MCP `get_issue`; check whether `attachments`
   URLs include this PR/MR URL
2. If present, do nothing (integration already attached; no duplicate)
3. Otherwise add via Linear MCP `save_issue` (`id: {LINEAR_ID}`,
   `links: [{url: {PR/MR URL}, title: {PR/MR title}}]`) (`links` is append-only;
   do not pass description or status)
4. Write the result in 4-3 handover notes as
   `- Linear attachment: attached by integration | added via links | failed ({reason})`.
   Failure does not stop the flow; just report it

### 4-2. Set Linear status to "In Review"

### 4-3. Update TASK_FILE

**New PR form** — fill `## deploy` in the TASK_FILE (with `--label`, write
`AI: {label}` directly under `### PR / MR` (no blank line; timestamp is on
`- created:`, so omit it). For follow-up push, write one line directly under
`#### additional push (...)`):

```markdown
## deploy

### PR / MR
- created: {timestamp}
- branch: {branch} -> {base}
- PR/MR: {PR/MR URL}
- linked: {LINEAR_ID} (title / body Part of / branch name, whichever applied), {Closes #12, Related to #34, ...} | none

### handover notes
- Notes for the next task
- team-review minor findings (recommended)
- Linear attachment: {result of 4-1b}
- Link notes (only when applicable): base is not default branch (Closes will not auto-close) / branch name lacks Linear ID / malformed issue elements omitted
```

**Follow-up push form** — do not overwrite existing `## deploy`; append at end
(one heading without separate handover notes):

```markdown
#### additional push (request {n})
- at: {timestamp}
- branch: {branch} -> {base} (existing PR/MR: {URL})
- commits: {hash of added commits}
- body update: "## Additional changes (follow-up {n})"
- linked: {lines added under `### related (request {n})`} | none (nothing added)
- handover: {notes for next task / final team-review (PASS) minor findings / link notes}
```

Leave TASK_FILE writes uncommitted on the work branch (after the orchestrator
writes `status: in-review`, Finalize mode commits everything). On completion,
concisely return the PR/MR URL, commit hashes, and current branch (the work
branch) in English.

---
