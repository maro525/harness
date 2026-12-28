---
name: deploy
description: Deploy phase of a task file workflow. Commits the reviewed changes on the work branch, pushes it, creates a PR/MR with gh or glab (or pushes to and annotates an existing open PR/MR), and records the result in the deploy section of the task file. Stays on the work branch and leaves the task file uncommitted; committing it and returning to the base branch is left to the caller. Use when a task file's team-review is PASS and the change is ready to become a pull/merge request.
metadata:
  phase: deploy
  writes: "## deploy"
---

# deploy

Owns the deploy phase. Commit, push, create the PR/MR, and **write the result
yourself** into `## deploy`. Verification already happened in team-review; do
not repeat it.

**Stay on the work branch afterwards** (do not return to base). The TASK_FILE
lives outside the repository (`~/.local/share/harness/tasks/{repo}/`) and is
not tracked by git. **The caller runs `git switch {base}`** (do it yourself only
when running manually).

Preconditions: a work branch exists and team-review passed. If the work branch
already has an open PR/MR, **push follow-up commits and append to its body**
instead of creating a new one.

This skill only implements Deploy Workflow, not ad-hoc git operations.

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={executor}]"
```

| Argument | Description |
|---|---|
| `--task-file` | **Required.** If missing, stop and report |
| `--tier` | Default `tier:` in `## Meta`, then `S` |
| `--linear-id` | Default `linear_id:` in `## Meta`. If missing or `NOLINEAR`, post nothing to Linear |
| `--label` | Executor (`{ai}/{model}`). Supplied by the caller; written on the `AI:` line directly under the heading. Optional for direct calls |

## Write rules

- Write only the `## deploy` section. **Never write `status:` in `## Meta`.**
  Do not add `##` headings (kanban maps them to columns; `###` and below are
  free). Nothing outside `## deploy`.
- New PR mode: write `#### PR / MR` and `#### handover notes` under `## deploy`.
- Follow-up push mode: if `## deploy` already has a PR/MR URL, do not overwrite;
  append `#### additional push (request {n})` at the end (if `### Plan` has no
  `#### follow-up {n}`, use `#### additional push ({YYYY-MM-DD HH:MM})`).
- Never put the executor in a heading. With `--label`, write `AI: {label}` on
  the **line immediately under the heading** (`#### PR / MR` or
  `#### additional push (...)`, no blank line). The date is on the
  `- created:` / `- at:` line, so omit a timestamp here. Otherwise omit the
  line (never guess your name).
- Do not explain "which path/tool executed this" in the section (the executor is
  shown only by the `AI:` line).
- Timestamp format: `date '+%Y-%m-%d %H:%M'`. Use the caller-provided value if
  present; otherwise run `date` (never guess).

## Git rules

- **Never commit or push directly to `main` / `master` / `release` / `staging`.**
  All changes go through a PR/MR. If the work branch has a protected name, stop
  and report.
- **Never rewrite history** (`rebase`, `reset --hard`, force push).
- Determine the hosting CLI from the `origin` URL: GitHub → `gh`, GitLab
  (including self-hosted) → `glab`.

```bash
git remote get-url origin        # github.com -> gh / other GitLab (incl. self-hosted) -> glab
```

## Dialogue and external tools

- Ask the user when possible. When not possible (non-interactive), continue
  with reasonable assumptions and record them in `#### assumptions (inferred)`
  under `## deploy`. **However, never override the stop conditions below with an
  assumption** (abort and report).
- Linear: if tools exist, post a comment on `LINEAR_ID`; otherwise do not post.
  Never change Linear status (the caller moves it to "In Review").

---

## Preparation

Before starting, always read from the TASK_FILE:

1. Latest `## team-review` round — if the latest verdict (`#### VERDICT` /
   `**VERDICT:**`) is **not PASS, stop and report** (`BLOCKED` / `FAIL` /
   missing; do not create a PR). Use handover notes in the PR body.
2. `branch:` / `base:` in `## Meta` — the work branch to push and its base.
   **If `branch:` is empty, stop and report.**
3. `## team-implement` — change summary for the PR body and commit message (all
   rounds for a new PR; for follow-up push, from the starting round named on
   the follow-up's handling line through the latest; rework may mean the body
   of the follow-up is older than the latest round, so do not read only the
   latest).
4. `PR/MR:` in `## deploy` — existing PR/MR URL (follow-up push if present).
5. `#### follow-up {n}` at the end of `### Plan` — number, request content, and
   starting round for follow-up body updates (`- issue:` line if issues were
   added).
6. `linear_id:` / `issue:` in `## Meta` — Linear and GitHub/GitLab issues to
   link (see "Linking rules" below).

If the current branch differs from `branch:`, run `git switch {branch}` first.

Reading and working-directory discipline:

- **Locate files with `grep -n` and read only the needed range.** Never stream
  whole files into context with `cat` / `sed` (`cat` as a command argument is
  allowed).
