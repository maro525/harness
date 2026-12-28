#!/bin/bash
# Fixture tests for harness-status.py. Never touch real records; only temp dirs.
# Usage: tests/harness-status.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/scripts/harness-status.py"
TMP=$(mktemp -d "/tmp/$(basename "$HARNESS").XXXXXX")
trap 'rm -rf "$TMP"' EXIT
fails=0

export XDG_CACHE_HOME="$TMP/cache" XDG_DATA_HOME="$TMP/data" HERDR_WORKTREE_ROOT="$TMP/wt"
export HARNESS_STATUS_HERDR="$TMP/no-such-herdr" HARNESS_CHECKS_DIR="$TMP/checks"
C="$XDG_CACHE_HOME/harness"; D="$XDG_DATA_HOME/harness"
mkdir -p "$C/herdr-agents" "$C/inbox/boss-a/done" "$D/locks" "$D/tasks/repo-a" "$D/tasks/repo-b" "$TMP/wt/repo-a/br" "$TMP/checks"

now=$(date +%s)
echo '{"agent":"s1","repo":"'"$TMP"'/wt/repo-a/br"}' > "$C/herdr-agents/s1.json"
echo '{broken' > "$C/herdr-agents/bad.json"
printf 'key=repo-a-live\nrunner=pi\ncwd=/x/elsewhere\nttl=45m\nupdated_epoch=%s\n' "$now" > "$D/locks/repo-a-live.lock"
printf 'key=repo-a-old\nrunner=pi\ncwd=/x/elsewhere\nttl=45m\nupdated_epoch=%s\n' "$((now - 99999))" > "$D/locks/repo-a-old.lock"
: > "$D/locks/repo-a-old.lock.guard"
printf '# Task: X-1 - heading content\n\n## Meta\n- status: implementing\n- runner: codex\n' > "$D/tasks/repo-a/task-X-1.md"
printf '# Task: X-4 - has an AI line\n\n## Meta\n- status: reviewing\n- runner: codex\n\n## team-implement\nAI: claude/sonnet (2026-12-23 14:21)\n' > "$D/tasks/repo-a/task-X-4.md"
printf '## Meta\n- status: done\n' > "$D/tasks/repo-b/task-X-2.md"
: > "$C/inbox/boss-a/r1.md"; : > "$C/inbox/boss-a/r2.md"; : > "$C/inbox/boss-a/done/old.md"
mkdir -p "$D/board/retired"
printf 'id: 0001\nfrom: human\nat: 2026-12-21T14:05:00+09:00\nscope: managers\n\nUse codex for new work.\n' > "$D/board/0001-20261221-140500.md"
printf 'id: 0002\nfrom: human\nat: 2026-12-01T14:05:00+09:00\nscope: managers\nuntil: 2020-01-01\n\nOld.\n' > "$D/board/0002-20261201-140500.md"
printf 'id: 0003\nfrom: human\nat: 2026-12-01T14:05:00+09:00\nscope: managers\n\nRetired.\n' > "$D/board/retired/0003-20261201-140600.md"
printf '#!/bin/bash\nexit 0\n' > "$TMP/checks/crossrefs.sh"
printf '#!/bin/bash\necho "NG: broken"; exit 1\n' > "$TMP/checks/phases.sh"
printf '#!/bin/bash\necho "skip: nothing"; exit 0\n' > "$TMP/checks/worktrees.sh"

out=$(python3 -I "$SCRIPT" 2>&1); code=$?

