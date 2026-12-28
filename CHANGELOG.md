# Changelog

## Unreleased

- Documentation, skills, commands, rules, and prompt layers rewritten in English.
- Machine-readable TASK_FILE and question-log tokens standardized in English
  (legacy Japanese tokens remain readable by the kanban parser).
- Shared scripts moved from `claude/scripts/` to `scripts/` and installed to
  `$HARNESS_HOME/bin/` (default `~/.local/share/harness/bin/`), with compatibility
  symlinks at `~/.claude/scripts/`.
- Phase map moved to `phase-map.conf.example` (runtime
  `~/.config/harness/phase-map.conf`).
- Added `install.sh` (`--dry-run`, `--doctor`, `--uninstall`) and `test.sh`.
- Added CI workflow, LICENSE, and CONTRIBUTING.
- Linear integration and the shared board are documented as optional modules.
- Fixed bash 3.2 compatibility in `checks/phases.sh` and `scripts/phase-run.sh`.
