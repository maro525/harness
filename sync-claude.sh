#!/bin/bash
# Sync the harness files for Claude Code and the shared runtime.
#
#   ~/.claude/{commands,rules,hooks,skills/manager}  <->  claude/
#   $HARNESS_HOME/bin/<script>                        <->  scripts/
#   $HARNESS_HOME/repo                                <-  this checkout's path
#   $HARNESS_CONFIG_DIR/phase-map.conf                <-  phase-map.conf.example (first run only)
#   ~/.claude/scripts/<script>                        ->  $HARNESS_HOME/bin/<script> (compat symlinks)
#
# HARNESS_HOME defaults to ${XDG_DATA_HOME:-$HOME/.local/share}/harness.
# HARNESS_CONFIG_DIR defaults to ${XDG_CONFIG_HOME:-$HOME/.config}/harness.
#
# ~/.claude is shared with the dotfiles repo, so this script names every file
# it owns and never walks a whole directory. The dotfiles side excludes the
# same names in its sync-claude.sh — keep the two lists in step when adding or
# removing a file here. skills/ IS walked (per skill directory), so every skill
# listed here (skills/<name>/SKILL.md) needs <name> in the dotfiles side's
# SKILL_EXCLUDES.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$HOME/.claude"
DEST="$SCRIPT_DIR/claude"
HARNESS_HOME="${HARNESS_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/harness}"
HARNESS_BIN="$HARNESS_HOME/bin"
HARNESS_CONFIG_DIR="${HARNESS_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/harness}"

HARNESS_FILES=(
  commands/orchestrate.md
  commands/startproject.md
  commands/team-implement.md
  commands/team-review.md
  commands/deploy.md
  rules/adaptive-execution.md
  rules/tool-routing.md
  hooks/agent-router.py
  skills/manager/SKILL.md
)

# shellcheck source=lib/sync-common.sh
source "$SCRIPT_DIR/lib/sync-common.sh"

# harness is mainly distributed from this repo, so -n copies repo → HOME by
# default (--to-repo reverses it). The lib default stays HOME → repo for dotfiles.
SYNC_COMMON_DEFAULT_DIRECTION=repo-to-home
sync_common::parse_args "$(basename "$0")" "Sync the harness files under ~/.claude and the runtime bin/scripts with this repository." "$@"
sync_common::show_header "$(basename "$0")"

# --- 1. ~/.claude files owned by harness ------------------------------------
for rel in "${HARNESS_FILES[@]}"; do
  mkdir -p "$(dirname "$SOURCE/$rel")" "$(dirname "$DEST/$rel")"
  sync_common::sync_file "$SOURCE/$rel" "$DEST/$rel" "$rel" || true
done

# --- 2. shared runtime scripts: scripts/ <-> $HARNESS_HOME/bin --------------
mkdir -p "$HARNESS_BIN" "$SCRIPT_DIR/scripts"
for repo_file in "$SCRIPT_DIR"/scripts/*; do
  [[ -f "$repo_file" ]] || continue
  name=$(basename "$repo_file")
  sync_common::sync_file "$HARNESS_BIN/$name" "$repo_file" "bin/$name" || true
done

# Keep scripts executable on both sides however they got there (a checkout
# with core.fileMode=false, a copy from a non-executable source, ...).
for repo_file in "$SCRIPT_DIR"/scripts/*; do
  [[ -f "$repo_file" ]] || continue
  name=$(basename "$repo_file")
  case "$name" in
    *.sh|*.py)
      chmod 755 "$repo_file"
      [[ -f "$HARNESS_BIN/$name" ]] && chmod 755 "$HARNESS_BIN/$name"
      ;;
  esac
done

# --- 3. repo pointer + phase-map config -------------------------------------
mkdir -p "$HARNESS_HOME" "$HARNESS_CONFIG_DIR"
printf '%s\n' "$SCRIPT_DIR" >"$HARNESS_HOME/repo"
if [[ ! -f "$HARNESS_CONFIG_DIR/phase-map.conf" ]]; then
  cp "$SCRIPT_DIR/phase-map.conf.example" "$HARNESS_CONFIG_DIR/phase-map.conf"
  echo "  seed  $HARNESS_CONFIG_DIR/phase-map.conf (from phase-map.conf.example)"
else
  echo "  keep  $HARNESS_CONFIG_DIR/phase-map.conf"
fi

# --- 4. compatibility symlinks: ~/.claude/scripts/<name> -> $HARNESS_HOME/bin
mkdir -p "$HOME/.claude/scripts"
for repo_file in "$SCRIPT_DIR"/scripts/*; do
  [[ -f "$repo_file" ]] || continue
  name=$(basename "$repo_file")
  if [[ -e "$HARNESS_BIN/$name" || -L "$HARNESS_BIN/$name" ]]; then
    ln -sfn "$HARNESS_BIN/$name" "$HOME/.claude/scripts/$name"
  fi
done

# --- 5. consistency checks (warn only) --------------------------------------
if [[ -f "$SCRIPT_DIR/checks/crossrefs.sh" ]]; then
  bash "$SCRIPT_DIR/checks/crossrefs.sh" ||
    echo "Warning: cross-repo reference check failed (see NG above)" >&2
fi
if [[ -f "$SCRIPT_DIR/checks/phases.sh" ]]; then
  bash "$SCRIPT_DIR/checks/phases.sh" ||
    echo "Warning: phase consistency check failed (align docs/phase-contract.md and the 3 definitions)" >&2
fi
if [[ -f "$SCRIPT_DIR/checks/worktrees.sh" ]]; then
  bash "$SCRIPT_DIR/checks/worktrees.sh" ||
    echo "Warning: worktree path check failed (use ~/.herdr/worktrees/{repo}/{branch})" >&2
fi

echo ""
echo "Done."