- **Run commands from the given working directory.** On a wrong-cwd failure, do
  not retry with `cd <dir> &&`; use `git -C {repo}` or `cd {repo}` once.
- **Context budget:** stay within the runner's default window (do not widen
  it). Split by module when reading would exceed the window (roughly >20 files
  or >100k tokens).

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
| merged / closed | **Abort** and report. File follow-up changes as a new task |

### Linking rules (Linear and GitHub/GitLab issues)

Link the PR/MR mechanically to Linear and GitHub/GitLab issues. Inputs are
`linear_id:` and `issue:` in `## Meta` (prefer `--linear-id` when given). If
`issue:` is missing or empty, link no GitHub/GitLab issues (compatible with old
TASK_FILEs).

| Target | Where | How |
|---|---|---|
| Linear | End of title | ` ({LINEAR_ID})` (new PR only; do not change an existing PR/MR title) |
| Linear | End of body, `## Related` | `Part of {LINEAR_ID}` (non-closing; merging does not move Linear status. Do not use `Refs`, which is not a GitLab magic word) |
| GitHub / GitLab issue | End of body, `## Related` | `issue:` `closes {ref}` → `Closes {ref}`, `refs {ref}` → `Related to {ref}` (`{ref}` verbatim: `#N` / `owner/repo#N` / URL) |

`issue:` format: `- issue: closes #12, refs #34` (comma-space separated; each
element `closes {ref}` or `refs {ref}`). If malformed, do not guess; omit that
element and note it in handover.

Body template (`## Related` goes at the **end** of the body):

```markdown
## Related
Part of PROJ-1983
Closes #12
Related to #34
```

**Draft the PR body with `draft.sh` (gemini)** when it will be 3+ lines. Put the
latest `## team-implement` round and `## team-review` handover notes into a
material file first:

```bash
~/.local/share/harness/bin/draft.sh --kind=pr --material /tmp/mr-notes.md > /tmp/mr-body.md
```

**Verify** the returned text before passing it to `--description-file` / `-F`
(check facts, numbers, IDs yourself). When used, add `Draft: pi/<model>` to
`AI:` in `## deploy`. If `draft.sh` exits 1, skip drafting, write it yourself,
and note that in the report (round trip is 1-4 minutes).

Prohibitions (so they are read as magic words):

- Keep Linear IDs uppercase. One reference per line (no leading `- ` or `*`).
- Do not place `## Related` reference lines inside code fences or inline code.
- Never start a line with `/` (GitLab treats it as a quick action).
- If `NOLINEAR`, omit Linear lines. If no lines remain, omit `## Related` too.

Handover checks (write in `#### handover notes` under `## deploy`; include in
the `- handover:` line for follow-up pushes):

- **Base is not the default branch:** `Closes` only works on GitHub when the
  base is the default branch, and GitLab also closes on merge to default. If a
  `Closes` line exists and base != default, note "merging will not auto-close
  #N" (keep the line). Find the default branch with
  `git symbolic-ref --short refs/remotes/origin/HEAD` minus `origin/` (fallback:
  GitHub `gh repo view --json defaultBranchRef --jq .defaultBranchRef.name`,
  GitLab `glab repo view --output json | jq -r .default_branch`).
- **Branch name lacks the ID:** if `branch:` does not contain lowercase
  `{LINEAR_ID}`, note "branch name lacks the Linear ID (linked by title/body)"
  (deploy never renames branches).

### Stop conditions (summary)

Never override these with assumptions; abort and return `pr: aborted (reason)`.

- `--task-file` missing / TASK_FILE unreadable
- Latest `## team-review` round is not PASS
- `branch:` is empty or a protected branch name
- Existing PR/MR is merged / closed
- Follow-up push where remote and local diverged (STEP 2)

---

## STEP 1: COMMIT

Commit the uncommitted changes on the work branch (reviewed team-implement
work).

- **Do not include changes outside the TASK_FILE scope** (ignore files outside
  the Brief or carry-overs from other tasks; never use `git add -A`; add files
  explicitly).
- **Do not commit the TASK_FILE** (it lives outside the repository; `## deploy`
  is written later in STEP 4).
- Build the message from `## team-implement`. For follow-up pushes include
  `follow-up {n}` in the body.
- **Draft with `draft.sh`** when the body is 3+ lines
  (`~/.local/share/harness/bin/draft.sh --kind=commit`; verify the returned text). When
  used, add `Message: pi/{model}` to `AI:` in the report (subject-only may be
  written yourself).

```bash
git status --porcelain                       # confirm target files
git add {target files...}
git commit -m "{type}({scope}): {summary}" -m "{body}"
```

---

## STEP 2: PUSH

Push the `branch:` branch to `origin`:

```bash
git push -u origin {branch}
```

**Follow-up stop condition:** before pushing run `git fetch origin {branch}`;
if the remote is not an ancestor of local, do not push — abort and report.
Never align with force push or rebase (history rewrite is forbidden). The user
decides how to resolve divergence.

