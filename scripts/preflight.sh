#!/usr/bin/env bash
# preflight — environment check to run once at the start of a session.
#
#   preflight.sh [repo]        # default $PWD
#
# Purpose: stop children from re-running `command -v` / `ls node_modules/.bin` /
# `ls .env*` every time. Lists missing items in one screen; exit is always 0.
#
# Usage (add one line to team-implement / team-review requests):
#   ~/.local/share/harness/bin/preflight.sh "$PWD"   # record the result under assumptions

set -uo pipefail

repo=${1:-$PWD}
cd "$repo" 2>/dev/null || {
  echo "MISS repo      $repo (directory does not exist)"
  exit 0
}

branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo 'no git')
printf '# preflight %s (%s)\n' "$repo" "$branch"

# worktree or clone (avoid cleaning up only one side)
if [[ -f .git ]]; then
  printf 'note worktree  %s\n' "$(sed -n 's/^gitdir: //p' .git)"
elif [[ -d .git ]]; then
  printf 'note clone     %s\n' "$(cd "$(git rev-parse --git-common-dir 2>/dev/null || echo .git)" && pwd)"
fi

for c in node pnpm npm npx tsc vitest jest eslint prettier jq gh glab; do
  if command -v "$c" >/dev/null 2>&1; then
    printf 'ok   %-8s %s\n' "$c" "$(command -v "$c")"
  elif [[ -x "node_modules/.bin/$c" ]]; then
    printf 'ok   %-8s node_modules/.bin/%s\n' "$c" "$c"
  else
    printf 'MISS %-8s\n' "$c"
  fi
done

if [[ -d node_modules ]]; then
  echo 'ok   node_modules'
else
  echo 'MISS node_modules → pnpm install --frozen-lockfile'
fi

envs=$(ls -1d .env* 2>/dev/null || true)
if [[ -n "$envs" ]]; then
  printf 'ok   env        %s\n' "$(tr '\n' ' ' <<< "$envs")"
else
  echo 'note env        none (commands needing DATABASE_URL etc. must prefix env)'
fi

dirty=$(git status --short 2>/dev/null | head -5)
if [[ -n "$dirty" ]]; then
  printf 'note dirty\n%s\n' "$dirty"
else
  echo 'ok   worktree clean'
fi
