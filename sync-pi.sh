#!/bin/bash
# Sync the pi prompt templates and extensions between ~/.pi/agent and this
# repository.
#
#   ~/.pi/agent/prompts/{orchestrate,pm-mode}.md  <->  pi/prompts/
#   ~/.pi/agent/extensions/loop-guard/*.ts        <->  pi/extensions/loop-guard/
#   ~/.pi/agent/extensions/permissions/*.ts       <->  pi/extensions/permissions/
#
# ~/.pi/agent also holds pi's own configuration (AGENTS.md, settings.json,
# skills/, sessions/, the herdr integration and moshi's hooks), so this script
# names every file it owns and never walks the directory. The orchestrate prompt
# is a thin wrapper around ~/.agents/skills/orchestrate/SKILL.md, which
# sync-agents.sh distributes; the phase dispatch lives in
# $HARNESS_HOME/bin/phase-run.sh (sync-claude.sh). loop-guard stops a session
# that spins on one repeated tool call. permissions decides which bash commands
# run without asking, and it is distributed like any other extension because pi
# denies an unapproved command without a TTY: a missing allow entry is a failure
# rather than a prompt (see pi/README.md).
#
# After the sync it only WARNS about missing prerequisites. pi denies unapproved
# bash commands without a TTY, so an incomplete allowlist stops the orchestrator
# at its first phase-run.sh call — check the output.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$HOME/.pi/agent"
DEST="$SCRIPT_DIR/pi"

PI_PROMPTS=(orchestrate.md pm-mode.md)
# Distribution paths under ~/.pi/agent (PI_PROMPTS are bare names: checks/phases.sh
# matches those against pi/prompts/*.md).
PI_EXTENSIONS=(
  extensions/loop-guard/index.ts
  extensions/loop-guard/loop.ts
  extensions/permissions/index.ts
  extensions/permissions/learn.ts
  extensions/permissions/match.ts
  extensions/permissions/ops.ts
)
PI_FILES=("${PI_PROMPTS[@]/#/prompts/}" "${PI_EXTENSIONS[@]}")

AGENT_SKILLS=(startproject team-implement team-review deploy orchestrate pm-mode pm-start approval-watch)
AGENT_SKILLS_DIR="$HOME/.agents/skills"
PI_OWN_SKILLS="$HOME/.pi/agent/skills"
HARNESS_HOME="${HARNESS_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/harness}"
PHASE_RUN="$HARNESS_HOME/bin/phase-run.sh"

# shellcheck source=lib/sync-common.sh
source "$SCRIPT_DIR/lib/sync-common.sh"

# harness is mainly distributed from this repo, so -n copies repo → HOME by
# default (--to-repo reverses it).
SYNC_COMMON_DEFAULT_DIRECTION=repo-to-home
sync_common::parse_args "$(basename "$0")" \
  "Sync ~/.pi/agent/{${PI_FILES[*]// /,}} with this repository." "$@"
sync_common::show_header "$(basename "$0")"

# --- 1. HOME <-> repo (only the files this script owns) ----------------------
for name in "${PI_FILES[@]}"; do
  mkdir -p "$(dirname "$SOURCE/$name")" "$(dirname "$DEST/$name")"
  sync_common::sync_file "$SOURCE/$name" "$DEST/$name" "$name" || true
done

# --- 2. prerequisites (warn only; never block the sync) ----------------------
echo ""
echo "Prerequisites:"
for name in "${AGENT_SKILLS[@]}"; do
  if [[ -f "$AGENT_SKILLS_DIR/$name/SKILL.md" ]]; then
    echo "  ok    $AGENT_SKILLS_DIR/$name"
  else
    echo "  warn  missing $AGENT_SKILLS_DIR/$name — run: ./sync-agents.sh -n" >&2
  fi
done

if [[ -x "$PHASE_RUN" ]]; then
  echo "  ok    $PHASE_RUN"
else
  echo "  warn  missing $PHASE_RUN — run: ./sync-claude.sh -n" >&2
fi

# pi reads ~/.pi/agent/skills before ~/.agents/skills and keeps the first copy.
for name in "${AGENT_SKILLS[@]}"; do
  if [[ -e "$PI_OWN_SKILLS/$name" && ! -L "$PI_OWN_SKILLS/$name" ]]; then
    echo "  warn  $PI_OWN_SKILLS/$name shadows the synced skill (first match wins); remove the old copy" >&2
  fi
done

echo ""
echo "Done."
