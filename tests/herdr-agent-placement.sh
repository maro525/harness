#!/bin/bash
# Placement tests for herdr-agent.sh (manager and worker) with a fake herdr.
#
# Manager rules:
#   1. no session identity -> exit 2
#   2. new manager runs as a tab in the shared managers worktree
#   2b. --topology/--workspace are rejected for managers
#   3. taken names get a suffix in the same worktree
#   4. the same session reuses its manager
#   5. --label selects the subject even outside the repo (not truncated)
#   6. old checkout managers outside the root are not adopted
#
# Worker rules:
#   7. free checkout -> tab
#   8. working/blocked worker -> worktree feature/<name>
#   9. idle/done tabs and managers do not occupy the checkout
#
# Usage: tests/herdr-agent-placement.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/scripts/herdr-agent.sh"
TMP=$(cd "$(mktemp -d "/tmp/$(basename "$HARNESS").XXXXXX")" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
fails=0

export XDG_CACHE_HOME="$TMP/cache"
export FAKE="$TMP/fake"
export HARNESS_MANAGER_ROOT="$TMP/src-root"
MANAGERS="$FAKE/wt/managers"
# Even inside Herdr, tests decide the session
unset HERDR_PANE_ID HERDR_AGENT_NAME HERDR_WORKSPACE_ID HARNESS_SESSION_KEY SESSION_KEY
mkdir -p "$XDG_CACHE_HOME" "$FAKE/agents" "$FAKE/wt" "$HARNESS_MANAGER_ROOT"
: > "$FAKE/log"
git init -q "$HARNESS_MANAGER_ROOT/harness"

# --- fake herdr: state lives only under $FAKE --------------------------------
cat > "$TMP/herdr" <<'FAKE_HERDR'
#!/bin/bash
# Minimal herdr: logs argv to $FAKE/log and returns results.
# agents/<name> contains agent_status (idle / working / blocked / done).
set -uo pipefail
echo "$*" >> "$FAKE/log"
n=0
[[ -f "$FAKE/seq" ]] && n=$(cat "$FAKE/seq")
bump() { n=$((n + 1)); echo "$n" > "$FAKE/seq"; }

case "${1:-}" in
  workspace)
    case "${2:-}" in
      list) cat "$FAKE/workspaces" 2>/dev/null || echo '{"result":{"workspaces":[]}}' ;;
      create) bump; printf '{"result":{"workspace":{"workspace_id":"w%d"},"tab":{"tab_id":"t%d"},"root_pane":{"pane_id":"w%d:p1"}}}\n' "$n" "$n" "$n" ;;
      *) exit 0 ;;
    esac
    ;;
  tab)
    case "${2:-}" in
      create) bump; printf '{"result":{"tab":{"tab_id":"t%d"},"root_pane":{"pane_id":"w1:p%d"}}}\n' "$n" "$n" ;;
      *) exit 0 ;;
    esac
    ;;
  worktree)
    label=""; 
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --label) label=$2; shift 2 ;;
        *) shift ;;
      esac
    done
    bump
    mkdir -p "$FAKE/wt/$label"
    if [[ "$label" == managers ]]; then
      printf '{"result":{"workspaces":[{"workspace_id":"w%d","label":"managers","worktree":{"is_linked_worktree":true,"checkout_path":"%s"}}]}}\n' \
        "$n" "$FAKE/wt/managers" > "$FAKE/workspaces"
    fi
    printf '{"result":{"workspace":{"workspace_id":"w%d","identity_cwd":"%s"},"tab":{"tab_id":"t%d"},"root_pane":{"pane_id":"w%d:p1"}}}\n' \
      "$n" "${FAKE}/wt/${label}" "$n" "$n"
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
      start) : > "$FAKE/agents/${3:-}"; echo idle > "$FAKE/agents/${3:-}"; exit 0 ;;
      read) echo ready ;;
      *) exit 0 ;;
    esac
    ;;
  pane)
    # Empty cwd makes the script skip pane run and sleep.
    [[ "${2:-}" == "get" ]] && echo '{"result":{"pane":{"cwd":""}}}'
    exit 0
    ;;
  *) exit 0 ;;
