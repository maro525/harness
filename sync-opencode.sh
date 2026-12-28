#!/bin/bash
# Sync the harness files under ~/.config/opencode with this repository.
#
# ~/.config/opencode may also hold your own configuration, so this script names
# every file it owns and never walks the whole directory.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$HOME/.config/opencode"
DEST="$SCRIPT_DIR/opencode"

HARNESS_FILES=(
  AGENTS.md
  commands/orchestrate.md
  commands/startproject.md
  commands/team-implement.md
  commands/team-review.md
  commands/deploy.md
  agents/startproject.md
  agents/team-implement.md
  agents/team-review.md
  agents/deploy.md
)

# shellcheck source=lib/sync-common.sh
source "$SCRIPT_DIR/lib/sync-common.sh"

# harness is mainly distributed from this repo, so -n copies repo → HOME by
# default (--to-repo reverses it). The lib default stays HOME → repo for dotfiles.
SYNC_COMMON_DEFAULT_DIRECTION=repo-to-home
sync_common::parse_args "$(basename "$0")" "Sync the harness files under ~/.config/opencode with this repository." "$@"
sync_common::show_header "$(basename "$0")"

for rel in "${HARNESS_FILES[@]}"; do
  mkdir -p "$(dirname "$SOURCE/$rel")" "$(dirname "$DEST/$rel")"
  sync_common::sync_file "$SOURCE/$rel" "$DEST/$rel" "$rel" || true
done

# Optional cross-repo check (only runs when DOTFILES is set; warn only).
if [[ -n "${DOTFILES:-}" && -f "$SCRIPT_DIR/checks/crossrefs.sh" ]]; then
  bash "$SCRIPT_DIR/checks/crossrefs.sh" ||
    echo "Warning: cross-repo reference check failed (see NG above)" >&2
fi

echo ""
echo "Done."