expect() { # name pattern
  if grep -Eq -- "$2" <<<"$out"; then echo "ok   $1"; else echo "FAIL $1 (/$2/)"; fails=$((fails + 1)); fi
}
(( code == 0 )) && echo "ok   exit 0" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "herdr unreachable is unavailable, not stopped" '■ Herdr +unavailable'
expect "sessions: broken record and unknown liveness" 'Session records +2 items'
expect "locks: guard not counted, expired detected" 'Locks +2 items \(expired 1, live 1\)'
expect "tasks: counts all, lists active only" 'Task files +3 items / active 2'
expect "task line shows the H1 content, not only the file name" 'implementing +X-1 - heading content'
expect "task line carries the runner when there is no AI: line" 'X-1 - heading content +\[repo-a\] +ai=codex'
expect "the last AI: line wins and its date is dropped" 'X-4 - has an AI line +\[repo-a\] +ai=claude/sonnet'
expect "worktree in use by a record" 'Worktrees +1 items \(in-use 1\)'
expect "inbox counts unread, ignores done/" 'unread 2 items'
expect "board lists what is in force" '■ Board +1 active'
expect "board shows the first line" 'Use codex for new work'
expect "board counts what expired" '\(expired 1\)'
if grep -Eq 'Retired|Old\.' <<<"$out"; then
  echo "FAIL board ignores retired and expired entries"; fails=$((fails + 1))
else
  echo "ok   board ignores retired and expired entries"
fi
expect "checks distinguish ok / fail / skip" 'Checks +(skip 1|passed 1|failed 1)(, (skip 1|passed 1|failed 1)){2}'
expect "check failure shows NG line" 'failed +phases +NG: broken'

out=$(python3 -I "$SCRIPT" --repo repo-b --no-checks 2>&1)
expect "--repo filters tasks" 'Task files +1 items / active 0'

# --- round 2: review regressions ---
printf '## Meta\n- status:\n- branch: x\n## team-implement\n- status: implementing\n' > "$D/tasks/repo-b/task-X-3.md"
out=$(python3 -I "$SCRIPT" --repo repo-b --all --no-checks 2>&1)
expect "empty status is missing, not the next line" 'missing'
expect "status outside ## Meta is ignored" 'active 0'
expect "task without an H1 still shows the file name" 'task-X-3\.md'

out=$(HARNESS_STATUS_HERDR_TIMEOUT= HARNESS_STATUS_CHECK_TIMEOUT=abc python3 -I "$SCRIPT" --no-checks 2>&1); code=$?
(( code == 0 )) && echo "ok   bad timeout env does not abort" || { echo "FAIL bad timeout env exit $code"; fails=$((fails + 1)); }
expect "bad timeout env still prints sections" 'Inbox'

cat > "$TMP/fake-herdr" <<'FAKE'
#!/bin/bash
case "$1 $2" in
  "status server") echo "status: running" ;;
  "agent list") echo "$FAKE_AGENTS" ;;
esac
FAKE
chmod +x "$TMP/fake-herdr"
export HARNESS_STATUS_HERDR="$TMP/fake-herdr"
out=$(FAKE_AGENTS='{"result":{"agents":null}}' python3 -I "$SCRIPT" --no-checks 2>&1)
expect "agents:null degrades to unavailable and keeps other sections" '■ Herdr +running \(agent list unavailable'
expect "agents:null still prints inbox" '■ Inbox'
A='{"result":{"agents":[{"name":"a1","agent_status":"working","cwd":"'"$TMP"'/wt/repo-a/br"},{"name":"b1","agent_status":"idle","cwd":"/x/repo-b"}]}}'
out=$(FAKE_AGENTS="$A" python3 -I "$SCRIPT" --repo repo-a --no-checks 2>&1)
expect "--repo narrows herdr agents" 'Herdr +running / named agents 1'
out=$(FAKE_AGENTS="$A" python3 -I "$SCRIPT" --all --no-checks 2>&1)
expect "--all lists non-working agents" 'idle +b1'
out=$(FAKE_AGENTS=$'{"result":{"agents":[{"name":"e\u001b[2Jx","agent_status":"idle","cwd":""}]}}' python3 -I "$SCRIPT" --all --no-checks 2>&1)
if grep -q $'\033' <<<"$out"; then echo "FAIL control chars stripped"; fails=$((fails + 1)); else echo "ok   control chars stripped"; fi