esac
FAKE_HERDR
chmod +x "$TMP/herdr"
export PATH="$TMP:$PATH"

# --- repository fixture ------------------------------------------------------
REPO="$TMP/repo-a"
mkdir -p "$REPO"
git -C "$REPO" init -q
git -C "$REPO" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init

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

# 1. no identity: create nothing, exit 2
out=$(run HARNESS_SESSION_PROC=0 -- manager --plan); code=$?
((code == 2)) && echo "ok   manager exits 2 without a session" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "manager refuses to guess a session" 'no session identity' "$out"

# 2a. explicit --session works without a pane (location: managers worktree)
out=$(cd "$REPO" && run HARNESS_SESSION_PROC=0 -- manager --plan --session chat-7f3a)
expect "explicit session works without a pane" "PLAN name=manager-repo-a topology=tab workspace=managers" "$out"

# 2b. --explain creates nothing and shows what it saw
tabs_before=$(grep -c 'tab create\|worktree create' "$FAKE/log")
out=$(run HARNESS_SESSION_PROC=0 -- manager --explain); code=$?
((code == 0)) && echo "ok   explain exits 0" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "explain: no identity found" 'SESSION=[(]none[)]' "$out"
expect "explain: says the lookup was off" 'SOURCE=off' "$out"
tabs_after=$(grep -c 'tab create\|worktree create' "$FAKE/log")
((tabs_after == tabs_before)) && echo "ok   explain created nothing" || { echo "FAIL explain created something"; fails=$((fails + 1)); }

# 3. start from inside a repo still lands in the shared managers worktree
tabs_before=$(grep -c 'tab create' "$FAKE/log")
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager)
expect "manager starts in the shared worktree" "REPO=$MANAGERS" "$out"
expect "manager gets a tab" 'TOPOLOGY=tab' "$out"
expect "manager creates the shared worktree" 'worktree create .*--branch managers --label managers' "$(cat "$FAKE/log")"
expect "manager is pinned to the shared workspace" 'tab create .*--label manager-repo-a --workspace w1 ' "$(cat "$FAKE/log")"
expect "manager is named after the repo" 'MANAGER=manager-repo-a' "$out"
expect "manager reports started" 'STATE=started' "$out"

# 4. same session reuses its manager
ws=$(grep -c ' create ' "$FAKE/log")
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager)
expect "same session reuses" 'STATE=reused' "$out"
(( $(grep -c ' create ' "$FAKE/log") == ws )) && echo "ok   no extra workspace for the same session" ||
  { echo "FAIL another workspace"; fails=$((fails + 1)); }

# 5. different session: suffixed name, same worktree (no new worktree)
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p2 -- manager --plan)
expect "second session gets a suffixed name" 'PLAN name=manager-repo-a-[0-9a-f]{4} topology=tab' "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p2 -- manager)
expect "second manager starts" 'STATE=started' "$out"
expect "second manager is in the shared worktree" "REPO=$MANAGERS" "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p2 -- manager)
expect "second session reuses its own" 'STATE=reused' "$out"
expect "only one managers worktree is created" '^1$' "$(grep -c '^worktree create' "$FAKE/log")"

# 6. --label selects the name regardless of repo
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p4 -- manager --plan --label nanco-ads)
expect "an explicit label names the manager" 'PLAN name=manager-nanco-ads topology=tab' "$out"
expect "the label does not move the manager out of the root" "workspace=managers" "$out"
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p4 -- manager --plan --label Nanco_Hp)
expect "a label is normalized like a repository name" 'PLAN name=manager-nanco-hp' "$out"
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p4 -- manager --label nanco-ads)
expect "the label works outside a repository" 'MANAGER=manager-nanco-ads' "$out"
expect "the PM mirrors the label" 'PM=pm-nanco-ads' "$out"
expect "the labelled manager is in the shared worktree" "REPO=$MANAGERS" "$out"
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p4 -- manager --label nanco-ads)
expect "the labelled manager is reused" 'STATE=reused' "$out"
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p5 -- manager --plan --label nanco-ads)
expect "a taken label still gets a suffix" 'PLAN name=manager-nanco-ads-[0-9a-f]{4}' "$out"
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p6 -- manager --plan --label aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa); code=$?
((code == 2)) && echo "ok   an over-long label exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "an over-long label is refused, not shortened" "invalid name 'manager-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'" "$out"
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p7 -- manager nanco-ads --plan); code=$?
((code == 2)) && echo "ok   a positional name exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the positional-name hint points at --label" 'pass --label' "$out"

