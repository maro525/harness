#!/bin/bash
# herdr-cleanup.sh の worktree 判定のテスト。偽の herdr と一時ディレクトリだけで動かす。
#
# 規則:
#   1. 共通の managers worktree は「残す」。herdr-agent.sh manager が全 manager の
#      タブをそこに置くので、掃除の対象にしない（--apply でも消えない）
#   2. 記録の無い普通の worktree は従来どおり skip（unregistered）
#
# Usage: tests/herdr-cleanup.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/claude/scripts/herdr-cleanup.sh"
TMP=$(mktemp -d "/tmp/$(basename "$HARNESS").cleanup.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
fails=0

export XDG_CACHE_HOME="$TMP/cache" XDG_DATA_HOME="$TMP/data"
export HERDR_WORKTREE_ROOT="$TMP/wt"
unset HERDR_PANE_ID HERDR_AGENT_NAME HARNESS_SESSION_KEY SESSION_KEY
mkdir -p "$XDG_CACHE_HOME/harness/herdr-agents" "$XDG_DATA_HOME/harness/locks" \
  "$XDG_CACHE_HOME/harness/herdr-worktrees"

# --- 偽 herdr: 何も動いていない状態だけを返す --------------------------------------
cat > "$TMP/herdr" <<'FAKE_HERDR'
#!/bin/bash
case "$1 $2" in
  "status server") echo "status: running" ;;
  "agent list") echo '{"result":{"agents":[]}}' ;;
  "workspace list") echo '{"result":{"workspaces":[]}}' ;;
esac
exit 0
FAKE_HERDR
chmod +x "$TMP/herdr"
export PATH="$TMP:$PATH"

# --- worktree 2 本: managers（共有）と、記録の無い普通のブランチ -------------------
R="$TMP/repo"
git init -q "$R"
git -C "$R" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
mkdir -p "$HERDR_WORKTREE_ROOT/harness"
git -C "$R" worktree add -q -b managers "$HERDR_WORKTREE_ROOT/harness/managers"
git -C "$R" worktree add -q -b feature-x "$HERDR_WORKTREE_ROOT/nanco-next/feature-x"

out=$(bash "$SCRIPT" --worktrees --all-owners 2>&1); code=$?
expect() { # name pattern
  if grep -Eq -- "$2" <<<"$out"; then echo "ok   $1"; else echo "FAIL $1 (/$2/)"; fails=$((fails + 1)); fi
}
(( code == 0 )) && echo "ok   exit 0" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the shared managers worktree is kept, not offered for removal" 'keep +.*harness/managers +\(shared managers worktree\)'
expect "an unregistered worktree is still only skipped" 'skip +.*nanco-next/feature-x +\(unregistered'

# --- --apply でも消えない ---------------------------------------------------------
bash "$SCRIPT" --worktrees --all-owners --apply --yes >/dev/null 2>&1
if [[ -d "$HERDR_WORKTREE_ROOT/harness/managers" ]]; then
  echo "ok   --apply leaves the managers worktree alone"
else
  echo "FAIL --apply removed the managers worktree"; fails=$((fails + 1))
fi

echo
if (( fails == 0 )); then echo "all pass"; else echo "$fails failed"; fi
exit $(( fails > 0 ))