# --- round 3: storage and repo name parity with task-file.sh ---
export HARNESS_STATUS_HERDR="$TMP/no-such-herdr"
R="$TMP/src/My Repo.x"; git init -q "$R"
E="$TMP/env"; mkdir -p "$E/tasks/My-Repo.x-123" "$E/tasks/other" "$E/locks"
printf '%s' "$R/.git" > "$E/tasks/My-Repo.x-123/.origin"
printf '## Meta\n- status: planning\n' > "$E/tasks/My-Repo.x-123/task-Y-1.md"
printf '## Meta\n- status: planning\n' > "$E/tasks/other/task-Y-2.md"
printf 'key=My-Repo.x-env\nrunner=pi\ncwd=%s\nttl=45m\nupdated_epoch=%s\n' "$TMP" "$now" > "$E/locks/k-env.lock"
printf 'key=k-else\nrunner=pi\ncwd=/nowhere/else\nttl=45m\nupdated_epoch=%s\n' "$now" > "$E/locks/k-else.lock"
out=$(HARNESS_TASKS_DIR="$E/tasks" python3 -I "$SCRIPT" --no-checks 2>&1)
expect "HARNESS_TASKS_DIR is honored; locks follow its sibling" 'Locks +2 items'
out=$(HARNESS_TASKS_DIR="$E/tasks" HARNESS_LOCKS_DIR="$E/locks" python3 -I "$SCRIPT" --repo My-Repo.x --no-checks 2>&1)
expect "HARNESS_LOCKS_DIR + repo key from git common dir (sanitized)" 'Locks +1 items'
expect "bucket with hash suffix maps back to repo key" 'Task files +1 items / active 1'

# checks timeout is unavailable
printf '#!/bin/bash\nsleep 5\n' > "$TMP/checks/crossrefs.sh"
out=$(HARNESS_STATUS_CHECK_TIMEOUT=1 python3 -I "$SCRIPT" 2>&1)
expect "check timeout is unavailable" 'unavailable.*crossrefs|crossrefs.*unavailable|unavailable 1'

# strip newlines and tabs from output
out=$(FAKE_AGENTS=$'{"result":{"agents":[{"name":"a\\nFAKE","agent_status":"idle","cwd":""}]}}' HARNESS_STATUS_HERDR="$TMP/fake-herdr" python3 -I "$SCRIPT" --all --no-checks 2>&1)
if grep -q '^FAKE' <<<"$out"; then echo "FAIL newline injection"; fails=$((fails + 1)); else echo "ok   newline injection stripped"; fi

# --- round 4: consult cwd / non-ASCII repo key / installed checks ---
export HARNESS_STATUS_HERDR="$TMP/no-such-herdr"
mkdir -p "$TMP/cache4/harness/herdr-consult"
printf '{"agent":"cons1","cwd":"%s/wt/repo-c/br"}' "$TMP" > "$TMP/cache4/harness/herdr-consult/cons1.json"
out=$(XDG_CACHE_HOME="$TMP/cache4" python3 -I "$SCRIPT" --repo repo-c --no-checks 2>&1)
expect "consult record cwd maps to repo" 'Session records +1 items'
K="$TMP/src/éé"; git init -q "$K"
out=$(python3 -I - <<PY
import importlib.util
spec = importlib.util.spec_from_file_location("hs", "$SCRIPT"); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.repo_key("$K"), m.repo_key("$R"), repr(m.repo_key("/no/such")))
PY
)
[[ "$out" == "---- My-Repo.x ''" ]] && echo "ok   repo key comes from task-file.sh" || { echo "FAIL repo key: $out"; fails=$((fails + 1)); }

mkdir -p "$TMP/home5/.local/share/harness/bin" "$TMP/home5/checks"
cp "$SCRIPT" "$TMP/home5/.local/share/harness/bin/"
out=$(HOME="$TMP/home5" HARNESS_CHECKS_DIR= python3 -I "$TMP/home5/.local/share/harness/bin/harness-status.py" 2>&1)
expect "installed copy does not pick an incomplete ~/checks" 'Checks +unavailable'