# 6b. manager rejects --topology / --workspace
ws=$(grep -c ' create ' "$FAKE/log")
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --topology tab); code=$?
((code == 2)) && echo "ok   a manager refuses --topology" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the --topology refusal says where it belongs" '--topology is for worker / ensure' "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --workspace w1); code=$?
((code == 2)) && echo "ok   a manager refuses --workspace" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the --workspace refusal says where it belongs" '--workspace is for worker / ensure' "$out"
(( $(grep -c ' create ' "$FAKE/log") == ws )) && echo "ok   a refused manager created nothing" ||
  { echo "FAIL a refused manager created a workspace"; fails=$((fails + 1)); }

# 7. old records outside the root (checkout) are not adopted
mkdir -p "$XDG_CACHE_HOME/harness/herdr-agents"
old="$XDG_CACHE_HOME/harness/herdr-agents/manager-repo-b.json"
printf '{"agent":"manager-repo-b","pane":"w9:p9","tab":"t9","kind":"claude","topology":"tab","repo":"%s"}\n' \
  "$TMP/repo-b" > "$old"
echo idle > "$FAKE/agents/manager-repo-b"
mkdir -p "$TMP/repo-b" && git -C "$TMP/repo-b" init -q &&
  git -C "$TMP/repo-b" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
out=$(cd "$TMP/repo-b" && run HERDR_PANE_ID=w1:p3 -- manager)
expect "an old checkout manager is not adopted" 'STATE=started' "$out"
expect "the new one is at the root" "REPO=$MANAGERS" "$out"
expect "the new one has a suffix" 'MANAGER=manager-repo-b-[0-9a-f]{4}' "$out"

# 8. worker: free checkout uses a tab
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-a --kind claude --plan)
expect "worker takes the free checkout" "PLAN name=child-a topology=tab repo=$REPO" "$out"

# 9. working worker -> worktree on feature/<name>
echo working > "$FAKE/agents/child-busy"
printf '{"agent":"child-busy","pane":"w1:p9","tab":"t9","kind":"claude","topology":"tab","repo":"%s"}\n' \
  "$REPO" > "$XDG_CACHE_HOME/harness/herdr-agents/child-busy.json"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-b --kind claude --plan)
expect "worker goes to a worktree when one is working" "PLAN name=child-b topology=worktree repo=$REPO branch=feature/child-b" "$out"
expect "the busy worker is named" 'occupied=child-busy' "$out"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-b --kind claude)
expect "worker starts" "AGENT=child-b" "$out"
expect "worker reports the worktree" 'TOPOLOGY=worktree' "$out"
grep -Eq -- 'worktree create .*--branch feature/child-b' "$FAKE/log" && echo "ok   worktree created for the worker" ||
  { echo "FAIL no worktree for the worker"; fails=$((fails + 1)); }

# 10. idle/done tabs and managers do not occupy the checkout
echo done > "$FAKE/agents/child-busy"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-c --kind claude --plan)
expect "a done worker does not block the checkout" "PLAN name=child-c topology=tab repo=$REPO" "$out"
echo working > "$FAKE/agents/manager-repo-a"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-d --kind claude --plan)
expect "a working manager does not block the checkout" "PLAN name=child-d topology=tab repo=$REPO" "$out"

# 11. no worker outside a repository
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p1 -- worker child-e --kind claude --plan); code=$?
((code == 2)) && echo "ok   worker outside a repo exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "worker says why" 'not a git checkout' "$out"

