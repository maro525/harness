#!/bin/bash
# worktree check — keep child worktrees in one place.
#
# Background: relative `git worktree add ../repo-task` creates worktrees outside
# ~/.herdr/worktrees, where herdr-cleanup.sh cannot find them. Flag relative paths
# in instructions as NG.
#
#   1. `git worktree add` in agents/skills, claude/commands, claude/rules, docs must use
#      $HOME / ~ / an absolute path
#   2. list linked worktrees outside ~/.herdr/worktrees (warn only)
#
# Usage: checks/worktrees.sh
# Exit: 0 = ok (even with unmanaged worktrees) / 1 = relative path in instructions

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
fail=0

texts=(
  "$HARNESS/agents/skills"
  "$HARNESS/claude/commands"
  "$HARNESS/claude/rules"
  "$HARNESS/docs"
)

hits=$(grep -rn 'git worktree add' "${texts[@]}" 2>/dev/null || true)
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  arg=${line#*git worktree add}
  case "$arg" in
    *'$HOME'* | *'~/'* | *'/.herdr/worktrees'* | *'/home/'* ) ;;
    *)
      echo "NG: instructions create a worktree with a relative path (fix to ~/.herdr/worktrees/{repo}/{branch})" >&2
      echo "    $line" >&2
      fail=1
      ;;
  esac
done <<< "$hits"

root="$HOME/.herdr/worktrees"
found=0
list=""
for gitfile in "$HOME"/src/*/.git "$HOME"/src/*/*/.git "$HOME"/test/*/.git; do
  [[ -f "$gitfile" ]] || continue
  wt=${gitfile%/.git}
  case "$wt" in
    "$root"/*) continue ;;
  esac
  found=$((found + 1))
  list+="$wt"$'\t'"$(sed -n 's/^gitdir: //p' "$gitfile")"$'\n'
done
if [[ $found -gt 0 ]]; then
  # Show the 10 newest (older ones are summarized)
  while IFS=$'\t' read -r wt gitdir; do
    echo "warn: unmanaged worktree ${wt/#$HOME/~} ($gitdir)"
  done < <(printf '%s' "$list" | while IFS=$'\t' read -r wt gitdir; do
    [[ -n "$wt" ]] && printf '%s\t%s\t%s\n' "$(stat -c %Y "$wt" 2>/dev/null || echo 0)" "$wt" "$gitdir"
  done | sort -rn | head -10 | cut -f2-)
  echo "warn: $found unmanaged worktrees. They are invisible to herdr-cleanup.sh; remove them or move under ~/.herdr/worktrees."
else
  echo "worktrees: ok (no worktrees outside ~/.herdr/worktrees)"
fi

if [[ $fail -eq 0 ]]; then
  echo "worktrees: ok (worktree paths in instructions are fixed)"
  exit 0
fi
exit 1
