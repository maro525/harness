#!/bin/bash
# herdr-agent.sh — run any coding agent in its own Herdr tab and talk to it.
#
# The generic counterpart of the old consult scripts: that pair was
# Claude/Codex-specific (roles, per-CLI flags), this one only needs "some agent,
# in a tab, that I can send a request to". Used to hand work to another CLI
# (pi / codex / opencode)
# without leaving the current session.
#
# The agent is started once per (name, repo) and reused: its own tab, its
# session and its context stay alive between calls.
#
# Usage:
#   herdr-agent.sh ensure <name> --kind KIND [OPTIONS]    tab + agent (idempotent)
#   herdr-agent.sh restart <name> [OPTIONS]               fresh session, same tab
#   herdr-agent.sh ask    <name> <request-file|-> [OPTIONS]
#   herdr-agent.sh send   <name> KEY [KEY...]           logical keys (esc, ctrl+c, ...)
#   herdr-agent.sh read   <name> [--lines N]
#   herdr-agent.sh state  <name>
#   herdr-agent.sh close  <name>                          close the tab it owns
#   herdr-agent.sh reap   [--kind KIND]                   close every recorded session
#   herdr-agent.sh list
#
# Manager placement (the label, not the full name; one per caller session, plus
# the child managers a manager starts for itself):
#   herdr-agent.sh manager [--label NAME] [--parent MANAGER] [--plan|--explain] [--root DIR] [-- ARGS...]
#                                                       start or reuse this session's
#                                                       manager as a tab in the
#                                                       shared managers worktree
#                                                       and print its name.
#                                                       --parent starts it as a child
#                                                       of that manager instead, and a
#                                                       manager can hold several children
#
# Worker placement (the manager picks the name):
#   herdr-agent.sh worker <name> --kind KIND [--repo DIR] [--plan] [-- ARGS...]
#                                                       run it in the repository, or
#                                                       in a worktree when a worker is
#                                                       already there
#
# Work kind (what the child was asked for; recorded on its session and used by
# `delegate` to append the contract for that kind):
#   --work KIND       orchestrate | architect | consult. worker / ensure only, and
#                     the name carries the kind (`architect-api`), so a request
#                     never has to explain again what kind of answer it wants.
#                     A manager refuses it (a manager steers, it is not work).
#
# Boss pattern (a boss delegates and never waits; children report back):
#   herdr-agent.sh delegate <child> <request-file|-> [--boss B] [--no-watch] [--watch-timeout T]
#                                                       hand work over and return at once
#                                                       (on success the child's record gets boss)
#   herdr-agent.sh report <boss> <report-file|-> [--from CHILD] [--kind report|question]
#                                                       run by the child: inbox file + notify
#   herdr-agent.sh inbox  [<boss>] [list|read|ack|clear|wait] [<child>|<file>]
#                                                       the boss reads its inbox (with the
#                                                       action first, the boss is resolved
#                                                       like --boss; ack without a file acks
#                                                       only what the last read printed).
#                                                       wait blocks until an unread report
#                                                       exists, then prints them (returns
#                                                       at once when some are already unread;
#                                                       --timeout, default $HERDR_AGENT_TIMEOUT
#                                                       or 20m; exit 3 on timeout) — one call
#                                                       instead of polling read in a loop
#   herdr-agent.sh board  [list|read|post|retire|retired] [<file>|<id>]
#                                [--from X] [--scope managers|all] [--until YYYY-MM-DD]
#                                                       the shared board every manager reads.
#                                                       No action lists the standing
#                                                       instructions, read prints them in
#                                                       full, post writes one (a file or -)
#                                                       and copies it into every manager's
#                                                       inbox as kind: board, retire moves
#                                                       one out of force (retired keeps them)
#   herdr-agent.sh watch  <child> --boss B [--watch-timeout T]
#                                                       internal: started detached by delegate
#
# The inbox (${XDG_CACHE_HOME:-~/.cache}/harness/inbox/<boss>/) is the record;
# the notification (a one-line `herdr agent prompt` to the boss, else
# `herdr notification show`) is only a hint. report and inbox work without a
# Herdr server (only the notification is lost).
#
# The board (${XDG_DATA_HOME:-~/.local/share}/harness/board/) is for instructions
# that outlive one report — a human's "from now on, use codex". An entry stays in
# force until `board retire`; its inbox copy is only the delivery, so acking that
# copy does not end the instruction. board works without a Herdr server as well
# (only the notification is lost).
#
# Options:
#   --kind KIND       agent kind recognized by herdr (claude | pi | agy | codex | ...)
#                     gemini work goes to agy (the Antigravity CLI); pi is for the
#                     ollama-cloud models.
#   --repo DIR        repository to run in (default: $PWD)
#                     Outside Herdr (no HERDR_WORKSPACE_ID) a tab has no workspace
#                     to attach to, so a new workspace is created instead.
#   --topology T      tab (default) | workspace | worktree
#                     tab        : a new tab in the calling workspace
#                     workspace  : a new workspace for the repo (no git changes)
#                     worktree   : a new git worktree + its workspace + a tab
#                     manager refuses it: a manager is always topology=workspace
#   --workspace REF   tab: put the tab in this workspace instead of the caller's.
#                     REF is an id (w2N) or a label (boss-harness), resolved from
#                     `herdr workspace list`; anything but exactly one match is
#                     exit 2. Refused by --topology workspace / worktree, and by
#                     manager (managers use the shared managers worktree).
#   --branch BR       worktree: branch to create (default: feature/<name>). Herdr's
#                     own default would be "worktree/<random words>", which does not
#                     follow docs/naming.md; an explicit --branch always wins
#   --base REF        worktree: base ref (default: the repo's HEAD)
#   --timeout T       ask: overall timeout, e.g. 20m (default: $HERDR_AGENT_TIMEOUT or 20m)
#   --answer-file F   ask: wait for this file instead of just the settled state
#   --lines N         read: how much scrollback (default 200)
#   --boss B          delegate / watch: who the child reports to (default: $HERDR_BOSS,
#                     else the calling pane's agent name, else $HERDR_PANE_ID)
#   --session KEY     manager: this caller's identity (default: $HARNESS_SESSION_KEY,
#                     else the calling Herdr pane, else the agent process the caller
#                     runs in — a Cursor chat is one cursor-agent process). Pass it
#                     explicitly when neither is available
#   --plan            manager: print the decision (PLAN name=… topology=… repo=…) and
#                     create nothing
#   --explain         manager: print how this caller's session is decided (SESSION=, SOURCE=,
#                     ANCESTORS=) and create nothing — paste it when no manager starts
#   --root DIR        manager: parent of the harness checkout (default: $HARNESS_MANAGER_ROOT or ~/src).
#                     A manager steers repositories, so it sits at their parent
#   --label NAME      manager: what the name is about (default: the caller's
#                     repository, else the root's own name). The manager becomes
#                     manager-NAME whatever directory the caller sits in, so a
#                     subject with no checkout here stays nameable. Keep it within
#                     19 chars: a second session appends -<suffix> to that name
#                     (a child manager keeps the label as given and needs one)
#   --parent MANAGER  manager: start this manager as a child of MANAGER — a manager
#                     holds several children, one per labelled part of its scope.
#                     A child runs at the root like any manager, records parent,
#                     depth and boss (so it reports to its parent and cleanup can
#                     follow it), and may hold children of its own up to
#                     $HARNESS_MANAGER_MAX_DEPTH levels (default 3)
#   --from CHILD      report / board post: who is reporting (default: this pane's
#                     agent name / pane id)
#   --kind K          report: report (default) | question
#   --scope S         board post: managers (default) = every recorded manager; all =
#                     those plus every boss that already has an inbox
#   --until DATE      board post: out of force after YYYY-MM-DD (default: no expiry;
#                     retire it by hand when the condition ends)
#   --no-watch        delegate: do not start the watcher
#   --no-wait         ask: hand the request over and return (fan-out; poll yourself)
#   --preset NAME     writing | video — start the session on gemini for prose and
#                     image/video work: --kind agy is gemini (its own default model: the
#                     ids rotate, see `agy models`), --kind pi pins
#                     google/gemini-3-flash-preview. A --model after `--` wins.
#   --watch-timeout T delegate / watch: watcher lifetime (default: $HERDR_WATCH_TIMEOUT or 2h).
#                     The watcher reports a child idle without a report after
#                     $HERDR_WATCH_GRACE (default 90s), and leaves an .expired note
#                     when the lifetime runs out first. A child that is still
#                     working then is stopped ($HERDR_WATCH_STOP: interrupt = Esc,
#                     then Ctrl+C (default); close = close the session; none = leave
#                     it running) — one turn can spin for hours, and watching is not
#                     stopping.
#   -- ARGS...        ensure: native arguments for the agent (after --)
#   -h, --help
#
# stdout: ask prints the answer (the --answer-file content, else the pane tail);
#         report prints the inbox file; inbox prints the list / the reports;
#         board lists the standing entries, read prints the entry files, post prints
#         BOARD=<path>, retire prints RETIRED=<path>
# stderr: AGENT= / PANE= / KIND= / MODEL= / WORK= / REPO= / STATE=
#         (WORK= only when --work is set)
#         manager: MANAGER= / PM= (top-level only) / PARENT= / DEPTH= / TOPOLOGY= /
#                  REPO= / SESSION= / STATE=
#         delegate: AGENT= / BOSS= / REQUEST= / WATCH=<pid|none> / STATE=
#         report:   INBOX= / NOTIFY=<prompt|notification|none>
#         board post: INBOX[<boss>]= / NOTIFY[<boss>]= per delivery
# exit:   0 = ok, 1 = failed, 2 = usage error

set -uo pipefail

STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/harness/herdr-agents"
# How long `herdr agent start` may wait for the TUI to accept input. Herdr's own
# default is 30s, and codex boots its MCP servers (npx / uvx) before it is ready:
# with several agents starting at once that took longer than 30s.
START_TIMEOUT_MS="${HERDR_AGENT_START_TIMEOUT_MS:-120000}"
# One file per worktree this script created, so a later cleanup can tell which
# session made it (a worktree has no other owner marker).
WORKTREE_REGISTRY="${XDG_CACHE_HOME:-$HOME/.cache}/harness/herdr-worktrees"

die() {
  printf 'herdr-agent: %s\n' "$1" >&2
  exit "${2:-1}"
}

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }

# A live Herdr server is what matters, not whether this process lives in a
# pane: everything here addresses panes by id, so a plain terminal works too.
# Checked after argument parsing so that --help works without a server.
herdr_reachable() {
  command -v herdr >/dev/null 2>&1 || return 1
  herdr workspace list >/dev/null 2>&1
}
command -v jq >/dev/null 2>&1 || die "jq is not installed" 1

CMD=""
NAME=""
REQUEST=""
KIND=""
WORK=""
REPO=""
TIMEOUT=${HERDR_AGENT_TIMEOUT:-20m}
TOPOLOGY=${HERDR_AGENT_TOPOLOGY:-tab}
# --topology given on the command line (a manager refuses it; the environment
# default above is not a request and stays ignorable).
TOPOLOGY_GIVEN=0
WORKSPACE=""
BRANCH=""
BASE=""
ANSWER_FILE=""
LINES=200
NATIVE_ARGS=()
BOSS=""
FROM=""
SCOPE=""
UNTIL=""
TARGET=""
WATCH=1
NO_WAIT=0
PRESET=""
WATCH_TIMEOUT=${HERDR_WATCH_TIMEOUT:-2h}
SESSION_KEY=""
MANAGER_LABEL=""
PARENT=""
PLAN=0
EXPLAIN=0
MANAGER_ROOT=${HARNESS_MANAGER_ROOT:-$HOME/src}
# How many manager levels may exist (top-level counts as 0). A manager deep in the
# tree that wants more hands delegates to workers instead of another manager.
MANAGER_MAX_DEPTH=${HARNESS_MANAGER_MAX_DEPTH:-3}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --kind) KIND=$2; shift 2 ;;
    --work) WORK=$2; shift 2 ;;
    --work=*) WORK=${1#--work=}; shift ;;
    --repo) REPO=$2; shift 2 ;;
    --timeout) TIMEOUT=$2; shift 2 ;;
    --topology) TOPOLOGY=$2; TOPOLOGY_GIVEN=1; shift 2 ;;
    --workspace) WORKSPACE=$2; shift 2 ;;
    --branch) BRANCH=$2; shift 2 ;;
    --base) BASE=$2; shift 2 ;;
    --answer-file) ANSWER_FILE=$2; shift 2 ;;
    --lines) LINES=$2; shift 2 ;;
    --boss) BOSS=$2; shift 2 ;;
    --from) FROM=$2; shift 2 ;;
    --scope) SCOPE=$2; shift 2 ;;
    --until) UNTIL=$2; shift 2 ;;
    --no-watch) WATCH=0; shift ;;
    --preset) PRESET=$2; shift 2 ;;
    --no-wait) NO_WAIT=1; shift ;;
    --watch-timeout) WATCH_TIMEOUT=$2; shift 2 ;;
    --session) SESSION_KEY=$2; shift 2 ;;
    --root) MANAGER_ROOT=$2; shift 2 ;;
    --label) MANAGER_LABEL=$2; shift 2 ;;
    --parent) PARENT=$2; shift 2 ;;
    --plan) PLAN=1; shift ;;
    --explain) EXPLAIN=1; shift ;;
    --) shift; NATIVE_ARGS=("$@"); break ;;
    -h|--help) usage; exit 0 ;;
    --*) die "unknown option: $1" 2 ;;
    *)
      if [[ -z "$CMD" ]]; then
        CMD=$1
      elif [[ "$CMD" == "send" && -n "$NAME" ]]; then
        # send takes KEY [KEY...]: every positional after the name is a key.
        NATIVE_ARGS+=("$1")
      elif [[ -z "$NAME" ]]; then
        NAME=$1
      elif [[ -z "$REQUEST" ]]; then
        REQUEST=$1
      elif [[ "$CMD" == "inbox" && -z "$TARGET" ]]; then
        # inbox <boss> <action> <child>: the child filter is a third positional.
        TARGET=$1
      else
        die "unexpected argument: $1" 2
      fi
      shift
      ;;
  esac
done

[[ -n "$CMD" ]] || { usage >&2; exit 2; }