# 12. records: manager uses root, worker uses repo
state="$XDG_CACHE_HOME/harness/herdr-agents/manager-repo-a.json"
expect "manager session recorded" '"session": "pane:w1:p1"' "$(cat "$state")"
expect "manager records the shared worktree" "\"repo\": \"$MANAGERS\"" "$(cat "$state")"
expect "manager records tab topology" '"topology": "tab"' "$(cat "$state")"
expect "manager does not own the shared workspace" '"workspace_owned": false' "$(cat "$state")"

# 13. attempt log (including why a start failed)
log="$XDG_CACHE_HOME/harness/manager.log"
expect "log: the failure is recorded" 'no-session' "$(cat "$log")"
expect "log: a started manager is recorded" 'started.*manager-repo-a$' "$(cat "$log")"
expect "log: reuse is recorded" 'reused' "$(cat "$log")"

# 14. child manager: --parent + label names it (same worktree)
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --plan --parent manager-repo-a --label api)
expect "a child manager is planned under its parent" \
  "PLAN name=manager-api topology=tab .*parent=manager-repo-a depth=1" "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-repo-a --label api)
expect "the child manager starts" 'MANAGER=manager-api' "$out"
expect "the child names its parent" 'PARENT=manager-repo-a' "$out"
expect "the child is level 1" 'DEPTH=1' "$out"
expect "the child is at the root too" "REPO=$MANAGERS" "$out"
expect_not "a child has no PM of its own" '^PM=' "$out"
state="$XDG_CACHE_HOME/harness/herdr-agents/manager-api.json"
expect "the child records its parent" '"parent": "manager-repo-a"' "$(cat "$state")"
expect "the child records its boss" '"boss": "manager-repo-a"' "$(cat "$state")"
expect "the child records its depth" '"depth": "1"' "$(cat "$state")"

# 15. one manager can have several child managers
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-repo-a --label web)
expect "a manager holds several children" 'MANAGER=manager-web' "$out"
expect "the second child is level 1 as well" 'DEPTH=1' "$out"
expect "the second child names the same parent" 'PARENT=manager-repo-a' "$out"

# 16. same (parent, label) reuses the same child
ws=$(grep -c ' create ' "$FAKE/log")
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-repo-a --label api)
expect "the same parent and label is the same child" 'STATE=reused' "$out"
(( $(grep -c ' create ' "$FAKE/log") == ws )) && echo "ok   no extra workspace for the known child" ||
  { echo "FAIL another workspace for a known child"; fails=$((fails + 1)); }

# 16b. distinct labels are not confused by name shape (billing-2026 vs billing)
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-repo-a --label billing-2026)
expect "a longer label starts its own child" 'MANAGER=manager-billing-2026' "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-repo-a --label billing)
expect "a label that is another's prefix is its own child" 'MANAGER=manager-billing' "$out"
expect "the prefix label is started fresh" 'STATE=started' "$out"

# 17. grandchildren under child managers (default depth 3)
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-api --label ui)
expect "a child manager can hold children" 'MANAGER=manager-ui' "$out"
expect "the grandchild names its parent" 'PARENT=manager-api' "$out"
expect "the grandchild is level 2" 'DEPTH=2' "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 HARNESS_MANAGER_MAX_DEPTH=2 -- manager --parent manager-api --label deep); code=$?
((code == 2)) && echo "ok   the depth limit exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the depth limit says why" 'depth limit' "$out"

# 18. child manager requires --label
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-repo-a); code=$?
((code == 2)) && echo "ok   a child without a label exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the child without a label is told what to add" 'needs --label' "$out"

# 19. only managers can be parents
out=$(cd "$TMP" && run HERDR_PANE_ID=w1:p4 -- manager --plan --parent pm-nanco-ads); code=$?
((code == 2)) && echo "ok   a non-manager parent exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "a non-manager parent is refused" 'must be a manager name' "$out"