```bash
git fetch origin {branch}
git merge-base --is-ancestor origin/{branch} {branch}   # non-zero means diverged -> abort
```

---

## STEP 3-A: CREATE PR / MR (no existing PR / MR)

- Base is the `base:` branch (or the repository default branch if empty)
- Title: `{type}({scope}): {task description} ({LINEAR_ID})` (`{type}` is a
  Conventional Commits type matching the change: feat / fix / refactor / docs,
  etc. Omit ` ({LINEAR_ID})` when absent/`NOLINEAR`; never put the ID in scope)

Include in the body:

- Change summary (`#### implementation summary` from `## team-implement`)
- Success criteria from `## startproject` > `### Brief`
- `## team-review` handover notes (minor findings)
- `## Related` at the end (template and prohibitions above)

```bash
gh pr create --base {base} --head {branch} --title "{title}" --body-file body.md            # GitHub
glab mr create --target-branch {base} --source-branch {branch} --title "{title}" --description "$(cat body.md)"   # GitLab
```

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
only the final team-review (PASS) round. If `#### follow-up {n}` is absent, use
`## Additional changes ({YYYY-MM-DD HH:MM})` and omit the Request line.

**Add links:** read the existing body and add only lines **not yet present**
right after the appended block, under `### related (request {n})` (or
`### Related ({YYYY-MM-DD HH:MM})` when no follow-up). Omit the heading if no
lines remain. Format and prohibitions per "Linking rules".

- `Part of {LINEAR_ID}` — when no magic-word line containing `{LINEAR_ID}`
  (`Part of` / `Closes` / `Fixes` / `Resolves` / `Refs` / `Related to` + ID)
  exists in the body (supplements old `Related Linear task: {ID}` PRs; omit
  when absent/`NOLINEAR`)
- Lines for each `issue:` element (`Closes {ref}` / `Related to {ref}`) when
  the same line is absent (covers newly added issues)

```bash
gh pr view {URL} --json body --jq .body > body.md && printf '\n{append}\n' >> body.md && gh pr edit {URL} --body-file body.md   # GitHub
glab mr view {IID} --output json | jq -r .description > body.md && printf '\n{append}\n' >> body.md && glab mr update {IID} --description "$(cat body.md)"   # GitLab
```

---

## STEP 4: Write and report

**[MUST]** While still on the work branch, fill `## deploy` in the TASK_FILE
(do not return to base).

**New PR mode:**

```markdown
#### PR / MR
AI: {label}
- created: {timestamp}
- branch: {branch} -> {base}
- PR/MR: {PR/MR URL}
- linked: {LINEAR_ID} (title / body Part of / branch name, whichever applied), {Closes #12, Related to #34, ...} | none

#### handover notes
- Notes for the next task
- team-review minor findings (recommended)
- Link notes (only when applicable): base is not the default branch (Closes will not auto-close) / branch name lacks Linear ID / malformed issue elements omitted
```

**Follow-up push mode** (do not overwrite `## deploy`; append at end in one
heading):

```markdown
#### additional push (request {n})
AI: {label}
- at: {timestamp}
- branch: {branch} -> {base} (existing PR/MR: {URL})
- commits: {added commit hashes}
- body update: "## Additional changes (follow-up {n})"
- linked: {lines added under `### related (...)`} | none (nothing added)
- handover: {notes for next task / final team-review (PASS) minor findings / link notes}
```

If assumptions were made non-interactively, add `#### assumptions (inferred)`
right after the heading (after the `AI:` line if present).

**[MUST]** If Linear integration tools exist, post a comment on `LINEAR_ID`
(never change status).

- New PR mode: branch URL, commit log (`git log --oneline {base}..{branch}`),
  team-review summary, PR/MR link, links
- Follow-up push mode: follow-up {n} content, added commits, final team-review
  (PASS) summary, PR/MR link, links added (omit if none)

Attaching the PR to the Linear issue via `links` (when integration is absent)
is the caller's job; this skill does not do it.

---

## Final message

Always end with this form. Leave TASK_FILE writes uncommitted on the work branch
(the caller commits/pushes and returns to base). If the TASK_FILE could not be
written (sandbox, etc.), use `written: no` and the caller writes `SECTION`. On
abort, write nothing to the TASK_FILE; return `written: no (aborted)` and
`pr: aborted (reason)` (`SECTION` contains `### aborted` with the reason; this
is for reporting and the caller does not write it).

```markdown
### RESULT
- phase: deploy
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## deploy` > `#### PR / MR` | `#### additional push (...)` | `### aborted`
- linear: posted | not posted (reason)
- pr: {PR/MR URL} | aborted (reason)
- linked: {same as the `linked:` line written in the section} | none | aborted

### SECTION
{the section verbatim from its heading (### ...); include it even when written: no}
```
