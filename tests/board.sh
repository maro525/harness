#!/bin/bash
# Tests for `herdr-agent.sh board` using a fake herdr and temp dirs only.
#
# Board rules:
#   1. post keeps a numbered entry and delivers kind: board to all manager inboxes
#   2. --scope all also reaches bosses with an inbox
#   3. only active entries are listed (retired and expired hidden)
#   4. manager child requests include active entries; worker requests do not
#   5. board works without Herdr (only notifications fail)
#
# Usage: tests/board.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/scripts/herdr-agent.sh"
TMP=$(mktemp -d "/tmp/$(basename "$HARNESS").board.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
fails=0

export XDG_CACHE_HOME="$TMP/cache"
export XDG_DATA_HOME="$TMP/data"
export FAKE="$TMP/fake"
unset HERDR_PANE_ID HERDR_AGENT_NAME HERDR_WORKSPACE_ID HARNESS_SESSION_KEY SESSION_KEY
mkdir -p "$XDG_CACHE_HOME/harness/herdr-agents" "$FAKE/agents"
: > "$FAKE/log"

# --- fake herdr: board only sees workspace list / agent get / agent prompt ---
cat > "$TMP/herdr" <<'FAKE_HERDR'
#!/bin/bash
set -uo pipefail
echo "$*" >> "$FAKE/log"
case "${1:-}" in
  workspace)
    [[ "${2:-}" == "list" ]] && echo '{"result":{"workspaces":[]}}'
    exit 0
    ;;
  agent)
    case "${2:-}" in
      get)
        if [[ -f "$FAKE/agents/${3:-}" ]]; then
          printf '{"result":{"agent":{"name":"%s","agent_status":"%s"}}}\n' "$3" "$(cat "$FAKE/agents/$3")"
        else
          exit 1
        fi
        ;;
      prompt) exit 0 ;;
      *) exit 0 ;;
    esac
    ;;
  *) exit 0 ;;
esac
FAKE_HERDR
chmod +x "$TMP/herdr"
export PATH="$TMP:$PATH"

# --- fixture: one manager, one worker, one PM inbox ----------------------------
BOARD="$XDG_DATA_HOME/harness/board"
INBOX="$XDG_CACHE_HOME/harness/inbox"
: > "$FAKE/agents/manager-parent"
: > "$FAKE/agents/manager-repo-a"
: > "$FAKE/agents/orchestrate-x"
cat > "$XDG_CACHE_HOME/harness/herdr-agents/manager-parent.json" <<'JSON'
{"agent":"manager-parent","pane":"w1:p1","tab":"t1","kind":"claude","repo":"/home/dev/src","manager_repo":"/home/dev/src","depth":"0"}
JSON
cat > "$XDG_CACHE_HOME/harness/herdr-agents/manager-repo-a.json" <<'JSON'
{"agent":"manager-repo-a","pane":"w1:p2","tab":"t2","kind":"claude","repo":"/home/dev/src","manager_repo":"/home/dev/src","parent":"manager-parent","depth":"1"}
JSON
cat > "$XDG_CACHE_HOME/harness/herdr-agents/orchestrate-x.json" <<'JSON'
{"agent":"orchestrate-x","pane":"w1:p5","tab":"t5","kind":"claude","repo":"/tmp/repo-a","work":"orchestrate","boss":"manager-repo-a"}
JSON
mkdir -p "$INBOX/pm-repo-a/done"

run() { # <env...> -- args...
  local env=()
  while [[ "${1:-}" != "--" ]]; do env+=("$1"); shift; done
  shift
  env ${env[@]+"${env[@]}"} "$SCRIPT" "$@" 2>&1
}

expect() { # name pattern text
  local name=$1 pattern=$2 text=$3
  if grep -Eq -- "$pattern" <<<"$text"; then
    echo "ok   $name"
  else
    echo "FAIL $name (/$pattern/)"
    sed 's/^/     | /' <<<"$text"
    fails=$((fails + 1))
  fi
}

expect_not() { # name pattern text
  local name=$1 pattern=$2 text=$3
  if grep -Eq -- "$pattern" <<<"$text"; then
    echo "FAIL $name (found /$pattern/)"
    sed 's/^/     | /' <<<"$text"
    fails=$((fails + 1))
  else
    echo "ok   $name"
  fi
}