# 20. taken label gives the child a suffix
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --plan --parent manager-repo-a --label nanco-ads)
expect "a taken label suffixes the child" 'PLAN name=manager-nanco-ads-[0-9a-f]{4} .*parent=manager-repo-a depth=1' "$out"

# 20b. child managers do not inherit top-level suffix paths
clash="manager-clash-$(printf 'pane:w1:p1' | sha1sum | cut -c1-4)"
echo idle > "$FAKE/agents/$clash"
printf '{"agent":"%s","pane":"w1:p9","tab":"t9","kind":"claude","topology":"tab","repo":"%s","parent":"manager-repo-a","boss":"manager-repo-a","depth":"1","session":"pane:w1:p1"}\n' \
  "$clash" "$HARNESS_MANAGER_ROOT" > "$XDG_CACHE_HOME/harness/herdr-agents/$clash.json"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --label clash)
expect "a top-level manager does not adopt a child" 'STATE=started' "$out"
expect "the new top-level manager has no parent" '^PARENT=-$' "$out"

# 21. a manager cannot start itself without --parent
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 HERDR_AGENT_NAME=manager-repo-a -- manager --plan); code=$?
((code == 2)) && echo "ok   a manager cannot start a top-level manager" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the manager is told to pass --parent" 'pass --parent manager-repo-a --label' "$out"

# 21b. normal call: manager passes itself as parent
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 HERDR_AGENT_NAME=manager-repo-a -- manager --parent manager-repo-a --label split)
expect "a manager starts a child under itself" 'MANAGER=manager-split' "$out"
expect "the child names the caller as its parent" 'PARENT=manager-repo-a' "$out"
expect "the child is level 1" 'DEPTH=1' "$out"
me="$XDG_CACHE_HOME/harness/herdr-agents/manager-repo-a.json"
expect_not "the caller keeps no parent" '"parent"' "$(cat "$me")"
expect "the caller stays at depth 0" '"depth": "0"' "$(cat "$me")"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 HERDR_AGENT_NAME=manager-repo-a -- manager --parent manager-repo-a --label split)
expect "the child under itself is reused" 'STATE=reused' "$out"

# 21c. reject only labels that would equal the parent name
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 HERDR_AGENT_NAME=manager-repo-a -- manager --parent manager-repo-a --label repo-a --plan); code=$?
((code == 2)) && echo "ok   a child named after its parent exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the same-name refusal names the fix" 'cannot be named after its parent' "$out"

# 21d. suffixed name still exits 2 when it equals the parent
# sha1("manager-x-64cb:x") starts with 64cb, so the fallback name equals the parent.
for n in manager-x manager-x-64cb; do
  echo idle > "$FAKE/agents/$n"
  printf '{"agent":"%s","pane":"w1:p9","tab":"t9","kind":"claude","topology":"tab","repo":"%s","depth":"0"}\n' \
    "$n" "$HARNESS_MANAGER_ROOT" > "$XDG_CACHE_HOME/harness/herdr-agents/$n.json"
done
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --parent manager-x-64cb --label x --plan); code=$?
((code == 2)) && echo "ok   a suffixed name equal to the parent exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the suffixed same-name refusal names the fix" 'cannot be named after its parent' "$out"

# 22. delegate protocol: child managers may have children; workers may not
printf 'child request\n' >"$TMP/req.md"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- delegate manager-api "$TMP/req.md" --boss manager-repo-a --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
[[ -f "$request" ]] && echo "ok   delegate wrote the request" || { echo "FAIL no request file"; fails=$((fails + 1)); }
expect "a child manager may start its own children" 'manager --parent manager-api --label' "$(cat "$request")"
expect "a child manager is told to report once" 'report manager-repo-a' "$(cat "$request")"
expect_not "the manager section expands its names" '[$]child|[$]boss|[$]self' "$(cat "$request")"
expect_not "a child manager is not told to stop starting agents" 'Do not start other agents' "$(cat "$request")"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- delegate manager-api "$TMP/req.md" --boss manager-web --no-watch); code=$?
((code == 2)) && echo "ok   a child manager refuses another boss" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the child manager names its real boss" 'delegate with --boss manager-repo-a' "$out"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- delegate child-b "$TMP/req.md" --boss manager-repo-a --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
expect "a worker keeps the no-agents rule" 'Do not start or consult other agents' "$(cat "$request")"

