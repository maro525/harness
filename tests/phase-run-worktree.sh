#!/bin/bash
# Tests for codex writable_roots in phase-run.sh (checks --dry-run commands only).
#
# Verifies: normal checkout uses only <repo>/.git; worktree uses its own gitdir and
# the common dir (when .git is a file); every root is an existing directory.
#
# Usage: tests/phase-run-worktree.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/scripts/phase-run.sh"
TMP=$(mktemp -d "/tmp/$(basename "$HARNESS").XXXXXX")
trap 'rm -rf "$TMP"' EXIT
fails=0

ok() { echo "ok   $1"; }
ng() {
  echo "NG   $1"
  fails=$((fails + 1))
}

check() { # name want got
  if [[ "$3" == "$2" ]]; then ok "$1"; else ng "$1（want=$2 got=$3）"; fi
}

# Extract writable_roots (JSON array body) from the --dry-run command line.
roots_of() { # repo-dir
  (cd "$1" && HARNESS="$HARNESS" bash "$SCRIPT" --phase=team-review \
    --task-file="$TMP/task.md" --runner=codex:test-model --dry-run 2>&1) |
    tr -d '\\"' | grep -o 'writable_roots=\[[^]]*\]' | head -1 | sed -e 's/^writable_roots=\[//' -e 's/\]$//'
}

touch "$TMP/task.md"
git init -q "$TMP/main"
git -C "$TMP/main" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$TMP/main" worktree add -q "$TMP/wt" -b wt-branch

main_git=$(cd "$TMP/main" && git rev-parse --absolute-git-dir)
wt_git=$(cd "$TMP/wt" && git rev-parse --absolute-git-dir)

check "normal checkout: only <repo>/.git" "$main_git" "$(roots_of "$TMP/main")"
check "worktree: own gitdir + common dir" "$wt_git,$main_git" "$(roots_of "$TMP/wt")"

for root in $(roots_of "$TMP/wt" | tr ',' ' '); do
  if [[ -d "$root" ]]; then ok "worktree root is a directory: $root"; else ng "worktree root is not a directory: $root"; fi
done

((fails == 0)) && echo "all pass" || echo "$fails failed"
exit $((fails > 0))