# --- round 5: post-design-change regressions ---
# read-only: unknown repo must not create a bucket
ls "$D/tasks" > "$TMP/before.txt"
python3 -I "$SCRIPT" --repo anything --no-checks >/dev/null 2>&1
ls "$D/tasks" | cmp -s - "$TMP/before.txt" && echo "ok   status creates no bucket" || { echo "FAIL status created a bucket"; fails=$((fails + 1)); }
# lock ownership comes from the key prefix, not cwd
out=$(python3 -I "$SCRIPT" --repo repo-a --no-checks 2>&1)
expect "lock belongs to repo by key prefix, not cwd" 'Locks +2 items'
out=$(python3 -I "$SCRIPT" --repo repo-b --no-checks 2>&1)
expect "lock of another repo not counted" 'Locks +0 items'
# waiting-gate is listed by default
printf '## Meta\n- status: waiting-gate1\n' > "$D/tasks/repo-a/task-X-gate.md"
out=$(python3 -I "$SCRIPT" --repo repo-a --no-checks 2>&1)
expect "waiting-gate is listed by default" 'waiting-gate1 +task-X-gate.md'
# bad UTF-8 only marks that file invalid; others still show
printf '## Meta\n- status: \xff\xfe\n' > "$D/tasks/repo-a/task-X-bad.md"
printf 'key=repo-a-bad\n\xff\xfe\n' > "$D/locks/repo-a-bad.lock"
out=$(python3 -I "$SCRIPT" --repo repo-a --no-checks 2>&1)
expect "bad UTF-8 task is per-file" 'Task files +[0-9]+ items / active [1-9]'
expect "bad UTF-8 lock is per-file" 'Locks +3 items'
rm -f "$D/tasks/repo-a/task-X-bad.md" "$D/locks/repo-a-bad.lock"
# agent without cwd is not counted under --repo
out=$(FAKE_AGENTS='{"result":{"agents":[{"name":"nocwd","agent_status":"working"}]}}' HARNESS_STATUS_HERDR="$TMP/fake-herdr" python3 -I "$SCRIPT" --repo harness --no-checks 2>&1)
expect "agent without cwd is not attributed to --repo" 'named agents 0'
# consult records in a worktree subdirectory count as in-use
mkdir -p "$TMP/wt/repo-c/br/sub" "$TMP/cache6/harness/herdr-consult"
printf '{"agent":"c6","cwd":"%s/wt/repo-c/br/sub"}' "$TMP" > "$TMP/cache6/harness/herdr-consult/c6.json"
out=$(XDG_CACHE_HOME="$TMP/cache6" python3 -I "$SCRIPT" --repo repo-c --no-checks 2>&1)
expect "subdirectory record keeps worktree in-use" 'Worktrees +1 items \(in-use 1\)'
# installed copy must not pick up an unrelated ~/checks
for n in crossrefs phases worktrees; do printf '#!/bin/bash\necho SHOULD-NOT-RUN\n' > "$TMP/home5/checks/$n.sh"; done
out=$(HOME="$TMP/home5" HARNESS_CHECKS_DIR= python3 -I "$TMP/home5/.local/share/harness/bin/harness-status.py" 2>&1)
if grep -q 'SHOULD-NOT-RUN\|Checks +passed' <<<"$out"; then echo "FAIL installed copy ran ~/checks"; fails=$((fails + 1)); else echo "ok   installed copy ignores complete ~/checks"; fi

python3 -I "$SCRIPT" --help >/dev/null 2>&1 && echo "ok   --help" || { echo "FAIL --help"; fails=$((fails + 1)); }
(( fails == 0 )) && echo "all passed" || echo "$fails failed"
exit $(( fails > 0 ))