# 23. --work: record work kind and append its contract to delegate requests
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-a --kind claude --work=architect); code=$?
((code == 2)) && echo "ok   a kind the name does not carry exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the name must carry the work kind" 'needs a name starting with architect-' "$out"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker architect-api --kind claude --work=bogus --plan); code=$?
((code == 2)) && echo "ok   an unknown work kind exits 2" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the unknown kind lists the three" 'must be one of: orchestrate architect consult' "$out"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker architect-api --kind claude --work=architect --repo "$REPO" --plan)
expect "the plan carries the work kind" 'work=architect' "$out"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- ensure architect-api --kind claude --work=architect --repo "$REPO")
expect "ensure reports the work kind" 'WORK=architect' "$out"
state="$XDG_CACHE_HOME/harness/herdr-agents/architect-api.json"
expect "the record carries the work kind" '"work": "architect"' "$(cat "$state")"
expect_not "a session started without --work has no work key" '"work"' \
  "$(cat "$XDG_CACHE_HOME/harness/herdr-agents/child-b.json")"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- delegate architect-api "$TMP/req.md" --boss manager-repo-a --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
expect "an architect child is told what to produce" 'What you produce [(]work=architect[)]' "$(cat "$request")"
expect_not "an architect child is not given the consult contract" 'What you produce [(]work=consult[)]' "$(cat "$request")"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- ensure consult-deps --kind claude --work=consult --repo "$REPO")
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- delegate consult-deps "$TMP/req.md" --boss manager-repo-a --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
expect "a consult child is told what to produce" 'What you produce [(]work=consult[)]' "$(cat "$request")"
expect "a consult child may ask for one outside opinion" 'external-ask.sh. once for an outside opinion' "$(cat "$request")"

out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- manager --work=architect); code=$?
((code == 2)) && echo "ok   a manager refuses a work kind" || { echo "FAIL exit $code"; fails=$((fails + 1)); }
expect "the manager refusal says where it belongs" 'not a manager' "$out"

# 23b. read-only children do not occupy the checkout (only orchestrate serializes)
echo working > "$FAKE/agents/architect-api"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-b --kind claude --repo "$REPO" --plan)
expect "an architect does not occupy the checkout" 'topology=tab' "$out"
echo working > "$FAKE/agents/orchestrate-x"
printf '{"agent":"orchestrate-x","pane":"w1:p9","tab":"t9","kind":"claude","topology":"tab","repo":"%s","work":"orchestrate"}\n' \
  "$REPO" > "$XDG_CACHE_HOME/harness/herdr-agents/orchestrate-x.json"
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- worker child-b --kind claude --repo "$REPO" --plan)
expect "an orchestrate worker still occupies the checkout" 'topology=worktree' "$out"

# 23c. orchestrate children also receive the "do not run phase work yourself" rule
out=$(cd "$REPO" && run HERDR_PANE_ID=w1:p1 -- delegate orchestrate-x "$TMP/req.md" --boss manager-repo-a --no-watch)
request=$(sed -n 's/^REQUEST=//p' <<<"$out")
expect "an orchestrate child is told what to produce" 'What you produce [(]work=orchestrate[)]' "$(cat "$request")"
expect "an orchestrate child is told not to run the checks itself" 'Do not run tests, builds, linters' "$(cat "$request")"
expect "an orchestrate child is told which git write is still its own" 'The one git write you make yourself' "$(cat "$request")"
expect "an orchestrate child hands the second failure on" 'stop running it' "$(cat "$request")"
expect_not "an orchestrate child is not given the consult contract" 'What you produce [(]work=consult[)]' "$(cat "$request")"

echo ""
if ((fails == 0)); then
  echo "all pass"
  exit 0
fi
echo "$fails failed"
exit 1
