# Glossary

Terms used throughout the harness documentation.

| Term | Meaning |
|---|---|
| **TASK_FILE** | Markdown file holding the full record of a task. Lives outside the repository at `~/.local/share/harness/tasks/{repo}/task-*.md`. |
| **tier** | Task size classification: `XS`, `S`, `M`, `L`, `XL`. Decides which phases run and which models are used. |
| **kind** | Task type: `feature`, `bug-fix`, `refactor`, `perf`, `docs`. Used for model lookup. |
| **phase** | One of `startproject`, `team-implement`, `team-review`, `deploy`. |
| **orchestrate** | The orchestrator. Creates the TASK_FILE, owns `## Meta` and `status:`, runs each phase, and handles gates. |
| **Gate 1 / Gate 2** | Human approval points: Gate 1 after the plan, Gate 2 before deploy. |
| **runner** | CLI + model specification passed to `phase-run.sh`, e.g. `claude:opus` or `pi:provider/model@high`. |
| **phase-map** | Configuration mapping `kind` / `tier` / `phase` to a runner (`~/.config/harness/phase-map.conf`, seeded from `phase-map.conf.example`). |
| **AI line** | `AI: {label} ({timestamp})` written directly under a heading to record which runner produced that section. |
| **label** | `{runner}/{model}` string identifying who executed a phase. Used to prove review independence. |
| **Herdr** | Terminal session/workspace manager used to launch and track agent sessions. Required for PM workflows. |
| **PM** | Session that talks to the human and delegates all technical work to managers. |
| **manager** | The PM's technical intermediary. Splits work into `orchestrate` / `architect` / `consult` and delegates to workers or child managers. Does not answer technical questions itself. |
| **worker** | Session that performs the actual work inside the target repository or a worktree. |
| **delegate** | Asynchronous hand-off to a child session; the result arrives in the manager's inbox. |
| **ask** | Synchronous request to another session; the answer returns on stdout. |
| **inbox** | File-based report queue for a boss, under `~/.cache/harness/inbox/<boss>/`. |
| **board** | Optional shared instruction board for all managers (`docs/optional/board.md`). |
| **external-review** | Independent review or design consultation with a different model family. |
| **worktree** | Git worktree used to isolate parallel work; Herdr places them under `~/.herdr/worktrees/`. |
| **lock** | Per-repository + issue lease that prevents two runners from working on the same task. |
| **question protocol** | `### QUESTIONS` section a phase returns when it cannot ask interactively; answered via `--answers-file`. |
| **RESULT / SECTION** | Final message format of every phase: structured summary + verbatim section written to the TASK_FILE. |