# Who started this agent, as a name that outlives the pane: $HERDR_AGENT_NAME,
# else the agent name Herdr has for the calling pane, else the pane id (also when
# Herdr cannot be asked). herdr-cleanup.sh uses it to keep a cleanup to the
# sessions that the caller itself launched (same rule as manager / worker /
# external-review).
owner_id() {
  local name=${HERDR_AGENT_NAME:-}
  [[ -n "$name" ]] || name=$(pane_agent_name "${HERDR_PANE_ID:-}")
  if [[ -n "$name" ]]; then
    printf 'agent:%s' "$name"
  elif [[ -n "${HERDR_PANE_ID:-}" ]]; then
    printf 'pane:%s' "$HERDR_PANE_ID"
  fi
}

# The registry file of a worktree path (herdr-cleanup.sh computes the same key).
worktree_registry_file() {
  printf '%s/%s.json' "$WORKTREE_REGISTRY" \
    "$(printf '%s--%s' "$(basename "$(dirname "$1")")" "$(basename "$1")" |
      LC_ALL=C sed 's/[^A-Za-z0-9._-]/-/g')"
}

# set_record_field <json file> <key> <value>: add / replace one field, keeping
# the rest of the record (written to a temp file, then moved into place).
set_record_field() {
  local file=$1 tmp
  [[ -f "$file" ]] || return 0
  tmp=$(mktemp "$file.XXXXXX") || return 1
  if jq --arg k "$2" --arg v "$3" '.[$k] = $v' "$file" >"$tmp" 2>/dev/null; then
    # mktemp makes the file 0600: keep the record's own mode.
    chmod --reference="$file" "$tmp" 2>/dev/null || chmod 600 "$tmp"
    mv -f -- "$tmp" "$file"
  else
    rm -f -- "$tmp"
    return 1
  fi
}

# Which model starts this child. Used to report who did the work; unknown kind is `-` (never guess).
agent_model_label() {
  local kind=$1 i=0
  local -a a=(${NATIVE_ARGS[@]+"${NATIVE_ARGS[@]}"})
  # pi, agy, codex and grok take -m / --model; an explicit one is the truth.
  if [[ "$kind" == "pi" || "$kind" == "agy" || "$kind" == "codex" || "$kind" == "grok" ]]; then
    while (( i < ${#a[@]} )); do
      case "${a[i]}" in
        --model) printf '%s' "${a[i + 1]:-default}"; return 0 ;;
        --model=*) printf '%s' "${a[i]#--model=}"; return 0 ;;
        -m) printf '%s' "${a[i + 1]:-default}"; return 0 ;;
      esac
      i=$((i + 1))
    done
    printf '%s default' "$kind"
    return 0
  fi
  case "$kind" in
    claude) printf '%s' "${CLAUDE_MODEL:-${ANTHROPIC_MODEL:-claude default}}" ;;
    *) printf '-' ;;
  esac
}

# A preset names the intent, not a model id, so a caller (Cursor, or claude via
# this script) does not have to know the provider/model strings. gemini now runs
# on the Antigravity CLI (--kind agy); pi keeps its own gemini id for callers that
# still start a pi session for prose. --model after `--` still wins.
if [[ -n "$PRESET" ]]; then
  has_model=0
  for arg in ${NATIVE_ARGS[@]+"${NATIVE_ARGS[@]}"}; do
    case "$arg" in --model|--model=*|-m) has_model=1 ;; esac
  done
  case "$PRESET" in
    writing|video)
      case "${KIND:-}" in
        agy) : ;; # agy uses its own default model (settings.json); pin with -- --model <id>
        pi) (( has_model )) || NATIVE_ARGS+=(--model google/gemini-3-flash-preview) ;;
        *) die "--preset $PRESET is defined for --kind agy (gemini) or --kind pi (claude/codex have their own defaults)" 2 ;;
      esac
      ;;
    *) die "unknown --preset '$PRESET' (writing | video)" 2 ;;
  esac
fi

# Naming rule (docs/naming.md): lowercase words joined by '-'. The name becomes
# the Herdr agent name, the tab label and (with --topology worktree) the
# workspace label. Herdr itself refuses anything but [a-z][a-z0-9_-]{0,31}, and
# it does so *after* the tab exists, so check the same rule here and fail before
# anything is created. '-' is the house style; '_' is accepted with a warning.
check_name() {
  local name=$1
  if [[ ! "$name" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; then
    die "invalid name '$name': use [a-z][a-z0-9_-] up to 32 chars (docs/naming.md)" 2
  fi
  case "$name" in
    *_*) echo "herdr-agent: warning: prefer '-' over '_' in '$name' (docs/naming.md)" >&2 ;;
  esac
}

# The work kind a child was asked for. It has to be one the request protocol
# knows, and the name has to carry it: the manager picks names, and a name that
# reads `architect-api` tells the next reader what produced it.
WORK_KINDS="orchestrate architect consult"
check_work() {
  [[ -z "$WORK" ]] && return 0
  case " $WORK_KINDS " in *" $WORK "*) ;; *) die "--work must be one of: $WORK_KINDS" 2 ;; esac
  [[ "$NAME" == "$WORK-"* ]] || die "--work=$WORK needs a name starting with $WORK- (got $NAME)" 2
}
# report / inbox only touch files: they must keep working when the server is
# down (the notification is checked on its own and degrades to a warning).
case "$CMD" in
  report|inbox|board) ;;
  *)
    herdr_reachable ||
      die "no herdr CLI in PATH, or no Herdr server answered — start herdr first" 1
    ;;
esac

state_file() { printf '%s/%s.json' "$STATE_DIR" "$1"; }
state_field() { jq -r --arg k "$2" '.[$k] // empty' "$1" 2>/dev/null || true; }

timeout_seconds() {
  local t=$1 mult=1 num
  case "$t" in
    *m) mult=60; num=${t%m} ;;
    *s) num=${t%s} ;;
    *h) mult=3600; num=${t%h} ;;
    *) num=$t ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || die "invalid timeout: $t" 2
  printf '%s' $((num * mult))
}

agent_state() {
  herdr agent get "$1" 2>/dev/null |
    jq -r '.result.agent.agent_status // .result.agent.state // .result.state // "unknown"' 2>/dev/null ||
    printf 'unknown'
}

pane_stable() {
  local name=$1 prev="" cur="" stable=0 waited=0
  while ((waited < 20)); do
    sleep 1
    waited=$((waited + 1))
    cur=$(herdr agent read "$name" --source recent --lines 8 2>/dev/null || true)
    if [[ -n "$cur" && "$cur" == "$prev" ]]; then
      stable=$((stable + 1))
      ((stable >= 2)) && return 0
    else
      stable=0
    fi
    prev=$cur
  done
  return 0
}


# --workspace REF -> the workspace id to pin a tab to. REF is an id or a label;
# one `herdr workspace list` decides, and anything but exactly one match dies
# instead of guessing (a wrong workspace puts the tab where nobody looks).
resolve_workspace() {
  local ref=$1 list id label
  local -a ids=() names=()
  list=$(herdr workspace list 2>&1) || die "herdr workspace list failed: $list"
  while IFS=$'\t' read -r id label; do
    [[ -n "$id" ]] || continue
    ids+=("$id")
    names+=("$id($label)")
  done < <(jq -r --arg ref "$ref" \
    '.result.workspaces[] | select(.workspace_id == $ref or .label == $ref)
     | "\(.workspace_id)\t\(.label // "-")"' <<<"$list" 2>/dev/null)
  case "${#ids[@]}" in
    1) printf '%s' "${ids[0]}" ;;
    0) die "no workspace matches '$ref' — run \`herdr workspace list\` and pass the id or the label" 2 ;;
    *) die "workspace '$ref' matches ${#ids[@]} workspaces: ${names[*]} — pass the id" 2 ;;
  esac
}

cmd_ensure() {
  [[ -n "$NAME" ]] || die "ensure needs a name" 2
  check_name "$NAME"
  check_work
  [[ -n "$KIND" ]] || die "ensure needs --kind" 2
  # Checked before anything is created: --workspace names an existing workspace,
  # and the other topologies create (and own) one of their own.
  if [[ -n "$WORKSPACE" && "$TOPOLOGY" != "tab" ]]; then
    die "--workspace applies to --topology tab only (got --topology $TOPOLOGY)" 2
  fi
  REPO=${REPO:-$PWD}
  REPO=$(cd "$REPO" && pwd) || die "not a directory: $REPO"

  local state pane recorded_cwd
  state=$(state_file "$NAME")
  pane=""
  if [[ -f "$state" ]]; then
    pane=$(state_field "$state" pane)
    recorded_cwd=$(state_field "$state" repo)
    if [[ -n "$pane" ]] && herdr agent get "$NAME" >/dev/null 2>&1; then
      if [[ "$recorded_cwd" == "$REPO" ]]; then
        echo "AGENT=$NAME" >&2
        echo "PANE=$pane" >&2
        echo "KIND=$KIND" >&2
        [[ -z "$WORK" ]] || echo "WORK=$WORK" >&2
        echo "REPO=$REPO" >&2
        echo "STATE=reused" >&2
        return 0
      fi
      echo "herdr-agent: $NAME was started in $recorded_cwd — replacing its tab" >&2
    fi
    cmd_close >/dev/null 2>&1 || true
  fi

  # Resolved once, before any tab exists: owner is the stable name, owner_pane
  # the raw pane id it was resolved from.
  local owner
  owner=$(owner_id)

  # Topology: a tab in the caller's workspace (default), a workspace of its own,
  # or a git worktree plus its workspace. All three answers carry
  # .result.{workspace,tab,root_pane}.
  local created tab workspace="" ws_owned="false"
  case "$TOPOLOGY" in
    tab)
      # A tab is always pinned to a workspace: without one it can land in whatever
      # workspace another client has focused. --workspace names the workspace the
      # boss made for this task, so every child of the task shares it; without it
      # the tab goes to the caller's ($HERDR_WORKSPACE_ID), and with neither the
      # fallback below creates one.
      local -a tab_args=(--cwd "$REPO" --label "$NAME")
      if [[ -n "$WORKSPACE" ]]; then
        local pinned
        pinned=$(resolve_workspace "$WORKSPACE") || exit 2
        tab_args+=(--workspace "$pinned")
        workspace=$pinned
      elif [[ -n "${HERDR_WORKSPACE_ID:-}" ]]; then
        tab_args+=(--workspace "$HERDR_WORKSPACE_ID")
      fi
      if ! created=$(herdr tab create "${tab_args[@]}" --no-focus 2>&1); then
        if [[ "${SHARED_MANAGER_TAB:-false}" == true ]]; then
          die "could not create a manager tab in managers: $created"
        fi
        # No workspace to attach to (or the id is stale): fall back to a workspace.
        echo "herdr-agent: tab create failed — creating a workspace instead" >&2
        TOPOLOGY=workspace
        created=$(herdr workspace create --cwd "$REPO" --label "$NAME" --no-focus 2>&1) ||
          die "herdr workspace create failed: $created"
        ws_owned="true"
      fi
      ;;
    workspace)
      created=$(herdr workspace create --cwd "$REPO" --label "$NAME" --no-focus 2>&1) ||
        die "herdr workspace create failed: $created"
      ws_owned="true"
      ;;
    worktree)
      # Never let Herdr name the branch (it picks worktree/<random>): default to the
      # house style feature/<name>, the same prefix orchestrate uses.
      [[ -n "$BRANCH" ]] || BRANCH="feature/$NAME"
      case "$BRANCH" in
        herdr/*|cursor/*)
          echo "herdr-agent: warning: branch '$BRANCH' does not follow docs/naming.md (use feature/<slug>)" >&2 ;;
      esac
      local -a wt_args=(--cwd "$REPO" --label "$NAME" --no-focus --branch "$BRANCH")
      [[ -n "$BASE" ]] && wt_args+=(--base "$BASE")
      created=$(herdr worktree create "${wt_args[@]}" 2>&1) ||
        die "herdr worktree create failed: $created"
      ws_owned="true"
      ;;
    *) die "unknown --topology: $TOPOLOGY (tab | workspace | worktree)" 2 ;;
  esac

  pane=$(jq -r '.result.root_pane.pane_id // .result.tab.root_pane.pane_id // .result.pane.pane_id // empty' <<<"$created")
  tab=$(jq -r '.result.tab.tab_id // .result.tab_id // empty' <<<"$created")
  # A pinned tab's answer carries no workspace id: keep the one resolved above.
  local created_workspace
  created_workspace=$(jq -r '.result.workspace.workspace_id // .result.workspace_id // empty' <<<"$created")
  if [[ -n "$created_workspace" ]]; then workspace=$created_workspace; fi
  [[ -n "$pane" ]] || die "could not read the pane id from: $created"
  [[ -n "$tab" ]] && herdr tab rename "$tab" "$NAME" >/dev/null 2>&1 || true
  # A worktree workspace has its own directory; run there, not in REPO.
  if [[ "$TOPOLOGY" == "worktree" ]]; then
    local wt_path
    wt_path=$(jq -r '.result.workspace.identity_cwd // .result.worktree.path // empty' <<<"$created" 2>/dev/null || true)
    [[ -n "$wt_path" ]] && REPO=$wt_path
    # Record who this worktree belongs to (herdr-cleanup.sh reads it).
    if [[ -n "$wt_path" ]]; then
      mkdir -p "$WORKTREE_REGISTRY"
      jq -n --arg path "$wt_path" --arg branch "$BRANCH" --arg owner "$owner" \
            --arg owner_pane "${HERDR_PANE_ID:-}" --arg agent "$NAME" --arg created "$(date -Iseconds)" \
        '{path:$path, branch:$branch, owner:$owner, owner_pane:$owner_pane, agent:$agent, created:$created}' \
        >"$(worktree_registry_file "$wt_path")"
    fi
  fi

  # config.toml may set [terminal] new_cwd = "follow", which sends the new pane
  # to the calling pane's directory and ignores --cwd. Move it ourselves.
  local pane_cwd
  pane_cwd=$(herdr pane get "$pane" 2>/dev/null | jq -r '.result.pane.cwd // empty' 2>/dev/null || true)
  if [[ -n "$pane_cwd" && "$pane_cwd" != "$REPO" ]]; then
    herdr pane run "$pane" "cd $(printf '%q' "$REPO")" >/dev/null 2>&1 || true
    sleep 1
  fi

  # Record the session before starting it: if the agent fails to start (a bad
  # name, an approval dialog), the tab/worktree already exists and `close` has to
  # be able to find it. The start failure below leaves it recorded.
  mkdir -p "$STATE_DIR"
  jq -n --arg agent "$NAME" --arg pane "$pane" --arg tab "$tab" --arg kind "$KIND" \
    --arg workspace "$workspace" --arg topology "$TOPOLOGY" --argjson ws_owned "$ws_owned" \
    --arg repo "$REPO" --arg created "$(date -Iseconds)" --arg owner "$owner" \
    --arg owner_pane "${HERDR_PANE_ID:-}" --arg work "$WORK" \
    '{agent:$agent, pane:$pane, tab:$tab, tab_owned:true, workspace:$workspace,
      workspace_owned:$ws_owned, topology:$topology, kind:$kind, repo:$repo,
      created:$created, owner:$owner, owner_pane:$owner_pane}
     + (if $work == "" then {} else {work:$work} end)' >"$state"

  herdr agent start "$NAME" --kind "$KIND" --pane "$pane" --timeout "$START_TIMEOUT_MS" -- ${NATIVE_ARGS[@]+"${NATIVE_ARGS[@]}"} >&2 ||
    die "could not start $KIND in $pane — $NAME is recorded, so \`herdr-agent.sh close $NAME\` cleans it up"
  pane_stable "$NAME"

  echo "AGENT=$NAME" >&2
  echo "PANE=$pane" >&2
  echo "TAB=$tab" >&2
  echo "KIND=$KIND" >&2
  [[ -z "$WORK" ]] || echo "WORK=$WORK" >&2
  echo "MODEL=$(agent_model_label "$KIND")" >&2
  echo "REPO=$REPO" >&2
  echo "STATE=started" >&2
}

# --- manager: one manager per caller session in the shared managers worktree
#
# Each manager gets a named tab. Existing live sessions can be reused in their
# original workspace so their conversation survives the placement change.
#
# <repo> is the caller's checkout, or --label when the caller knows the subject
# better than the directory does (a repository that is not checked out here, or
# one chat that spans several). The label changes the name and nothing else: the
# root, the topology and the session rules above stay as they are. --workspace and
# --topology are refused: the caller has no say in where a manager sits.
#
# The work itself happens in the repository: see `worker` below.
#
# A session is the caller's Herdr pane ($HERDR_PANE_ID) when it has one, else the
# agent process it runs in (the Cursor agent is one process per chat; a Cursor
# session is not in Herdr). --session / $HARNESS_SESSION_KEY overrides both;
# HARNESS_SESSION_PROC=0 turns the process lookup off (a shared parent process
# would group sessions that must stay apart, so name them explicitly).
#
# stdout: the manager's name — safe to capture: M=$(herdr-agent.sh manager)
# stderr: MANAGER= / PM= / TOPOLOGY= / REPO= / SESSION= / STATE=reused|started
# log:    every manager attempt appends one line to $XDG_CACHE_HOME/harness/manager.log
#         (<time> <result> <session> <repo> <name>), failures included

checkout_root() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || true; }

# The first entry of `git worktree list` is the main checkout: every session of a
# repository shares that name, whichever worktree the caller sits in.
main_checkout() {
  git -C "$1" worktree list --porcelain 2>/dev/null |
    awk '/^worktree /{print substr($0, 10); exit}'
}

# <text> <max>: [a-z0-9-], no leading or trailing '-', at most <max> chars.
short_name() {
  local s
  s=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' |
    sed -e 's/[^a-z0-9-]/-/g' -e 's/--*/-/g' -e 's/^-//' -e 's/-$//')
  s=${s:0:$2}
  printf '%s' "${s%-}"
}