# 1. human posts: numbered entry + kind: board in manager inboxes
out=$(printf 'Use codex for new work until the claude tokens come back.\n' |
  run -- board post - --from human --scope managers)
expect "post prints the entry path" "BOARD=$BOARD/0001-[0-9]{8}-[0-9]{6}.md" "$out"
entry=$(sed -n 's/^BOARD=//p' <<<"$out")
expect "the entry records who and what it applies to" 'scope: managers' "$(cat "$entry")"
expect "the entry keeps the text" 'Use codex for new work' "$(cat "$entry")"
inbox=$(ls "$INBOX/manager-repo-a"/*.board.md 2>/dev/null | head -1)
(( $(wc -l < "$inbox") > 0 )) && echo "ok   the manager gets an inbox copy" ||
  { echo "FAIL no inbox copy for the manager"; fails=$((fails + 1)); }
expect "the copy says it is the board" 'kind: board' "$(cat "$inbox")"
expect "the copy points at the retire command" 'board retire 0001' "$(cat "$inbox")"
[[ -d "$INBOX/orchestrate-x" ]] &&
  { echo "FAIL a worker got a board copy"; fails=$((fails + 1)); } ||
  echo "ok   a worker gets no board copy"
[[ -d "$INBOX/pm-repo-a" && -z "$(ls "$INBOX/pm-repo-a"/*.board.md 2>/dev/null)" ]] &&
  echo "ok   managers only by default (the PM is skipped)" ||
  { echo "FAIL the PM got a managers-only copy"; fails=$((fails + 1)); }

# 2. list active instructions one per line
out=$(run -- board)
expect "list shows the id and the first line" '(^| )#0001 .*Use codex for new work' "$out"

# 3. --scope all also reaches PM inboxes; next id increments
out=$(printf 'Freeze deploys on Friday.\n' | run -- board post - --from human --scope all)
expect "the second entry gets the next id" "BOARD=$BOARD/0002-" "$out"
[[ -n "$(ls "$INBOX/pm-repo-a"/*.board.md 2>/dev/null)" ]] &&
  echo "ok   --scope all reaches the PM inbox" ||
  { echo "FAIL --scope all skipped the PM"; fails=$((fails + 1)); }

# 4. retired entries are inactive (file stays in retired/)
out=$(run -- board retire 0001)
expect "retire moves the entry" "RETIRED=$BOARD/retired/0001-" "$out"
out=$(run -- board)
expect_not "a retired entry is out of force" '#0001' "$out"
expect "a live entry stays" '#0002' "$out"
expect "retired keeps the history" '#0001 .*Use codex' "$(run -- board retired)"

# 5. entries past until are inactive
printf 'Temporary.\n' | run -- board post - --from human --until 2020-01-01 >/dev/null
out=$(run -- board)
expect_not "an expired entry is out of force" 'Temporary' "$out"
expect "the list counts what expired" '1 expired' "$out"

# 6. child manager requests include active entries; workers do not
printf 'Do the thing.\n' > "$TMP/req.md"
out=$(run HERDR_PANE_ID=w1:p9 -- delegate manager-repo-a "$TMP/req.md" --boss manager-parent --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
expect "a child manager is given the standing instruction" 'Freeze deploys on Friday' "$(cat "$request")"
expect "a child manager is told the board outlives the request" 'stay in force until retired' "$(cat "$request")"
out=$(run HERDR_PANE_ID=w1:p9 -- delegate orchestrate-x "$TMP/req.md" --boss manager-repo-a --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
expect_not "a worker is not given the board" 'Standing instructions from the board' "$(cat "$request")"

# 7. readable without Herdr (only notifications fail)
out=$(env PATH="/usr/bin:/bin" "$SCRIPT" board 2>&1)
expect "the board reads without a Herdr server" 'Freeze deploys on Friday' "$out"
out=$(env PATH="/usr/bin:/bin" "$SCRIPT" board 2>&1); code=$?
((code == 0)) && echo "ok   reading the board exits 0 without Herdr" ||
  { echo "FAIL exit $code without Herdr"; fails=$((fails + 1)); }

echo ""
if ((fails == 0)); then
  echo "all pass"
  exit 0
fi
echo "$fails failure(s)"
exit 1
