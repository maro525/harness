# Linear integration (optional)

Linear support is **optional and off by default**. When no Linear ID is
available, tasks use `NOLINEAR`, no comments or status changes are posted, and
the workflow runs unchanged.

## Issue linking

Deploy links PRs / MRs to Linear and GitHub / GitLab issues mechanically
(defined in `claude/commands/deploy.md`; OpenCode and `agents/skills/deploy`
follow the same rules).

| Target | How it is linked |
|---|---|
| Linear | ` ({LINEAR_ID})` at the end of the PR title, `Part of {LINEAR_ID}` at the end of the body under `## Related`, branch name `feature/{lowercase linear id}-{short name}` (created by team-implement). If the integration did not attach the PR, attach it via `save_issue` `links` (new issues only; Claude orchestrate STEP 6b, OpenCode deploy agent). |
| GitHub / GitLab issues | Pass `--issue=closes:#12,#34` to `/orchestrate`. `## Meta` records `- issue: closes #12, refs #34`, and `## Related` gets `Closes #12` / `Related to #34`. Without a prefix it is `refs` (reference only); only `closes:` closes. `#N` is never auto-detected. |

```text
--issue={ref}[,{ref}...]    {ref} = [closes:|refs:]{#N | owner/repo#N | URL}
```

- In follow-up mode, `--issue` appends to `Meta` and only missing lines are
  added to the PR body as `### Related (follow-up {n})`. Old-format PRs
  (only `Related Linear task: {ID}`) get `Part of {LINEAR_ID}` added (title
  unchanged).
- Rules: Linear IDs uppercase, one reference per line, never inside code
  fences, never starting a line with `/` (GitLab quick action).
- Deploy returns a `linked:` line in its `## deploy` section. Non-default base
  branches, missing ID in the branch name, and `links` attachment are noted.

### Linear GitHub integration notes

- Magic words: closing words (`Closes` / `Fixes` / `Resolves` / `Completes` /
  `Implements` family) move the issue to the team's "On PR merge" state.
  Non-closing words (`Part of` / `Ref` / `Refs`; GitLab lacks `Refs` and has
  `Updates`) do not change state. Body edits update the link later too.
- `Part of` is used because it is read as non-closing on both GitHub and
  GitLab, so a merge does not auto-Done the issue.
- If you enable the integration, decide the workflow state transitions first
  (when a PR opens, when it merges). Verify whether ID-only links (title /
  branch) are treated as closing, and whether auto-attached PRs appear in
  `get_issue` attachments (`links` duplication).
- GitHub's `Closes #N` only works when the base is the default branch. GitLab
  closes on merge to the default branch; `Related to #N` is a reference.

## Relaying questions to Linear

During orchestrate, questions (startproject interviews, Gate 1, Gate 2) can be
posted as Linear issue comments and answered by a thread reply or terminal
input, whichever comes first. If the Linear ID is `NOLINEAR`, questions stay in
the terminal.

### Claude Code version

- **No API key needed.** Posts via Linear MCP `save_comment` with a marker
  `[claude-q:{MARK}]`, then waits for thread replies via a background Bash
  `sleep` timer and `list_comments` (re-arms up to 4 hours + one re-arm).
  Waiting state is stored in `.claude/logs/ask-*.md`, so it survives context
  compaction.

### OpenCode version

- Uses `~/.local/share/harness/bin/linear-ask.sh` (installed executable by
  `sync-claude.sh`) and requires a **Linear personal API key** (Settings >
  Security & access > Personal API keys).

```bash
mkdir -p ~/.config/harness
( umask 077; read -rsp 'Linear API key: ' k; echo; printf 'LINEAR_API_KEY=%s\n' "$k" > ~/.config/harness/linear.env )
chmod 600 ~/.config/harness/linear.env
~/.local/share/harness/bin/linear-ask.sh --check   # ok when valid
```

- `LINEAR_API_KEY` in the environment takes precedence. The file is never
  `source`d; files not owned by you or readable by group/other are rejected.
- Do not store the key in `~/.claude/settings.json` (it may be shared with
  other configuration or version control).
- Without a key (or invalid key), OpenCode falls back to terminal questions.
- Exit codes: 0 answered / 2 timeout / 3 missing key / 4 API failure / 64 usage
  / 130, 143 signals. Use `--help` for usage.