# A 4 hex suffix that stays with a session across calls (no counter to keep).
session_suffix() {
  if command -v sha1sum >/dev/null 2>&1; then
    printf '%s' "$1" | sha1sum | cut -c1-4
  else
    printf '%s' "$1" | md5sum | cut -c1-4
  fi
}

# The nearest ancestor that is a known agent runtime, as proc:<pid>:<starttime>.
# A Cursor chat runs as its own `cursor-agent` process (the Herdr-independent
# case), so that process is the session. starttime keeps the key from colliding
# with a reused pid. Sets PROC_KEY (empty when nothing matches) and PROC_CHAIN
# (what was looked at, for `manager --explain`).
PROC_KEY=""
PROC_CHAIN=""
proc_session_key() {
  local pid=$$ line rest comm cmd base start depth=0
  PROC_KEY=""
  PROC_CHAIN=""
  while ((depth < 16)); do
    [[ -r "/proc/$pid/stat" ]] || return 1
    IFS= read -r line < "/proc/$pid/stat" || return 1
    comm=${line#*(}
    comm=${comm%)*}
    rest=${line##*)}
    start=$(awk '{print $20}' <<<"$rest")
    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
    PROC_CHAIN+="$pid  $comm  ${cmd:0:70}"$'\n'
    base=${cmd%% *}
    base=${base##*/}
    case "$base $cmd" in
      # The command name decides, not the path: cursor's bundled node also sits
      # under .../cursor-agent/ and would otherwise be taken for a session.
      cursor-agent*|agent\ *|claude\ *|codex\ *|pi\ *|opencode\ *)
        PROC_KEY="proc:$pid:$start"
        return 0
        ;;
    esac
    pid=$(awk '{print $2}' <<<"$rest")
    depth=$((depth + 1))
  done
  return 1
}

# Fields that let the next call from the same session find this manager again.
tag_manager() {
  local f
  f=$(state_file "$1")
  set_record_field "$f" session "$2"
  set_record_field "$f" manager_repo "$3"
}

# <name> <session> <state>. PM= mirrors the manager's suffix, so the PM and its
# manager sort next to each other in the sidebar. A child manager has no PM of its
# own: it reports to PARENT, so PM= would name a session that does not exist.
print_manager() {
  local f parent depth
  f=$(state_file "$1")
  parent=$(state_field "$f" parent)
  depth=$(state_field "$f" depth)
  printf 'MANAGER=%s\n' "$1" >&2
  [[ -n "$parent" ]] || printf 'PM=pm-%s\n' "${1#manager-}" >&2
  printf 'PARENT=%s\n' "${parent:--}" >&2
  printf 'DEPTH=%s\n' "${depth:--}" >&2
  printf 'TOPOLOGY=%s\n' "$(state_field "$f" topology)" >&2
  printf 'REPO=%s\n' "$(state_field "$f" repo)" >&2
  printf 'SESSION=%s\n' "$2" >&2
  printf 'STATE=%s\n' "$3" >&2
}

# A recorded manager that Herdr still has. A name Herdr does not know is a
# leftover: the caller replaces it.
manager_live() {
  [[ -f "$(state_file "$1")" ]] || return 1
  herdr agent get "$1" >/dev/null 2>&1
}

# A positive number of manager levels, or die with what to change.
manager_depth_limit() {
  [[ "$MANAGER_MAX_DEPTH" =~ ^[0-9]+$ ]] && ((MANAGER_MAX_DEPTH >= 1)) ||
    die "invalid HARNESS_MANAGER_MAX_DEPTH: $MANAGER_MAX_DEPTH (a positive number of manager levels)" 2
  printf '%s' "$MANAGER_MAX_DEPTH"
}

# One line per attempt. A manager that does not start still leaves a mark here,
# which matters when the caller's transcript is not readable (a Cursor chat).
# Format: <time> <result> <session> <repo> <name>
MANAGER_LOG="${XDG_CACHE_HOME:-$HOME/.cache}/harness/manager.log"
manager_log() {
  mkdir -p "$(dirname "$MANAGER_LOG")" 2>/dev/null || return 0
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date -Iseconds)" "$1" "${2:--}" "${3:--}" "${4:--}" \
    >>"$MANAGER_LOG" 2>/dev/null || true
}

manager_workspace() (
  local repo="$MANAGER_ROOT/harness" list shared created existing
  mkdir -p "$STATE_DIR" || die "could not create $STATE_DIR"
  # Serialize first use across PM sessions, including discovery after creation.
  if command -v flock >/dev/null 2>&1; then
    exec 9>"$STATE_DIR/managers.lock" || die "could not open managers lock"
    flock -x 9 || die "could not lock managers workspace"
  else
    # macOS has no flock(1): a mkdir lock dir is atomic and works everywhere.
    local lockdir="$STATE_DIR/managers.lock.d" tries=0
    while ! mkdir "$lockdir" 2>/dev/null; do
      tries=$((tries + 1))
      ((tries > 600)) && die "could not lock managers workspace"
      sleep 0.1
    done
    trap 'rmdir "$lockdir" 2>/dev/null || true' EXIT
  fi

  list=$(herdr workspace list 2>&1) || die "herdr workspace list failed: $list"
  shared=$(jq -er '
    [.result.workspaces[] | select(.label == "managers")]
    | if length == 0 then ""
      elif length == 1 and .[0].worktree.is_linked_worktree then
        .[0] | [.workspace_id, .worktree.checkout_path] | @tsv
      else error("expected one linked worktree workspace named managers")
      end' <<<"$list") || die "could not resolve the managers workspace"
  if [[ -n "$shared" ]]; then
    printf '%s\n' "$shared"
    return 0
  fi

  existing=$(git -C "$repo" worktree list --porcelain) ||
    die "could not list worktrees in $repo"
  existing=$(awk '/^worktree / { path = substr($0, 10) }
    /^branch refs\/heads\/managers$/ { print path; exit }' <<<"$existing")
  if [[ -n "$existing" ]]; then
    created=$(herdr worktree open --path "$existing" --label managers --no-focus 2>&1) ||
      die "could not reopen managers worktree: $created"
  else
    created=$(herdr worktree create --cwd "$repo" --branch managers --label managers --no-focus 2>&1) ||
      die "could not create managers worktree: $created"
  fi
  jq -er '
    .result as $result
    | [$result.workspace.workspace_id,
       ($result.workspace.worktree.checkout_path // $result.workspace.identity_cwd // $result.worktree.path)]
    | select(all(.[]; type == "string" and length > 0))
    | @tsv' <<<"$created" || die "could not read the managers workspace location"
)

start_manager_tab() {
  local shared SHARED_MANAGER_TAB=true
  shared=$(manager_workspace) || exit 1
  IFS=$'\t' read -r WORKSPACE REPO <<<"$shared"
  NAME=$1 TOPOLOGY=tab
  cmd_ensure
  tag_manager "$NAME" "$2" "$REPO"
}

cmd_manager() {
  [[ -z "$WORK" ]] || die "--work is for worker / ensure, not a manager" 2
  [[ -z "$WORKSPACE" ]] ||
    die "--workspace is for worker / ensure — managers use the shared managers worktree" 2
  ((!TOPOLOGY_GIVEN)) ||
    die "--topology is for worker / ensure — managers are tabs in the managers worktree" 2
  [[ -n "$KIND" ]] || KIND=claude
  [[ -z "$NAME" ]] ||
    die "manager takes no name — pass --label <name> to choose what it is about, and it decides the rest (docs/naming.md)" 2
  local dir root main short canonical suffix_name suffixed suffix name key f rec_session source
  local parent=${PARENT:-} parent_file parent_depth=0 depth limit self_name

  key=${SESSION_KEY:-${HARNESS_SESSION_KEY:-}}
  if [[ -n "$key" ]]; then
    source='explicit (--session / HARNESS_SESSION_KEY)'
  elif [[ -n "${HERDR_PANE_ID:-}" ]]; then
    key="pane:$HERDR_PANE_ID"
    source=pane
  elif [[ "${HARNESS_SESSION_PROC:-1}" != "0" ]]; then
    proc_session_key || true
    key=$PROC_KEY
    source=process
  else
    source='off (HARNESS_SESSION_PROC=0)'
  fi

  # --explain: how this caller's session was decided, and what was looked at.
  # Creates nothing. This is what to paste when a manager will not start.
  if ((EXPLAIN)); then
    printf 'SESSION=%s\n' "${key:-(none)}"
    printf 'SOURCE=%s\n' "$source"
    printf 'PANE=%s\n' "${HERDR_PANE_ID:-(none)}"
    if [[ -n "$PROC_CHAIN" ]]; then
      printf 'ANCESTORS=\n%s' "$PROC_CHAIN"
    else
      printf 'ANCESTORS=(not explored)\n'
    fi
    return 0
  fi

  if [[ -z "$key" ]]; then
    [[ -z "$PROC_CHAIN" ]] || printf 'herdr-agent: ancestors (self -> up):\n%s' "$PROC_CHAIN" >&2
    manager_log no-session - "$PWD" -
    die "no session identity: pass --session <token> (docs/naming.md). `manager --explain` shows what was inspected" 2
  fi

  dir=${REPO:-$PWD}
  dir=$(cd "$dir" && pwd) || die "not a directory: $dir"
  [[ -d "$MANAGER_ROOT" ]] ||
    die "manager root not found: $MANAGER_ROOT (set HARNESS_MANAGER_ROOT)" 1

  # A child manager reports to the manager that started it, which is recorded
  # here so `inbox`, the watcher and herdr-cleanup.sh need no new rules.
  #
  # A manager starts its children by naming itself as the parent (`--parent
  # <itself>`), so that call is normal, not a cycle: the record of the caller is
  # left alone and only the child gets `parent`. The caller's own name is needed
  # only to catch a manager starting a top-level manager by mistake (it would get
  # its own record back).
  self_name=$(pane_agent_name "${HERDR_PANE_ID:-}")
  [[ -n "$self_name" ]] || self_name=${HERDR_AGENT_NAME:-}
  if [[ -n "$parent" ]]; then
    check_name "$parent"
    [[ "$parent" == manager-* ]] ||
      die "--parent must be a manager name (got '$parent') — a manager starts child managers, PMs start managers" 2
    parent_file=$(state_file "$parent")
    [[ -f "$parent_file" ]] ||
      die "no manager named $parent is recorded — start it first (manager --label <name>)" 2
    manager_live "$parent" ||
      die "$parent is not running — herdr-agent.sh list, then start it again" 2
    parent_depth=$(state_field "$parent_file" depth)
    [[ "$parent_depth" =~ ^[0-9]+$ ]] || parent_depth=0
    limit=$(manager_depth_limit)
    ((parent_depth + 1 < limit)) ||
      die "manager depth limit reached: $parent is level $parent_depth and HARNESS_MANAGER_MAX_DEPTH is $limit — delegate to workers instead of another manager" 2
  else
    # Running plain `manager` from a manager would hand it its own record back and
    # never start the child it meant to. Name the command instead.
    case "$self_name" in
      manager-*) die "you are already $self_name: pass --parent $self_name --label <purpose> to start a child manager" 2 ;;
    esac
  fi
  [[ -z "$parent" || -n "$MANAGER_LABEL" ]] ||
    die "manager --parent needs --label <purpose>: the child is named manager-<label>" 2

  # The name says what this session is about (readable in the sidebar). The
  # caller usually sits in that repo; from the root itself the label is the
  # root's own name. --label wins over both: a PM sometimes knows the subject
  # better than its own checkout does (work it cannot see from here, a subject
  # whose repository is not checked out, one chat spanning several repos).
  local label_root label
  label=$MANAGER_LABEL
  if [[ -n "$label" ]]; then
    # Taken as given: no truncation, so the caller gets the name it asked for
    # and check_name refuses one that cannot fit instead of shortening it.
    short=$(short_name "$label" 32)
    [[ -n "$short" ]] || die "empty --label: name what this manager is about (docs/naming.md)" 2
  else
    label_root=$(checkout_root "$dir") || true
    if [[ -n "$label_root" ]]; then
      label_root=$(main_checkout "$label_root")
      [[ -n "$label_root" ]] || label_root=$dir
      label=$(basename "$label_root")
    fi
    [[ -n "$label" ]] || label=$(basename "$MANAGER_ROOT")
    short=$(short_name "$label" 19)
    [[ -n "$short" ]] || short=manager
  fi
  canonical="manager-$short"
  check_name "$canonical"
  # A child is named after the part it owns, never after the manager that started
  # it: manager-x must not hand off to another manager-x.
  [[ -z "$parent" || "$canonical" != "$parent" ]] ||
    die "a child manager cannot be named after its parent ($parent) — choose another --label for the part you are splitting off" 2

  # 0. a child manager: the same (parent, label) is the same child, so a manager
  #    may ask twice without piling up tabs, and two managers may own children of
  #    the same label. The name carries no parent (the sidebar stays readable);
  #    the record and the `--parent` call carry the tree.
  if [[ -n "$parent" ]]; then
    depth=$((parent_depth + 1))
    # The only two names this (parent, label) can have. Exact names, not a glob:
    # "manager-billing-????" would also match the child labelled billing-2026 and
    # hand one manager's work to another.
    suffixed="manager-$short-$(session_suffix "$parent:$short")"
    [[ "$suffixed" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || suffixed=""
    for name in "$canonical" ${suffixed:+"$suffixed"}; do
      f=$(state_file "$name")
      [[ -f "$f" ]] || continue
      [[ "$(state_field "$f" parent)" == "$parent" ]] || continue
      [[ "$(state_field "$f" repo)" == "$MANAGER_ROOT" || "$(state_field "$f" topology)" == tab && "$(state_field "$f" manager_repo)" == "$(state_field "$f" repo)" ]] || continue
      if manager_live "$name"; then
        if ((PLAN)); then
          printf 'PLAN name=%s topology=%s repo=%s parent=%s depth=%s session=%s\n' "$name" \
            "$(state_field "$f" topology)" "$(state_field "$f" repo)" "$parent" \
            "$(state_field "$f" depth)" "$key"
        else
          tag_manager "$name" "$key" "$(state_field "$f" repo)"
          print_manager "$name" "$key" reused
          manager_log reused "$key" "$(state_field "$f" repo)" "$name"
        fi
        printf '%s\n' "$name"
        return 0
      fi
      close_named "$name" >/dev/null 2>&1 || true
    done
    name=$canonical
    # A top-level manager, or another manager's child, already holds the name: the
    # suffixed name hashes (parent, label), so the same manager gets the same child
    # back. If that one is live and not ours, there is no free name left.
    if manager_live "$canonical"; then
      [[ -n "$suffixed" ]] ||
        die "$canonical is taken and its fallback name would be over 32 chars — choose a shorter --label" 2
      name=$suffixed
      # The fallback can land on the parent's own name (the hash makes it so).
      # Same refusal as the canonical name, and the same exit code.
      [[ "$name" != "$parent" ]] ||
        die "a child manager cannot be named after its parent ($parent) — choose another --label for the part you are splitting off" 2
      manager_live "$name" &&
        die "$canonical and $name are both taken — choose another --label" 1
    fi
    if ((PLAN)); then
      printf 'PLAN name=%s topology=tab workspace=managers parent=%s depth=%s session=%s\n' \
        "$name" "$parent" "$depth" "$key"
      printf '%s\n' "$name"
      return 0
    fi
    start_manager_tab "$name" "$key"
    f=$(state_file "$name")
    set_record_field "$f" parent "$parent"
    set_record_field "$f" boss "$parent"
    set_record_field "$f" depth "$depth"
    print_manager "$name" "$key" started
    manager_log started "$key" "$REPO" "$name"
    printf '%s\n' "$name"
    return 0
  fi

  # 1. this session already holds a manager with this name: keep it, even
  #    when it lives on a worktree (REPO= then differs from the checkout).
  #    A record from before sessions were written down has no session: the first
  #    caller adopts it, so existing managers are neither abandoned nor shared.
  #    Only the two names this session can have are looked at (a "-????" glob
  #    would also match another label that is four characters longer).
  suffix_name="manager-$short-$(session_suffix "$key")"
  for f in "$STATE_DIR"/manager-*.json; do
    [[ -f "$f" ]] || continue
    name=$(state_field "$f" agent)
    [[ "$name" == "$canonical" || "$name" == "$suffix_name" ]] || continue
    # A child manager belongs to the manager that started it, never to a session
    # that happens to share a pane: the session rule is for top-level managers.
    [[ -z "$(state_field "$f" parent)" ]] || continue
    # A manager from before this rule sits in a repository checkout. It is not
    # this session's, and reusing it would put a manager back into a repo: leave
    # it for herdr-cleanup and start a fresh one at the root.
    [[ "$(state_field "$f" repo)" == "$MANAGER_ROOT" || "$(state_field "$f" topology)" == tab && "$(state_field "$f" manager_repo)" == "$(state_field "$f" repo)" ]] || continue
    rec_session=$(state_field "$f" session)
    if [[ "$rec_session" != "$key" ]]; then
      [[ -z "$rec_session" ]] || continue
    fi
    if manager_live "$name"; then
      if ((PLAN)); then
        printf 'PLAN name=%s topology=%s repo=%s session=%s adopt\n' "$name" \
          "$(state_field "$f" topology)" "$(state_field "$f" repo)" "$key"
      else
        tag_manager "$name" "$key" "$(state_field "$f" repo)"
        print_manager "$name" "$key" reused
        manager_log reused "$key" "$(state_field "$f" repo)" "$name"
      fi
      printf '%s\n' "$name"
      return 0
    fi
    close_named "$name" >/dev/null 2>&1 || true
  done

  # 2. the name is free: this session gets it.
  if ! manager_live "$canonical"; then
    if ((PLAN)); then
      printf 'PLAN name=%s topology=tab workspace=managers session=%s\n' "$canonical" "$key"
      printf '%s\n' "$canonical"
      return 0
    fi
    start_manager_tab "$canonical" "$key"
    set_record_field "$(state_file "$canonical")" depth 0
    print_manager "$canonical" "$key" started
    manager_log started "$key" "$REPO" "$canonical"
    printf '%s\n' "$canonical"
    return 0
  fi

  # 3. another live session holds the name: same place, a suffixed name. A
  #    manager steers repositories, so it does not need a checkout of its own.
  name=$suffix_name
  check_name "$name"
  if manager_live "$name" &&
    [[ "$(state_field "$(state_file "$name")" session)" == "$key" ]] &&
    [[ -z "$(state_field "$(state_file "$name")" parent)" ]]; then
    print_manager "$name" "$key" reused
    manager_log reused "$key" "$MANAGER_ROOT" "$name"
    printf '%s\n' "$name"
    return 0
  fi
  if ((PLAN)); then
    printf 'PLAN name=%s topology=tab workspace=managers session=%s\n' "$name" "$key"
    printf '%s\n' "$name"
    return 0
  fi
  start_manager_tab "$name" "$key"
  set_record_field "$(state_file "$name")" depth 0
  print_manager "$name" "$key" started
  manager_log started "$key" "$REPO" "$name"
  printf '%s\n' "$name"
}

# --- worker: a session that does the work, in the repository ------------------
#
# Workers and orchestrators work inside the repository. The checkout holds one
# of them at a time: a live worker already in it sends the next one to a
# worktree of its own. Managers and reviewers do not count (a manager lives at
# the source root and only steers; a reviewer only reads).
#
# stdout: the worker's name — safe to capture
# stderr: AGENT= / TOPOLOGY= / REPO= / BRANCH= / STATE=

# Who is already working in the checkout: live workers in it that are actually
# running (working / blocked), minus managers and reviewers. An idle or done tab
# does not hold the checkout — otherwise every finished worker would push the
# next one into a worktree. One name per line.
checkout_workers() {
  local root=$1 f name repo topo state
  for f in "$STATE_DIR"/*.json; do
    [[ -f "$f" ]] || continue
    name=$(state_field "$f" agent)
    repo=$(state_field "$f" repo)
    topo=$(state_field "$f" topology)
    [[ -n "$name" && "$repo" == "$root" && "$topo" != "worktree" ]] || continue
    case "$name" in manager-* | consult* | architect* | *-review-*) continue ;; esac
    state=$(agent_state "$name")
    case "$state" in working | blocked) ;; *) continue ;; esac
    printf '%s\n' "$name"
  done
}

cmd_worker() {
  [[ -n "$NAME" ]] || die "worker needs a name (the manager picks it)" 2
  check_name "$NAME"
  [[ -n "$KIND" ]] || die "worker needs --kind" 2
  check_work
  local dir root busy="" topology=tab
  dir=${REPO:-$PWD}
  dir=$(cd "$dir" && pwd) || die "not a directory: $dir"
  root=$(checkout_root "$dir")
  [[ -n "$root" ]] || die "not a git checkout: $dir — a worker works in a repository" 2

  busy=$(checkout_workers "$root" || true)
  [[ -z "$busy" ]] || topology=worktree

  if ((PLAN)); then
    local work_out=""
    [[ -z "$WORK" ]] || work_out=" work=$WORK"
    if [[ "$topology" == worktree ]]; then
      printf 'PLAN name=%s topology=worktree repo=%s branch=%s occupied=%s%s\n' \
        "$NAME" "$root" "${BRANCH:-feature/$NAME}" "$(tr '\n' ',' <<<"$busy")" "$work_out"
    else
      printf 'PLAN name=%s topology=tab repo=%s%s\n' "$NAME" "$root" "$work_out"
    fi
    printf '%s\n' "$NAME"
    return 0
  fi

  REPO=$root TOPOLOGY=$topology
  if [[ "$topology" == worktree ]]; then
    [[ -n "$BRANCH" ]] || BRANCH="feature/$NAME"
    echo "OCCUPIED=$(tr '\n' ',' <<<"$busy")" >&2
  fi
  cmd_ensure
  echo "TOPOLOGY=$topology" >&2
  printf '%s\n' "$NAME"
}

cmd_ask() {
  [[ -n "$NAME" ]] || die "ask needs a name" 2
  [[ -n "$REQUEST" ]] || die "ask needs a request file (or -)" 2
  [[ -f "$(state_file "$NAME")" ]] || die "$NAME is not registered — run ensure first" 2

  local prompt
  if [[ "$REQUEST" == "-" ]]; then prompt=$(cat); else
    [[ -f "$REQUEST" ]] || die "request file not found: $REQUEST" 2
    prompt=$(cat "$REQUEST")
  fi
  [[ -n "$prompt" ]] || die "empty request" 2

  local repo timeout_s request_path pointer
  repo=$(state_field "$(state_file "$NAME")" repo)
  timeout_s=$(timeout_seconds "$TIMEOUT")

  # The full request goes to a file and only a one-line pointer is typed into
  # the pane: long bracketed pastes can be swallowed while the TUI repaints.
  local request_dir="${TMPDIR:-/tmp}/harness-agent"
  mkdir -p "$request_dir"
  request_path="$request_dir/$NAME.request.md"
  printf '%s\n' "$prompt" >"$request_path"
  pointer="Read $request_path and do exactly what it says. Do not ask questions first."

  if [[ -n "$ANSWER_FILE" ]]; then
    : >"$ANSWER_FILE" 2>/dev/null || true
    rm -f "$ANSWER_FILE"
  fi

  local out rc=0
  set +e
  if [[ "$NO_WAIT" == "1" ]]; then
    # Hand the request over and return: the caller fans out several sessions and
    # polls them itself. --wait --until working only observes that the turn
    # started (and presses Enter once if the pointer sits unsent).
    out=$(herdr agent prompt "$NAME" "$pointer" --wait --until working --until blocked --timeout 8000 2>&1)
    rc=$?
    set -e
    if ((rc != 0)); then
      echo "herdr-agent: submission returned $(jq -r '.error.code // "error"' <<<"$out" 2>/dev/null || echo error)" >&2
      exit 1
    fi
    echo "SENT=$NAME" >&2
    exit 0
  fi
  # --wait --until working returns once the turn has started, and
  # agent_prompt_stalled when nothing started within 5s (a fresh TUI swallowed
  # the Enter). Knowing which matters below: idle/done after a started turn means
  # the turn is over, not that the prompt was lost.
  local started=0 kind
  kind=$(state_field "$(state_file "$NAME")" kind)
  out=$(herdr agent prompt "$NAME" "$pointer" --wait --until working --until blocked --timeout 15000 2>&1)
  rc=$?
  set -e
  if ((rc == 0)); then
    started=1
  else
    echo "herdr-agent: submission returned $(jq -r '.error.code // "error"' <<<"$out" 2>/dev/null || echo error) — polling anyway" >&2
  fi

  # Poll: answer file first (stable size), otherwise wait for the agent to
  # settle and use the pane tail. Resubmit only while no turn has started.
  local waited=0 resends=0 resend_at=8 settled_at=-1 size_prev="" size_now state_now
  while :; do
    if [[ -n "$ANSWER_FILE" && -s "$ANSWER_FILE" ]]; then
      size_now=$(wc -c <"$ANSWER_FILE" 2>/dev/null || echo 0)
      if [[ "$size_now" == "$size_prev" && "$size_now" != "0" ]]; then
        break
      fi
      size_prev=$size_now
    fi

    state_now=$(agent_state "$NAME")
    [[ "$state_now" == "working" || "$state_now" == "blocked" ]] && started=1
    if ((started)) && [[ "$state_now" == "idle" || "$state_now" == "done" ]] && ((waited >= 4)); then
      if [[ -z "$ANSWER_FILE" || -s "$ANSWER_FILE" ]]; then break; fi
      # The turn ended without the file (a read-only sandbox cannot write it):
      # give a late write a few seconds, then take the answer from the pane.
      ((settled_at < 0)) && settled_at=$waited
      ((waited - settled_at >= 10)) && break
    else
      settled_at=-1
    fi
    # The agent left its pane (it quit, or codex detached): nothing more comes.
    [[ "$state_now" == "unknown" ]] && ! herdr agent get "$NAME" >/dev/null 2>&1 && break

    ((waited >= timeout_s)) && break

    if ((!started && waited >= resend_at && resends < 3)); then
      if [[ "$state_now" == "idle" || "$state_now" == "done" ]]; then
        # codex 0.172+ treats ctrl+c as "disconnect": the TUI exits and the
        # turn keeps running in the background, so the pane loses the agent.
        # Press Enter instead: it sends a pointer that sits unsent.
        if [[ "$kind" == "codex" ]]; then
          herdr agent send-keys "$NAME" enter >/dev/null 2>&1 || true
        else
          herdr agent send-keys "$NAME" ctrl+c >/dev/null 2>&1 || true
          sleep 1
          set +e
          herdr agent prompt "$NAME" "$pointer" >/dev/null 2>&1
          set -e
        fi
        resends=$((resends + 1))
        resend_at=$((waited + 20))
        echo "herdr-agent: nothing started a turn ($state_now) — resubmitted ($resends)" >&2
      else
        resend_at=$((waited + 20))
      fi
    fi

    sleep 2
    waited=$((waited + 2))
  done

  echo "STATE=$(agent_state "$NAME")" >&2

  if [[ -n "$ANSWER_FILE" && -s "$ANSWER_FILE" ]]; then
    cat "$ANSWER_FILE"
    return 0
  fi

  local tail_text
  tail_text=$(herdr agent read "$NAME" --source recent-unwrapped --lines "$LINES" 2>/dev/null || true)
  [[ -n "$tail_text" ]] || die "no output from $NAME" 1
  if [[ -n "$ANSWER_FILE" ]]; then
    # The caller reads the answer file, so put what the agent said there.
    printf '%s\n' "$tail_text" >"$ANSWER_FILE"
    echo "herdr-agent: $NAME did not write the answer file — saved the pane tail to $ANSWER_FILE" >&2
  fi
  printf '%s\n' "$tail_text"
}

# Stop the agent in its recorded pane and start a new one there: a fresh
# context in the same tab, without opening another tab.
cmd_restart() {
  [[ -n "$NAME" ]] || die "restart needs a name" 2
  check_name "$NAME"
  local state pane tab kind repo waited=0
  state=$(state_file "$NAME")
  [[ -f "$state" ]] || die "$NAME is not registered — run ensure first" 2
  pane=$(state_field "$state" pane)
  tab=$(state_field "$state" tab)
  kind=$(state_field "$state" kind)
  repo=$(state_field "$state" repo)
  [[ -n "$pane" ]] || die "no pane recorded for $NAME" 1
  REPO=${repo:-$PWD}

  if herdr agent get "$NAME" >/dev/null 2>&1; then
    # Quit politely first: Esc leaves the scrollback view (a TUI that is scrolled
    # does not deliver typed input to the prompt), then /exit works for pi and claude.
    herdr agent send-keys "$NAME" esc >/dev/null 2>&1 || true
    herdr agent send-keys "$NAME" ctrl+end >/dev/null 2>&1 || true
    sleep 1
    herdr agent prompt "$NAME" "/exit" >/dev/null 2>&1 || true
    while ((waited < 10)); do
      herdr agent get "$NAME" >/dev/null 2>&1 || break
      sleep 1
      waited=$((waited + 1))
    done
    if herdr agent get "$NAME" >/dev/null 2>&1; then
      # ctrl+d quits when the editor is empty (pi); ctrl+c twice is the fallback.
      herdr agent send-keys "$NAME" ctrl+d >/dev/null 2>&1 || true
      sleep 1
      herdr agent send-keys "$NAME" ctrl+c >/dev/null 2>&1 || true
      sleep 1
      herdr agent send-keys "$NAME" ctrl+c >/dev/null 2>&1 || true
      waited=0
      while ((waited < 10)); do
        herdr agent get "$NAME" >/dev/null 2>&1 || break
        sleep 1
        waited=$((waited + 1))
      done
    fi
  fi
  if herdr agent get "$NAME" >/dev/null 2>&1; then
    die "$NAME is still running in $pane — quit it by hand, then rerun" 1
  fi

  # The pane must be at a shell prompt again; the agent start below validates it.
  herdr agent start "$NAME" --kind "${kind:-pi}" --pane "$pane" --timeout "$START_TIMEOUT_MS" -- ${NATIVE_ARGS[@]+"${NATIVE_ARGS[@]}"} >&2 ||
    die "could not start ${kind:-pi} in $pane (is the shell prompt back?)"
  pane_stable "$NAME"

  # Older state files recorded no tab; take it from the agent now.
  if [[ -z "$tab" ]]; then
    tab=$(herdr agent get "$NAME" 2>/dev/null |
      jq -r '.result.agent.tab_id // empty' 2>/dev/null || true)
    if [[ -n "$tab" ]]; then
      jq --arg tab "$tab" '. + {tab:$tab}' "$state" >"$state.tmp" && mv "$state.tmp" "$state"
    fi
  fi

  echo "AGENT=$NAME" >&2
  echo "PANE=$pane" >&2
  echo "TAB=$tab" >&2
  echo "KIND=${kind:-pi}" >&2
  echo "MODEL=$(agent_model_label "${kind:-pi}")" >&2
  echo "REPO=$REPO" >&2
  echo "STATE=restarted" >&2
}

cmd_send() {
  [[ -n "$NAME" ]] || die "send needs a name" 2
  local -a keys=()
  [[ -n "$REQUEST" ]] && keys+=("$REQUEST")
  keys+=(${NATIVE_ARGS[@]+"${NATIVE_ARGS[@]}"})
  ((${#keys[@]} > 0)) || die "send needs at least one key" 2
  herdr agent send-keys "$NAME" "${keys[@]}"
}
cmd_read() {
  [[ -n "$NAME" ]] || die "read needs a name" 2
  herdr agent read "$NAME" --source recent-unwrapped --lines "$LINES"
  # Scrollback is not the record: a child's report lands in the caller's inbox.
  # Say so here, at the moment the caller is polling, instead of in a doc.
  local boss dir n
  if boss=$(resolve_boss 2>/dev/null) && dir=$(inbox_dir "$boss") && [[ -d "$dir" ]]; then
    n=$(inbox_files "$dir" "" | wc -l)
    if ((n > 0)); then
      echo "herdr-agent: $boss has $n unread report(s) in the inbox (read them with `inbox read`, or wait for the next one with `inbox wait`; do not loop on read)" >&2
    fi
  fi
}

cmd_state() {
  [[ -n "$NAME" ]] || die "state needs a name" 2
  printf '%s\n' "$(agent_state "$NAME")"
}

# Close the session recorded for <name>.
close_named() {
  local name=$1 state pane tab
  state=$(state_file "$name")
  if [[ ! -f "$state" ]]; then
    echo "herdr-agent: $name is not registered" >&2
    return 1
  fi
  pane=$(state_field "$state" pane)
  tab=$(state_field "$state" tab)
  # Close the workspace we created (it takes its tab with it), else the tab we
  # created, else just the pane: never a workspace/tab we did not create.
  # A worktree workspace also owns a git worktree on disk: remove it too (no
  # --force — a dirty worktree is left alone and reported).
  local workspace ws_owned topology repo_path wt_key
  workspace=$(state_field "$state" workspace)
  ws_owned=$(state_field "$state" workspace_owned)
  topology=$(state_field "$state" topology)
  repo_path=$(state_field "$state" repo)
  wt_key=""
  if [[ "$topology" == "worktree" && -n "$repo_path" ]]; then
    wt_key=$(printf '%s--%s' "$(basename "$(dirname "$repo_path")")" "$(basename "$repo_path")" |
      LC_ALL=C sed 's/[^A-Za-z0-9._-]/-/g')
  fi
  # Drop the worktree registry entry once the checkout is gone; a checkout that
  # could not be removed keeps its entry so a later cleanup still sees it.
  drop_worktree_registry() {
    [[ -n "$wt_key" && ! -d "$repo_path" ]] && rm -f "$WORKTREE_REGISTRY/$wt_key.json"
    return 0
  }
  if [[ "$ws_owned" == "true" && -n "$workspace" ]]; then
    if [[ "$topology" == "worktree" ]]; then
      if herdr worktree remove --workspace "$workspace" >/dev/null 2>&1; then
        rm -f "$state"
        drop_worktree_registry
        echo "closed worktree workspace $workspace ($name)" >&2
        return 0
      fi
      echo "herdr-agent: could not remove the worktree for $workspace (uncommitted changes?) — closing the workspace only" >&2
    fi
    herdr workspace close "$workspace" >/dev/null 2>&1 &&
      { rm -f "$state"; echo "closed workspace $workspace ($name)" >&2; return 0; }
  fi
  if [[ "$(state_field "$state" tab_owned)" == "true" && -n "$tab" ]]; then
    herdr tab close "$tab" >/dev/null 2>&1 || herdr pane close "$pane" >/dev/null 2>&1 || true
  elif [[ -n "$pane" ]]; then
    herdr pane close "$pane" >/dev/null 2>&1 || true
  fi
  rm -f "$state"
  echo "closed $name (tab ${tab:-none}, pane ${pane:-unknown})" >&2
}

cmd_close() {
  [[ -n "$NAME" ]] || die "close needs a name" 2
  close_named "$NAME" || exit 1
}

# Close every recorded session, optionally only one kind: the explicit cleanup
# for the end of a task (there is no TTL; sessions live until closed).
cmd_reap() {
  if [[ -n "$NAME" || -n "$REQUEST" ]]; then
    die "reap takes no arguments — use --kind KIND to filter" 2
  fi
  [[ -d "$STATE_DIR" ]] || { echo "no agents registered" >&2; return 0; }
  local f name kind closed=0
  for f in "$STATE_DIR"/*.json; do
    [[ -f "$f" ]] || continue
    name=$(state_field "$f" agent)
    kind=$(state_field "$f" kind)
    [[ -n "$name" ]] || continue
    if [[ -n "$KIND" && "$kind" != "$KIND" ]]; then
      continue
    fi
    close_named "$name"
    closed=$((closed + 1))
  done
  if ((closed == 0)); then
    echo "nothing to reap" >&2
  fi
}

cmd_list() {
  [[ -d "$STATE_DIR" ]] || { echo "no agents registered" >&2; return 0; }
  local f name pane tab kind repo state parent
  printf '%-14s %-8s %-10s %-10s %-8s %-25s %-14s %-24s %s\n' \
    NAME KIND STATE PANE TAB CREATED SESSION PARENT REPO
  for f in "$STATE_DIR"/*.json; do
    [[ -f "$f" ]] || continue
    name=$(state_field "$f" agent)
    pane=$(state_field "$f" pane)
    tab=$(state_field "$f" tab)
    kind=$(state_field "$f" kind)
    repo=$(state_field "$f" repo)
    parent=$(state_field "$f" parent)
    state=$(agent_state "$name")
    printf '%-14s %-8s %-10s %-10s %-8s %-25s %-14s %-24s %s\n' \
      "$name" "$kind" "$state" "$pane" "$tab" "$(state_field "$f" created)" \
      "$(state_field "$f" session)" "${parent:--}" "$repo"
  done
}

# --- Boss pattern: delegate / report / inbox / watch -------------------------
#
# A boss delegates and returns at once; the child reports back with `report`,
# which writes an immutable file into the boss's inbox and then notifies the
# boss. The inbox is the record, the notification only a hint: a boss that
# missed it still finds the report with `inbox`.

INBOX_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/harness/inbox"
# Kinds the watcher writes; everything else in the inbox came from the child.
WATCH_KINDS="blocked stalled gone expired"
WATCH_POLL=5
WATCH_GRACE=${HERDR_WATCH_GRACE:-90s}
WATCH_GONE_AFTER=3
# How a watcher stops a child that is still working when its lifetime runs out.
# The lifetime exists because a run can spin for hours inside one turn (a repeated
# identical tool call), and pi has no ceiling of its own: watching is not stopping.
# interrupt keeps the transcript readable for the boss; close throws it away.
WATCH_STOP=${HERDR_WATCH_STOP:-interrupt}
WATCH_STOP_POLL=1  # seconds between state checks while stopping
WATCH_STOP_WAIT=5  # seconds to give a key before trying the next one

# File-system safe form of a name or pane id (w23:p1 -> w23_p1).
safe_name() {
  local s
  s=$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')
  [[ "$s" == .* ]] && s="_$s"
  printf '%s' "$s"
}

# One line for a prompt / notification / header: control characters
# (newlines, tabs, escapes) become spaces.
one_line() { printf '%s' "$1" | tr '[:cntrl:]' ' '; }

# A positive duration for the watcher (2h, 90s, 15m, 30); 1 when invalid.
valid_watch_duration() {
  [[ "$1" =~ ^[0-9]+[smh]?$ ]] || return 1
  [[ "${1%[smh]}" =~ [1-9] ]]
}

inbox_dir() { printf '%s/%s' "$INBOX_ROOT" "$(safe_name "$1")"; }
watch_dir() { printf '%s/.watch' "$(inbox_dir "$1")"; }

ensure_inbox() {
  local dir
  dir=$(inbox_dir "$1")
  (umask 077 && mkdir -p "$dir/done" "$dir/.watch") || die "cannot create $dir" 1
  printf '%s' "$dir"
}

script_path() {
  readlink -f "$0" 2>/dev/null ||
    printf '%s/%s' "$(cd "$(dirname "$0")" && pwd)" "$(basename "$0")"
}

# The agent name of a pane, empty when the pane runs no named agent.
pane_agent_name() {
  [[ -n "$1" ]] || return 0
  herdr agent get "$1" 2>/dev/null | jq -r '.result.agent.name // empty' 2>/dev/null || true
}

# --boss, else $HERDR_BOSS, else this pane's agent name, else this pane's id.
resolve_boss() {
  local name
  if [[ -n "$BOSS" ]]; then printf '%s' "$BOSS"; return 0; fi
  if [[ -n "${HERDR_BOSS:-}" ]]; then printf '%s' "$HERDR_BOSS"; return 0; fi
  name=$(pane_agent_name "${HERDR_PANE_ID:-}")
  if [[ -n "$name" ]]; then printf '%s' "$name"; return 0; fi
  [[ -n "${HERDR_PANE_ID:-}" ]] || return 1
  printf '%s' "$HERDR_PANE_ID"
}

# --from, else this pane's agent name, else this pane's id.
resolve_from() {
  local name
  if [[ -n "$FROM" ]]; then printf '%s' "$FROM"; return 0; fi
  name=$(pane_agent_name "${HERDR_PANE_ID:-}")
  if [[ -n "$name" ]]; then printf '%s' "$name"; return 0; fi
  [[ -n "${HERDR_PANE_ID:-}" ]] || return 1
  printf '%s' "$HERDR_PANE_ID"
}

header_field() { sed -n "1,6s/^$2: //p" "$1" 2>/dev/null | head -n 1; }

is_watch_kind() { [[ " $WATCH_KINDS " == *" $1 "* ]]; }

# write_inbox <boss> <from> <kind>  (body on stdin) -> prints the new file.
# Files are never overwritten: <from>-<YYYYmmdd-HHMMSS>[-N][.<kind>].md, written
# to a temp file first and then linked into place. ln (or mv -n where hard links
# are not supported) refuses an existing name, so two reports in the same second
# both survive and a reader never sees half a report.
WRITE_INBOX_MAX_TRIES=100
write_inbox() {
  local boss=$1 from=$2 kind=$3 dir stamp base suffix="" path tmp n=1
  dir=$(ensure_inbox "$boss") || return 1
  stamp=$(date +%Y%m%d-%H%M%S)
  [[ "$kind" == "report" ]] || suffix=".$kind"
  base="$(safe_name "$from")-$stamp"
  tmp=$(mktemp "$dir/.tmp.XXXXXX") || return 1
  if ! {
    printf 'from: %s\nto: %s\nat: %s\nkind: %s\n\n' \
      "$(one_line "$from")" "$(one_line "$boss")" "$(date -Iseconds)" "$kind"
    cat
  } >"$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  path="$dir/$base$suffix.md"
  while ((n <= WRITE_INBOX_MAX_TRIES)); do
    if ln -- "$tmp" "$path" 2>/dev/null; then
      rm -f "$tmp"
      printf '%s' "$path"
      return 0
    fi
    # No hard links on this file system: mv -n never replaces an existing file.
    if [[ ! -e "$path" ]] && mv -n -- "$tmp" "$path" 2>/dev/null && [[ ! -e "$tmp" ]]; then
      printf '%s' "$path"
      return 0
    fi
    n=$((n + 1))
    path="$dir/$base-$n$suffix.md"
  done
  rm -f "$tmp"
  return 1
}

# notify_boss <boss> <from> <kind> <path>: a one-line prompt into the boss's
# pane when it is an agent, else a Herdr notification (a person reads it).
# Never fails: the inbox file is already written.
notify_boss() {
  local boss=$1 from=$2 kind=$3 path=$4 label out code sound="done" target=$1
  case "$kind" in
    report) label="report" ;;
    question) label="question" ;;
    board) label="board" ;;
    blocked) label="child blocked" ;;
    stalled) label="child stopped without a report" ;;
    gone) label="child gone" ;;
    expired) label="watch expired" ;;
    *) label="inbox ($kind)" ;;
  esac
  # The prompt goes into the boss's input line: it must stay one line.
  boss=$(one_line "$boss")
  from=$(one_line "$from")
  path=$(one_line "$path")
  if ! herdr_reachable; then
    echo "herdr-agent: warning: no Herdr server — $boss was not notified (the report is in the inbox)" >&2
    echo "NOTIFY=none" >&2
    return 0
  fi
  if herdr agent get "$target" >/dev/null 2>&1; then
    if out=$(herdr agent prompt "$target" "$label ($from): $path" 2>&1); then
      echo "NOTIFY=prompt" >&2
      return 0
    fi
    code=$(jq -r '.error.code // "error"' <<<"$out" 2>/dev/null || echo error)
    echo "herdr-agent: warning: could not prompt $boss ($code) — showing a notification instead" >&2
    sound=request
  fi
  if herdr notification show "$label ($from -> $boss)" --body "$path" --sound "$sound" >/dev/null 2>&1; then
    echo "NOTIFY=notification" >&2
  else
    echo "herdr-agent: warning: could not notify $boss (the report is in the inbox)" >&2
    echo "NOTIFY=none" >&2
  fi
}

# The watcher of <child> under <boss>: its lock dir and pid, if it is alive.
watcher_pid() {
  local lock pid
  lock="$(watch_dir "$1")/$(safe_name "$2").lock"
  pid=$(cat "$lock/pid" 2>/dev/null || true)
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && printf '%s' "$pid"
}

# Stop the watcher of <child> under <boss> (if any) and drop its lock. Waits a
# little for it to exit so that it cannot touch the new delegation's marker.
WATCHER_STOP_WAIT=20 # tenths of a second
replace_watcher() {
  local boss=$1 child=$2 pid i=0
  pid=$(watcher_pid "$boss" "$child" || true)
  [[ -n "$pid" ]] || return 0
  echo "herdr-agent: $child already had a watcher ($pid) — replacing it" >&2
  kill "$pid" 2>/dev/null || true
  while kill -0 "$pid" 2>/dev/null && ((i < WATCHER_STOP_WAIT)); do
    sleep 0.1
    i=$((i + 1))
  done
  rm -rf -- "$(watch_dir "$boss")/$(safe_name "$child").lock"
}

# A child manager gets the director's section instead: it may start children of
# its own, it does not edit, and it answers to the manager that started it.
manager_protocol_section() {
  local boss=$1 child=$2 self=$3
  cat <<EOF

---

## Your role (the section herdr-agent.sh delegate appended)

You are the manager (technical director) \`$child\` under \`$boss\`. You do not implement anything yourself. You read code, decide, and write the request that hands work to a child.

- You prepare the children yourself, requests included (do not ask the parent to write them):
  - Real work: \`$self worker <kind>-<purpose> --kind <cli> --repo ~/src/<repo>\`, then \`$self delegate <child> <request file> --boss $child\`. \`<cli>\` is claude unless the board says that CLI is out — read \`$self board\` first and use the CLI it names. When the work has to call MCP tools itself (Linear, Notion, a browser), use \`--kind grok\`: codex and agy have few MCP servers, grok can call them inside the session. Say which CLI in the request, so the child does not rebuild the tool call by hand.
  - A child manager: start it with \`$self manager --parent $child --label <purpose>\`, then hand it work with the same \`delegate\`. The depth limit is \`HARNESS_MANAGER_MAX_DEPTH\` (default 3 levels).
- One delegation per child. Never hand a child two requests at once (send the next after its report). Never let two children touch the same file.
- A child's report lands in your inbox: \`$self inbox $child\` (list) → \`read\` → \`ack\`. Check it at each milestone (the notification is only a hint; a missed one leaves the report in the inbox).
- Report to \`$boss\` once when the work is done: \`$self report $boss <report file> --from $child\`. Write it in English. Do not paste the child's report; summarise it as conclusion / files changed / what was checked / unresolved / the AI used, on an \`AI:\` line with its model name.
- Before you report, make sure no dev server or headless browser a child started is still running: \`ss -ltnp | grep -E 'next|vite'\` and \`ps -eo pid,etime,args | grep agent-browser/browsers\`. A process whose parent is \`systemd\` (pid 1) was orphaned by a finished child and nobody will collect it — kill it and say so in the report.
- Decide what you can decide. Pass up to \`$boss\` only scope calls, irreversible operations and approval dialogs.
- The repository is read-only for you (\`git log\` / \`status\` / \`diff\`). Editing, tests and commits are the child's work.
- Do not change files outside the scope you were given. Do not answer a child's approval dialog without the human's confirmation.
EOF
  local board
  if board=$(board_active_text); then
    cat <<EOF

## Standing instructions from the board (appended by herdr-agent.sh delegate)

A human put these on the shared board. They stay in force until retired: follow them, and pass the lines that concern the child into the requests you write. Read them again with \`$self board\`.
$board
EOF
  fi
}

# What a child of a given work kind produces. The prompt says what to do; this
# says what the done thing looks like, so "run this" and "design this" do not
# come back as the same artifact.
work_section() {
  case "$1" in
    orchestrate) cat <<'EOF'

---

## What you produce (work=orchestrate)

The deliverable is the change itself, run through the four phases and ending in a pull or merge request. Use `~/.local/share/harness/bin/phase-run.sh` for the phases and the TASK_FILE that came with the request. Do not stop at a plan or a patch file. Report the PR or MR URL, the branch, and any phase that did not pass.

You coordinate the phases; they do the work.
- Do not run tests, builds, linters or type checks yourself. That is a phase's job (`team-implement`, `team-review`) or a worker's. Running it here doubles the cost without changing the verdict.
- Do not edit files in the repository, and do not commit, push, create a branch or open a pull/merge request. The `deploy` phase does all of that. The one git write you make yourself is the `git switch <base>` that returns you to the base branch after the deploy phase; read-only git is fine.
- If the same check has come back twice, stop running it. Write the failing command, its output and the file it points at into the next phase's request or the TASK_FILE, and let the phase deal with it. Repeating a round does not fix what a re-run cannot fix.
- Before you report, make sure nothing you or your phases started is still running: dev servers (`next dev`, `pnpm dev`, `vite`) and headless browsers (`agent-browser`). Check with `ss -ltnp | grep -E 'next|vite'` and `ps -eo pid,etime,args | grep agent-browser/browsers`. A process whose parent is `systemd` (pid 1) was orphaned by a finished phase and nobody will collect it. Kill your own by port or pid, close browsers with `agent-browser close`. Leaving them up for a day costs gigabytes; do not report while they are still alive.
EOF
      ;;
    architect) cat <<'EOF'

---

## What you produce (work=architect)

The deliverable is a design memo, not a change. Read the code you need, then write one Markdown file under `~/.local/share/harness/tasks/<repo>/research/` named `<purpose>-design.md`, or the path the request gives you.
- Sketch two shapes for the change: the types, the signatures, the module boundaries. Name each shape and what state each one owns.
- Pick one and give the reasons, in terms of what the caller has to know and where the state lives. Name what the other shape gives up.
- Do not edit code, tests, or configuration. Do not commit and do not push.
- Report the file path, the pick, and the two or three open questions, and nothing else.
EOF
      ;;
    consult) cat <<'EOF'

---

## What you produce (work=consult)

The deliverable is an answer, not a change and not a file. Gather the facts from the code, the logs, or the tools the request names, and report:
- the conclusion first, in one or two sentences;
- the evidence, each fact with the command, path, or source it came from;
- what you could not establish.
Do not create or edit any file. Do not commit. If the answer is long, keep it in the report body.

You may call `~/.local/share/harness/bin/external-ask.sh` once for an outside opinion. It creates no session. Everything else on the off-limits list stays off limits.
EOF
      ;;
  esac
}

protocol_section() {
  local boss=$1 child=$2 self=$3 role=${4:-worker} work=${5:-}
  if [[ "$role" == "manager" ]]; then
    manager_protocol_section "$boss" "$child" "$self"
    return 0
  fi
  cat <<EOF

---

## How to report (the section herdr-agent.sh delegate appended)

You are a child agent named \`$child\`, given work by the boss \`$boss\`. The boss does not watch this screen. Send the result with the command below.

- When you are done, write the report in Markdown, in English, and send it **once**:
  \`$self report $boss <report file> --from $child\`
  (pass \`-\` instead of the report file to send the body on stdin)
- The report says: what you did / the files you changed / what you checked (the commands you ran and their results) / anything unresolved or needing a decision / **the AI you used, on an \`AI:\` line with its model name**
- **Before you start, once**, run \`~/.local/share/harness/bin/preflight.sh .\` and copy only the \`MISS\` lines into the report. Do not re-probe with \`command -v tsc\` or \`ls node_modules/.bin/*\`.
- If \`node_modules\` is missing or \`pnpm install\` is needed, say so in the report. Do not run checks the request does not ask for as a completion condition (builds, starting a dev server, and so on).
- If you need to ask a question or make a judgment call, stop there, write the question, and send it with \`--kind question\`. Do not wait in the terminal for an answer.
- Do not start or consult other agents (\`herdr agent start\`, \`herdr-agent.sh ensure\` / \`delegate\`, \`external-review\`, subagents, and any task-delegation tool are all off limits).
- Do not change files outside the scope you were given.
EOF
  [[ -z "$work" ]] || work_section "$work"
}

cmd_delegate() {
  [[ -n "$NAME" ]] || die "delegate needs a child name" 2
  check_name "$NAME"
  [[ -n "$REQUEST" ]] || die "delegate needs a request file (or -)" 2
  [[ -f "$(state_file "$NAME")" ]] || die "$NAME is not registered — run ensure first" 2

  local prompt boss self child_safe wdir
  if [[ "$REQUEST" == "-" ]]; then prompt=$(cat); else
    [[ -f "$REQUEST" ]] || die "request file not found: $REQUEST" 2
    prompt=$(cat "$REQUEST")
  fi
  [[ -n "$prompt" ]] || die "empty request" 2
  boss=$(resolve_boss) || die "delegate needs --boss (or HERDR_BOSS, or run it inside a Herdr pane)" 2
  [[ "$boss" != "$NAME" ]] || die "$NAME cannot report to itself — pass --boss" 2
  # Who the child reports to, and what it may start. A manager-* child is a child
  # manager (it may hold children of its own); anything else is a worker. A child
  # manager can only report to the manager that started it: the record says who.
  local role rec_parent child_work
  role=worker
  case "$NAME" in manager-*) role=manager ;; esac
  rec_parent=$(state_field "$(state_file "$NAME")" parent)
  # What it was asked to produce. Only a worker carries one; a manager steers.
  child_work=$(state_field "$(state_file "$NAME")" work)
  [[ -z "$rec_parent" || "$rec_parent" == "$boss" ]] ||
    die "$NAME is a child manager of $rec_parent — delegate with --boss $rec_parent" 2
  if ((WATCH)); then
    valid_watch_duration "$WATCH_TIMEOUT" ||
      die "invalid --watch-timeout / HERDR_WATCH_TIMEOUT: $WATCH_TIMEOUT (e.g. 2h, 90m)" 2
    valid_watch_duration "$WATCH_GRACE" ||
      die "invalid HERDR_WATCH_GRACE: $WATCH_GRACE (e.g. 90s, 5m)" 2
  fi
  self=$(script_path)
  child_safe=$(safe_name "$NAME")
  wdir="$(ensure_inbox "$boss")/.watch"

  # Reports not older than this marker answer this delegation. It is taken
  # before the submit (a fast child may report within the same second) but only
  # becomes the child's marker once the submit went through: a failed delegate
  # leaves the previous watcher and its marker alone.
  local since_new
  since_new=$(mktemp "$wdir/.since.XXXXXX") || die "cannot write to $wdir" 1

  # One file per delegation, private to this user (ask keeps its fixed name):
  # a pending request is never overwritten by the next one.
  local request_dir="${TMPDIR:-/tmp}/harness-agent" request_path pointer
  (umask 077 && mkdir -p "$request_dir") || { rm -f "$since_new"; die "cannot create $request_dir" 1; }
  request_path=$(umask 077 && mktemp -d "$request_dir/$child_safe-$(date +%Y%m%d-%H%M%S)-XXXXXX") ||
    { rm -f "$since_new"; die "cannot create a request file in $request_dir" 1; }
  request_path="$request_path/request.md"
  if ! (umask 077 && { printf '%s\n' "$prompt"; protocol_section "$boss" "$NAME" "$self" "$role" "$child_work"; } >"$request_path"); then
    rm -f "$since_new"
    die "cannot write $request_path" 1
  fi
  pointer="Read $request_path and do exactly what it says; report back as its last section says."

  # --wait --until working only observes that the turn started. A short job can
  # go idle -> done without a visible working state, so stalled is not a failure;
  # only when the pointer still sits unsent in the input line is Enter pressed
  # once (the text itself is never typed twice).
  local out rc code tail_text
  out=$(herdr agent prompt "$NAME" "$pointer" --wait --until working --until blocked --timeout 8000 2>&1)
  rc=$?
  if ((rc != 0)); then
    code=$(jq -r '.error.code // "error"' <<<"$out" 2>/dev/null || echo error)
    case "$code" in
      agent_blocked)
        rm -f "$since_new"
        die "$NAME is blocked (an approval dialog?) — answer it first: herdr-agent.sh read $NAME" 1
        ;;
      agent_prompt_stalled | timeout)
        tail_text=$(herdr agent read "$NAME" --source recent-unwrapped --lines 6 2>/dev/null || true)
        if [[ "$tail_text" == *"$request_path"* && "$(agent_state "$NAME")" != "working" ]]; then
          herdr agent send-keys "$NAME" enter >/dev/null 2>&1 || true
          echo "herdr-agent: the request was still in the input line — pressed Enter once" >&2
        else
          echo "herdr-agent: no working state observed ($code) — the turn may already be over" >&2
        fi
        ;;
      *)
        rm -f "$since_new"
        die "could not submit to $NAME: $(one_line "$out")" 1
        ;;
    esac
  fi

  # The submit went through: this delegation supersedes the previous one.
  replace_watcher "$boss" "$NAME"
  mv -f -- "$since_new" "$wdir/$child_safe.since"

  # Who the child works for, on its record and its worktree's: herdr-cleanup.sh
  # can then follow the session by the boss name after the boss pane is gone.
  local state_path wt_reg
  state_path=$(state_file "$NAME")
  set_record_field "$state_path" boss "$boss" ||
    echo "herdr-agent: warning: could not record boss $boss on $NAME" >&2
  if [[ "$(state_field "$state_path" topology)" == "worktree" ]]; then
    wt_reg=$(worktree_registry_file "$(state_field "$state_path" repo)")
    set_record_field "$wt_reg" boss "$boss" || true
  fi

  local watch_pid="none" log="$wdir/$child_safe.log"
  if ((WATCH)); then
    # A session of its own, so the watcher outlives the shell that delegated
    # (tool runners kill their process group when a command returns).
    if command -v setsid >/dev/null 2>&1; then
      setsid "$self" watch "$NAME" --boss "$boss" --watch-timeout "$WATCH_TIMEOUT" \
        </dev/null >>"$log" 2>&1 &
    else
      nohup "$self" watch "$NAME" --boss "$boss" --watch-timeout "$WATCH_TIMEOUT" \
        </dev/null >>"$log" 2>&1 &
    fi
    watch_pid=$!
    disown "$watch_pid" 2>/dev/null || true
  fi

  echo "AGENT=$NAME" >&2
  echo "BOSS=$boss" >&2
  echo "REQUEST=$request_path" >&2
  echo "WATCH=$watch_pid" >&2
  echo "STATE=$(agent_state "$NAME")" >&2
}

cmd_report() {
  local boss=$NAME body from kind=${KIND:-report} path
  [[ -n "$boss" ]] || die "report needs the boss name" 2
  [[ -n "$REQUEST" ]] || die "report needs a report file (or -)" 2
  [[ "$kind" =~ ^[a-z]+$ ]] || die "invalid --kind: $kind" 2
  if [[ "$REQUEST" == "-" ]]; then body=$(cat); else
    [[ -f "$REQUEST" ]] || die "report file not found: $REQUEST" 2
    body=$(cat "$REQUEST")
  fi
  [[ -n "$body" ]] || die "empty report" 2
  from=$(resolve_from) || die "report needs --from (no Herdr pane to name the sender)" 2

  path=$(printf '%s\n' "$body" | write_inbox "$boss" "$from" "$kind") ||
    die "could not write to the inbox of $boss" 1
  echo "INBOX=$path" >&2
  printf '%s\n' "$path"
  notify_boss "$boss" "$from" "$kind" "$path"
}

# Unread inbox files of <dir>, oldest first, optionally only from <child>.
inbox_files() {
  local dir=$1 child=$2 f
  # ls -tr: modification time, oldest first (names start with the sender).
  while IFS= read -r f; do
    [[ -f "$f" ]] || continue
    if [[ -n "$child" && "$(header_field "$f" from)" != "$child" ]]; then
      continue
    fi
    printf '%s\n' "$f"
  done < <(ls -1tr -- "$dir"/*.md 2>/dev/null)
}

INBOX_ACTIONS="list read ack clear wait"

# The inbox file an ack names: a path in the inbox, or its file name.
inbox_file_arg() {
  local dir=$1 arg=$2 f
  if [[ "$arg" == */* ]]; then f=$arg; else f="$dir/$arg"; fi
  [[ "${f##*/}" == *.md && "${f##*/}" != .* && -f "$f" ]] || return 1
  [[ "$(cd "$(dirname "$f")" && pwd -P)" == "$(cd "$dir" && pwd -P)" ]] || return 1
  printf '%s' "$f"
}

cmd_inbox() {
  local boss=$NAME action=${REQUEST:-list} child=$TARGET dir f n=0
  # Action first (inbox read child-a): the boss is resolved like --boss.
  # A boss literally named list / read / ack / clear needs --boss.
  if [[ -n "$boss" && " $INBOX_ACTIONS " == *" $boss "* ]]; then
    [[ -z "$TARGET" ]] || die "unexpected argument: $TARGET" 2
    action=$boss
    child=$REQUEST
    boss=""
  fi
  if [[ -z "$boss" ]]; then
    boss=$(resolve_boss) || die "inbox needs the boss name (or --boss / HERDR_BOSS)" 2
  fi
  dir=$(inbox_dir "$boss")
  # What the last read printed: ack without a file acks only these.
  local last_read="$dir/.last-read"

  case "$action" in
    list)
      [[ -d "$dir" ]] || { echo "no inbox for $boss" >&2; return 0; }
      printf '%-9s %-26s %-16s %s\n' KIND AT FROM FILE
      while IFS= read -r f; do
        printf '%-9s %-26s %-16s %s\n' "$(header_field "$f" kind)" "$(header_field "$f" at)" \
          "$(header_field "$f" from)" "$f"
        n=$((n + 1))
      done < <(inbox_files "$dir" "$child")
      ((n > 0)) || echo "nothing unread for $boss" >&2
      ;;
    read)
      local printed=()
      while IFS= read -r f; do
        ((n > 0)) && printf '\n'
        printf '===== %s\n' "$f"
        cat "$f"
        printed+=("$f")
        n=$((n + 1))
      done < <(inbox_files "$dir" "$child")
      if [[ -d "$dir" ]]; then
        if ((n > 0)); then printf '%s\n' "${printed[@]}" >"$last_read"; else rm -f "$last_read"; fi
      fi
      ((n > 0)) || echo "nothing unread for $boss" >&2
      ;;
    ack)
      # ack <file>: that file. ack [<child>]: what the last read printed (from
      # <child> only, when named) — never a report that came in after the read.
      if [[ "$child" == *.md || "$child" == */* ]]; then
        f=$(inbox_file_arg "$dir" "$child") || die "not an unread file of the inbox of $boss: $child" 2
        mv -- "$f" "$dir/done/" || die "could not ack $f" 1
        echo "acked 1 file(s) for $boss" >&2
        return 0
      fi
      if [[ ! -f "$last_read" ]]; then
        echo "nothing to ack for $boss: run read first, or name the file (ack <file>)" >&2
        return 0
      fi
      local rest=()
      while IFS= read -r f; do
        [[ -f "$f" ]] || continue
        if [[ -n "$child" && "$(header_field "$f" from)" != "$child" ]]; then
          rest+=("$f")
          continue
        fi
        mv -- "$f" "$dir/done/" && n=$((n + 1))
      done <"$last_read"
      if ((${#rest[@]} > 0)); then printf '%s\n' "${rest[@]}" >"$last_read"; else rm -f "$last_read"; fi
      echo "acked $n file(s) for $boss" >&2
      ;;
    clear)
      [[ -d "$dir" ]] || { echo "no inbox for $boss" >&2; return 0; }
      rm -f -- "$dir"/done/*.md "$dir"/.tmp.*
      # Leftovers of watchers that are gone (a live watcher keeps its files).
      local lock name pid
      for lock in "$dir"/.watch/*.lock; do
        [[ -d "$lock" ]] || continue
        pid=$(cat "$lock/pid" 2>/dev/null || true)
        [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && continue
        rm -rf -- "$lock"
      done
      for f in "$dir"/.watch/*.since "$dir"/.watch/*.log; do
        [[ -e "$f" ]] || continue
        name=${f##*/}
        name=${name%.*}
        [[ -d "$dir/.watch/$name.lock" ]] && continue
        rm -f -- "$f"
      done
      echo "cleared read reports and stale watcher files for $boss (unread ones are kept)" >&2
      ;;
    wait)
      # Block until an unread report exists, then print it. One call replaces a
      # polling loop of reads: drain with `read`, then wait once for the next.
      local limit waited=0 f i
      local -a fresh
      limit=$(timeout_seconds "$TIMEOUT") || exit 2
      if [[ ! -d "$dir" ]]; then dir=$(ensure_inbox "$boss") || exit 1; fi
      while :; do
        fresh=()
        while IFS= read -r f; do fresh+=("$f"); done < <(inbox_files "$dir" "$child")
        if ((${#fresh[@]} > 0)); then
          printf '%s\n' "${fresh[@]}" >"$last_read"
          i=0
          for f in "${fresh[@]}"; do
            ((i > 0)) && printf '\n'
            printf '===== %s\n' "$f"
            cat -- "$f"
            i=$((i + 1))
          done
          echo "waited ${waited}s — ${#fresh[@]} report(s); ack them once read" >&2
          return 0
        fi
        ((waited >= limit)) && break
        sleep 2 &
        wait $! 2>/dev/null
        waited=$((waited + 2))
      done
      echo "nothing unread for $boss in ${limit}s (read shows scrollback, list shows the unread)" >&2
      return 3
      ;;
    *) die "unknown inbox action: $action (list | read | ack | clear | wait)" 2 ;;
  esac
}

# --- Board: instructions that outlive one report -----------------------------
#
# The inbox is per boss and holds something to read once. The board is shared and
# holds standing instructions — a human's "from now on, use codex" — which every
# manager follows until they are retired. The entry file is the record; a post is
# also copied into each manager's inbox (kind: board), so a session that is already
# running gets it through the same notification the inbox uses. Acking that copy
# only clears the delivery: the instruction stays in force until `board retire`.
BOARD_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/harness/board"
BOARD_SCOPES="managers all"
BOARD_LOCK_WAIT=50 # tenths of a second; a post takes milliseconds

ensure_board() {
  (umask 077 && mkdir -p "$BOARD_ROOT/retired") || die "cannot create $BOARD_ROOT" 1
  printf '%s' "$BOARD_ROOT"
}

# Entry files, oldest first (names start with the id, so this is id order).
board_files() {
  local f
  for f in "$BOARD_ROOT"/[0-9]*-*.md; do
    [[ -f "$f" ]] && printf '%s\n' "$f"
  done
}

# An entry with `until: YYYY-MM-DD` already behind us is no longer in force.
board_expired() {
  local until
  until=$(header_field "$1" until)
  [[ -n "$until" && "$until" < "$(date +%Y-%m-%d)" ]]
}

board_active_files() {
  local f
  while IFS= read -r f; do
    board_expired "$f" || printf '%s\n' "$f"
  done < <(board_files)
}

# Everything after the header block.
board_body() { sed '1,/^$/d' "$1"; }

# The first line with something on it, cut to one display line.
board_first_line() {
  local line
  line=$(one_line "$(board_body "$1" | sed -n '/[^[:space:]]/{p;q;}')")
  (( ${#line} > 96 )) && line="${line:0:95}…"
  printf '%s' "$line"
}

board_line() {
  printf '#%-3s %s  %-14s %s\n' "$(header_field "$1" id)" \
    "$(header_field "$1" at | cut -c1-16)" "$(header_field "$1" from)" "$(board_first_line "$1")"
}

# One post at a time: the id comes from the entries, so two posters must not read
# the same one. A lock a minute old is a post that died, not one that is running.
board_lock() {
  local lock="$BOARD_ROOT/.lock" i=0
  mkdir -p "$BOARD_ROOT" 2>/dev/null || true
  while ! mkdir "$lock" 2>/dev/null; do
    if [[ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]]; then
      rmdir "$lock" 2>/dev/null || true
      continue
    fi
    i=$((i + 1))
    ((i <= BOARD_LOCK_WAIT)) || die "the board is locked ($lock) — is another post running?" 1
    sleep 0.1
  done
}
board_unlock() { rmdir "$BOARD_ROOT/.lock" 2>/dev/null || true; }

board_next_id() {
  local f id n=0
  while IFS= read -r f; do
    id=$(header_field "$f" id)
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    if ((10#$id > n)); then n=$((10#$id)); fi
  done < <(board_files)
  printf '%04d' $((n + 1))
}

# <id> -> its file, active or retired.
board_find() {
  local id=$1 want f
  [[ "$id" =~ ^[0-9]+$ ]] || return 1
  want=$(printf '%04d' "$((10#$id))")
  for f in "$BOARD_ROOT/$want-"*.md "$BOARD_ROOT/retired/$want-"*.md; do
    if [[ -f "$f" ]]; then
      printf '%s' "$f"
      return 0
    fi
  done
  return 1
}

# Who reads the board. managers: every recorded manager. all: those plus every
# boss that already has an inbox (the PMs the managers report to).
board_targets() {
  local scope=$1 f name d
  for f in "$STATE_DIR"/*.json; do
    [[ -f "$f" ]] || continue
    [[ -n "$(state_field "$f" manager_repo)" ]] || continue
    name=$(state_field "$f" agent)
    [[ -n "$name" ]] && printf '%s\n' "$name"
  done
  [[ "$scope" == "all" ]] || return 0
  for d in "$INBOX_ROOT"/*/; do
    [[ -d "$d" ]] || continue
    name=$(basename "$d")
    [[ "$name" == .* ]] && continue
    printf '%s\n' "$name"
  done
}

board_input() {
  if [[ -z "$REQUEST" ]]; then
    [[ -t 0 ]] && die "board post needs a file or - (stdin)" 2
    cat
  elif [[ "$REQUEST" == "-" ]]; then
    cat
  elif [[ -f "$REQUEST" ]]; then
    cat "$REQUEST"
  else
    die "board entry file not found: $REQUEST" 2
  fi
}

board_summary() {
  local f n=0 expired=0
  while IFS= read -r f; do
    if board_expired "$f"; then
      expired=$((expired + 1))
      continue
    fi
    board_line "$f"
    n=$((n + 1))
  done < <(board_files)
  if ((n == 0)); then
    printf 'none'
    if ((expired > 0)); then printf ' (%d expired)' "$expired"; fi
    printf '\n'
  elif ((expired > 0)); then
    printf '(%d expired, still on disk)\n' "$expired"
  fi
}

board_read() {
  local id=${REQUEST:-} f n=0
  if [[ -n "$id" ]]; then
    f=$(board_find "$id") || die "no board entry #$id" 2
    printf '%s\n' "$f"
    cat "$f"
    return 0
  fi
  while IFS= read -r f; do
    printf '=== %s\n' "$f"
    cat "$f"
    printf '\n'
    n=$((n + 1))
  done < <(board_active_files)
  ((n > 0)) || printf 'none\n'
}

board_history() {
  local f n=0
  for f in "$BOARD_ROOT"/retired/*.md; do
    [[ -f "$f" ]] || continue
    board_line "$f"
    n=$((n + 1))
  done
  ((n > 0)) || printf 'none\n'
}

board_post() {
  local body from scope until self id stamp path tmp targets boss inbox inbox_body
  body=$(board_input) || return 1
  [[ -n "${body//[[:space:]]/}" ]] || die "the board entry is empty" 2
  scope=${SCOPE:-managers}
  until=${UNTIL:-}
  [[ " $BOARD_SCOPES " == *" $scope "* ]] || die "--scope must be one of: $BOARD_SCOPES" 2
  [[ -z "$until" || "$until" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
    die "--until needs YYYY-MM-DD (got: $until)" 2
  self=$(script_path)
  from=$(resolve_from 2>/dev/null || true)
  [[ -n "$from" ]] || from="human"

  ensure_board >/dev/null
  board_lock
  id=$(board_next_id)
  stamp=$(date +%Y%m%d-%H%M%S)
  path="$BOARD_ROOT/$id-$stamp.md"
  tmp=$(mktemp "$BOARD_ROOT/.tmp.XXXXXX") || {
    board_unlock
    die "cannot write to $BOARD_ROOT" 1
  }
  {
    printf 'id: %s\nfrom: %s\nat: %s\nscope: %s\n' \
      "$id" "$(one_line "$from")" "$(date -Iseconds)" "$scope"
    if [[ -n "$until" ]]; then printf 'until: %s\n' "$until"; fi
    printf '\n%s\n' "$body"
  } >"$tmp"
  # ln refuses an existing name; the id is unique here, so one attempt is enough.
  if ! { ln -- "$tmp" "$path" 2>/dev/null || mv -n -- "$tmp" "$path"; }; then
    rm -f -- "$tmp"
    board_unlock
    die "cannot write the board entry" 1
  fi
  rm -f -- "$tmp"
  board_unlock
  printf 'BOARD=%s\n' "$path"

  inbox_body=$(printf 'Standing instruction on the board (kind: board). It stays in force until retired.\n\n%s\n\n--\nboard #%s · %s\nretire it: %s board retire %s\n' \
    "$body" "$id" "$path" "$self" "$id")
  targets=$(board_targets "$scope" | sort -u)
  for boss in $targets; do
    if ! inbox=$(printf '%s\n' "$inbox_body" | write_inbox "$boss" board board); then
      echo "herdr-agent: warning: could not copy the board entry to the inbox of $boss" >&2
      continue
    fi
    echo "INBOX[$boss]=$inbox" >&2
    # Prompt the ones that are running; a boss with no pane only gets the file.
    if herdr_reachable && herdr agent get "$boss" >/dev/null 2>&1; then
      notify_boss "$boss" "#$id" board "$inbox"
    else
      echo "NOTIFY[$boss]=none" >&2
    fi
  done
}

board_retire() {
  local id_list=${REQUEST:-} id f dest
  [[ -n "$id_list" ]] || die "board retire needs an id (board retire 3)" 2
  ensure_board >/dev/null
  for id in ${id_list//,/ }; do
    f=$(board_find "$id") || die "no board entry #$id" 2
    case "$f" in
      "$BOARD_ROOT"/retired/*)
        printf 'ALREADY_RETIRED=%s\n' "$f"
        continue
        ;;
    esac
    dest="$BOARD_ROOT/retired/$(basename "$f")"
    mv -n -- "$f" "$dest" || die "could not retire $f" 1
    printf 'RETIRED=%s\n' "$dest"
  done
}

cmd_board() {
  local action=${NAME:-active}
  case "$action" in
    active|list) board_summary ;;
    read) board_read ;;
    post) board_post ;;
    retire) board_retire ;;
    retired|history) board_history ;;
    *) die "unknown board action: $action (active | read | post | retire | retired)" 2 ;;
  esac
}

# The active entries as one block, for the request a child manager is given.
# Fails when the board is empty so a caller can skip the section.
board_active_text() {
  local f n=0
  while IFS= read -r f; do
    printf '\n#%s (%s, %s)\n%s\n' "$(header_field "$f" id)" "$(header_field "$f" from)" \
      "$(header_field "$f" at)" "$(board_body "$f")"
    n=$((n + 1))
  done < <(board_active_files)
  ((n > 0)) || return 1
}

# Has <child> reported to <boss> since the delegation marker?
child_reported() {
  local dir since f
  dir=$(inbox_dir "$1")
  since="$dir/.watch/$(safe_name "$2").since"
  [[ -f "$since" ]] || return 1
  for f in "$dir"/*.md "$dir"/done/*.md; do
    # Not older than the marker: a report in the same second still counts.
    [[ -f "$f" && ! "$f" -ot "$since" ]] || continue
    [[ "$(header_field "$f" from)" == "$2" ]] || continue
    is_watch_kind "$(header_field "$f" kind)" && continue
    return 0
  done
  return 1
}

# watch_note <kind> <what happened>: a watcher note in the inbox + notification.
watch_note() {
  local kind=$1 text=$2 path tail_text
  tail_text=$(herdr agent read "$NAME" --source recent-unwrapped --lines 40 2>/dev/null || true)
  path=$( {
    printf '%s\n\n' "$text"
    # shellcheck disable=SC2016 # the backticks are a Markdown fence
    printf 'tail of the pane (herdr agent read %s --lines 40):\n\n```\n%s\n```\n' "$NAME" "$tail_text"
  } | write_inbox "$BOSS" "$NAME" "$kind") || { echo "watch: could not write the $kind note" >&2; return 0; }
  echo "watch: $kind -> $path" >&2
  notify_boss "$BOSS" "$NAME" "$kind" "$path"
}

# stop_child_at_expiry: stop a child that is still working when the watcher's
# lifetime runs out, and print one sentence saying what was done (it goes into the
# .expired note, so the boss reads the note and the stop together). An idle or
# done child is left alone: its turn is already over.
stop_child_at_expiry() {
  local state waited
  state=$(agent_state "$NAME")
  if [[ "$state" != "working" ]]; then
    printf 'the child is %s, so it was not stopped.' "$state"
    return 0
  fi
  case "$WATCH_STOP" in
    none)
      printf 'the child is still working. It was not stopped (HERDR_WATCH_STOP=none).'
      return 0
      ;;
    close)
      if cmd_close >/dev/null 2>&1; then
        printf 'the child was still working, so the whole session was closed.'
      else
        printf 'the child is still working. Closing it was attempted and failed (close %s).' "$NAME"
      fi
      return 0
      ;;
  esac
  # Esc ends the turn in pi / claude / codex and leaves the scrollback in place.
  herdr agent send-keys "$NAME" esc >/dev/null 2>&1 || true
  waited=0
  while ((waited < WATCH_STOP_WAIT)); do
    sleep "$WATCH_STOP_POLL" &
    wait $! 2>/dev/null
    waited=$((waited + WATCH_STOP_POLL))
    state=$(agent_state "$NAME")
    [[ "$state" == "working" ]] || break
  done
  if [[ "$state" != "working" ]]; then
    printf 'the child was still working, so Esc ended its turn (now %s).' "$state"
    return 0
  fi
  # The TUI's own interrupt, for a run that did not take the Esc.
  herdr agent send-keys "$NAME" ctrl+c >/dev/null 2>&1 || true
  waited=0
  while ((waited < WATCH_STOP_WAIT)); do
    sleep "$WATCH_STOP_POLL" &
    wait $! 2>/dev/null
    waited=$((waited + WATCH_STOP_POLL))
    state=$(agent_state "$NAME")
    [[ "$state" == "working" ]] || break
  done
  if [[ "$state" != "working" ]]; then
    printf 'the child was still working, so Ctrl+C stopped it (now %s).' "$state"
    return 0
  fi
  printf 'the child is still working. Neither Esc nor Ctrl+C stopped it.'
  return 0
}

release_watch_lock() {
  [[ -n "${WATCH_LOCK:-}" ]] || return 0
  [[ "$(cat "$WATCH_LOCK/pid" 2>/dev/null)" == "$$" ]] && rm -rf "$WATCH_LOCK"
  return 0
}

# Started detached by delegate: watch one delegation until the child reports,
# stops without reporting, disappears, or the lifetime runs out. Polls the
# agent state (agent wait returns at once on a state that is already settled).
cmd_watch() {
  [[ -n "$NAME" ]] || die "watch needs a child name" 2
  [[ -n "$BOSS" ]] || die "watch needs --boss" 2
  local wdir lock life_s grace_s deadline now json state idle_since="" blocked_noted=0 fails=0 stopped
  # Checked here too: a watcher started by hand must not run with a broken clock.
  valid_watch_duration "$WATCH_TIMEOUT" || die "watch: invalid --watch-timeout: $WATCH_TIMEOUT" 2
  valid_watch_duration "$WATCH_GRACE" || die "watch: invalid HERDR_WATCH_GRACE: $WATCH_GRACE" 2
  case "$WATCH_STOP" in
    interrupt | close | none) ;;
    *) die "watch: invalid HERDR_WATCH_STOP: $WATCH_STOP (interrupt|close|none)" 2 ;;
  esac
  life_s=$(timeout_seconds "$WATCH_TIMEOUT") || exit 2
  grace_s=$(timeout_seconds "$WATCH_GRACE") || exit 2
  wdir="$(ensure_inbox "$BOSS")/.watch"
  lock="$wdir/$(safe_name "$NAME").lock"

  if ! mkdir "$lock" 2>/dev/null; then
    if [[ -n "$(watcher_pid "$BOSS" "$NAME" || true)" ]]; then
      echo "watch: $NAME is already watched — exiting" >&2
      return 0
    fi
    rm -rf "$lock"
    mkdir "$lock" 2>/dev/null || die "watch: cannot take $lock" 1
  fi
  printf '%s\n' "$$" >"$lock/pid"
  date -Iseconds >"$lock/started"
  # Only our own lock is removed: a newer delegate may already have replaced it
  # (it kills this watcher and takes over the lock and the .since marker).
  WATCH_LOCK=$lock
  trap release_watch_lock EXIT
  trap 'kill "$!" 2>/dev/null; exit 0' TERM INT
  echo "watch: $NAME -> $BOSS (pid $$, $(date -Iseconds))" >&2

  deadline=$(($(date +%s) + life_s))
  while :; do
    if child_reported "$BOSS" "$NAME"; then
      echo "watch: $NAME reported — done" >&2
      rm -f "$wdir/$(safe_name "$NAME").since"
      return 0
    fi
    now=$(date +%s)
    if ((now >= deadline)); then
      echo "watch: lifetime ($WATCH_TIMEOUT) over without a report — giving up" >&2
      stopped=$(stop_child_at_expiry)
      echo "watch: stop: $stopped" >&2
      watch_note expired "The watcher for $NAME hit its lifetime ($WATCH_TIMEOUT). No report yet. ${stopped} Check the pane, and delegate again to the same child if it is still working (that attaches a new watcher)."
      rm -f "$wdir/$(safe_name "$NAME").since"
      return 0
    fi

    if json=$(herdr agent get "$NAME" 2>/dev/null); then
      fails=0
      state=$(jq -r '.result.agent.agent_status // "unknown"' <<<"$json" 2>/dev/null || echo unknown)
    else
      fails=$((fails + 1))
      state=gone
    fi

    case "$state" in
      working)
        idle_since=""
        blocked_noted=0
        ;;
      blocked)
        idle_since=""
        if ((blocked_noted == 0)); then
          watch_note blocked "$NAME is blocked (an approval dialog?). No report yet."
          blocked_noted=1
        fi
        ;;
      idle | done)
        [[ -n "$idle_since" ]] || idle_since=$now
        if ((now - idle_since >= grace_s)); then
          watch_note stalled "$NAME has been $state for ${grace_s}s with no report."
          rm -f "$wdir/$(safe_name "$NAME").since"
          return 0
        fi
        ;;
      gone)
        if ((fails >= WATCH_GONE_AFTER)); then
          watch_note gone "$NAME was not found (the pane closed, or the Herdr server stopped). No report."
          rm -f "$wdir/$(safe_name "$NAME").since"
          return 0
        fi
        ;;
    esac
    # In the background + wait, so that a TERM from a newer delegate is handled
    # at once instead of after the sleep.
    sleep "$WATCH_POLL" &
    wait $! 2>/dev/null
  done
}

case "$CMD" in
  ensure) cmd_ensure ;;
  manager) cmd_manager ;;
  worker) cmd_worker ;;
  restart) cmd_restart ;;
  send) cmd_send ;;
  ask) cmd_ask ;;
  read) cmd_read ;;
  state) cmd_state ;;
  close) cmd_close ;;
  reap) cmd_reap ;;
  list) cmd_list ;;
  delegate) cmd_delegate ;;
  report) cmd_report ;;
  inbox) cmd_inbox ;;
  board) cmd_board ;;
  watch) cmd_watch ;;
  *) usage >&2; exit 2 ;;
esac
