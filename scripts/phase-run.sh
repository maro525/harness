#!/bin/bash
# phase-run.sh — run one workflow phase through a chosen CLI + model.
#
# The phase definitions (startproject / team-implement / team-review / deploy)
# follow docs/phase-contract.md. This script is the only place that knows how to
# launch each CLI headless, so a phase can move from Claude to pi to OpenCode
# without touching the phase definition.
#
# stdout: the phase's final message (### RESULT + ### SECTION)
# stderr: MAP= {source spec} per attempt, one line per failed attempt, then
#         PHASE= / RUNNER= / MODEL= / LABEL= / EXIT=
#
# The CLI + model of each phase comes from the phase-map (phase-map.conf.example,
# ~/.config/harness/phase-map.conf after sync-claude.sh): one `key = spec` table keyed by
# kind / tier / phase. --runner and --phase-map stay as the explicit override.
#
# exit:   0 = a runner completed the phase, 1 = every runner failed,
#         2 = usage error (also when the map's team-review is not independent)

set -uo pipefail

usage() {
  cat <<'EOF'
Usage: phase-run.sh --phase={phase} --task-file={TASK_FILE} [options]

  --phase=            startproject | team-implement | team-review | deploy
  --task-file=        path to the TASK_FILE (required; may live outside the repo)
  --repo=DIR          repository (or worktree) the phase works on
                      (default: $PWD). TASK_FILE paths are never used to guess it.
  --runner=SPEC       claude[:model][@level] | opencode2[:model][@level] | opencode[:model][@level]
                      | pi[:model][@level] | codex[:model][@level] | cline[:model][@level]
                      | grok[:model][@level]
                      level = minimal|low|medium|high|xhigh|max
  --phase-map=MAP     "startproject=claude:opus,team-review=pi:ollama-cloud/deepseek-v4.1-flash@high"
                      (per-phase assignment; --runner wins for a single run)
  --kind=KIND         feature | bug-fix | refactor | perf | docs (map lookup only;
                      never passed to the phase)
  --map-file=PATH     phase-map to read
                      (default: $PHASE_MAP_FILE, then $HARNESS_CONFIG_DIR/phase-map.conf via ~/.config/harness/phase-map.conf)
  --show-map          print the assignment for all 4 phases and exit
                      (no --phase / --task-file / git repository needed)
  --fallback=LIST     runners to try when the chosen one fails
                      (default: the map's `fallback`, then codex,cline,pi)
  --description=TEXT  task description passed as the first part of $ARGUMENTS
  --tier= --linear-id= --answers-file=   passed through to the phase
  --candidate         add a candidate instead of overwriting (startproject only)
  --timeout=30m       per-attempt timeout (timeout -k 1m)
  --claude-tools=...  --allowedTools for claude
                      (default: Read,Write,Edit,Glob,Grep,Bash)
  --dry-run           print the commands instead of running them
EOF
}

die() {
  printf 'phase-run: %s\n' "$1" >&2
  exit 2
}

PHASES="startproject team-implement team-review deploy"

LEVELS="minimal low medium high xhigh max"
check_level() {
  local spec=$1 level
  [[ -n "$spec" && "$spec" == *@* ]] || return 0
  level=${spec##*@}
  [[ -n "$level" ]] || die "unknown @level: (empty) (minimal|low|medium|high|xhigh|max)"
  case " $LEVELS " in
    *" $level "*) ;;
    *) die "unknown @level: $level (minimal|low|medium|high|xhigh|max)" ;;
  esac
}

spec_cli() { # cli without the trailing @level
  local spec=$1 cli
  cli=${spec%%:*}
  [[ "$cli" == *@* ]] && cli=${cli%@*}
  printf '%s' "$cli"
}
spec_model() { # model without the trailing @level
  local spec=$1 m
  [[ "$spec" == *:* ]] || return 0
  m=${spec#*:}
  [[ "$m" == *@* ]] && m=${m%@*}
  printf '%s' "$m"
}
spec_level() { # trailing @level or empty
  local spec=$1
  [[ "$spec" == *@* ]] || return 0
  printf '%s' "${spec##*@}"
}

# --- phase-map ---------------------------------------------------------------
# phase-map.conf.example is a flat `key = spec` table, one per line; `#` starts a comment.
# Keys are dot-separated; the first match in order wins:
#   {kind}.{tier}.{phase} > {kind}.{phase} > {tier}.{phase} > {phase} > fallback
# Independence: team-implement and team-review must use different models (CLI name alone is
# not independent; agents/skills/team-review/SKILL.md).
trim() {
  local s=$1
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  printf '%s' "$s"
}

# Bash 3.2 (macOS default) has no associative arrays: keep parallel indexed
# arrays and update-in-place so a later duplicate key wins.
MAP_KEYS=()
MAP_SPECS=()
map_index() { # key -> index (or empty)
  local key=$1 i
  for ((i = 0; i < ${#MAP_KEYS[@]}; i++)); do
    if [[ "${MAP_KEYS[$i]}" == "$key" ]]; then
      printf '%s' "$i"
      return 0
    fi
  done
  return 0
}
map_get() { # key -> spec (empty when absent)
  local idx
  idx=$(map_index "$1")
  [[ -n "$idx" ]] && printf '%s' "${MAP_SPECS[$idx]}"
  return 0
}
map_load() { # read MAP_FILE (later duplicate key wins)
  local line key value idx
  MAP_KEYS=()
  MAP_SPECS=()
  [[ -f "$MAP_FILE" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%%#*}
    line=$(trim "$line")
    [[ -n "$line" && "$line" == *=* ]] || continue
    key=$(trim "${line%%=*}")
    [[ -n "$key" ]] || continue
    value=$(trim "${line#*=}")
    idx=$(map_index "$key")
    if [[ -n "$idx" ]]; then
      MAP_SPECS[$idx]=$value
    else
      MAP_KEYS+=("$key")
      MAP_SPECS+=("$value")
    fi
  done <"$MAP_FILE"
}

map_runner() { # matching --phase-map entry (explicit override)
  local phase=$1 entry
  local -a entries=()
  [[ -n "$PHASE_MAP" ]] || return 0
  IFS=',' read -ra entries <<<"$PHASE_MAP"
  for entry in "${entries[@]}"; do
    case "$entry" in
      "$phase="*) printf '%s' "${entry#*=}"; return 0 ;;
    esac
  done
}

map_lookup() { # phase -> RES_KEY / RES_SPEC (4 conf levels)
  local phase=$1 key
  local -a keys=()
  [[ -n "$KIND" && -n "$TIER" ]] && keys+=("$KIND.$TIER.$phase")
  [[ -n "$KIND" ]] && keys+=("$KIND.$phase")
  [[ -n "$TIER" ]] && keys+=("$TIER.$phase")
  keys+=("$phase")
  local spec
  for key in "${keys[@]}"; do
    spec=$(map_get "$key")
    if [[ -n "$spec" ]]; then
      RES_KEY=$key
      RES_SPEC=$spec
      return 0
    fi
  done
  return 1
}

# --runner applies only to the phase being run (others stay on conf).
# --show-map has no target phase, so it applies to all phases.
apply_runner() {
  [[ -n "$RUNNER" ]] || return 1
  ((SHOW_MAP)) && return 0
  [[ "$1" == "$PHASE" ]]
}

resolve_spec() { # phase -> RES_KEY / RES_SPEC
  local phase=$1 mapped
  if apply_runner "$phase"; then
    RES_KEY=runner
    RES_SPEC=$RUNNER
    return 0
  fi
  mapped=$(map_runner "$phase")
  if [[ -n "$mapped" ]]; then
    RES_KEY=phase-map
    RES_SPEC=$mapped
    return 0
  fi
  map_lookup "$phase" && return 0
  RES_KEY=none
  RES_SPEC=${FALLBACK%%,*}
}

show_map() {
  local phase
  for phase in $PHASES; do
    resolve_spec "$phase"
    printf 'phase=%s tier=%s kind=%s source=%s spec=%s\n' \
      "$phase" "$TIER" "$KIND" "$RES_KEY" "$RES_SPEC"
  done
  printf 'fallback source=%s spec=%s\n' "$FALLBACK_SOURCE" "$FALLBACK"
}

# Same model for implementer and reviewer is not independent. Compare the model part,
# not the CLI name (codex/X and pi/X are the same model).
independence_check() {
  local impl_key impl_spec rev_key rev_spec impl_model rev_model
  resolve_spec team-implement
  impl_key=$RES_KEY impl_spec=$RES_SPEC
  resolve_spec team-review
  rev_key=$RES_KEY rev_spec=$RES_SPEC
  [[ "$impl_key" == none || "$rev_key" == none ]] && return 0
  # both only got the same --runner (--show-map): nothing to compare
  [[ "$impl_key" == runner && "$rev_key" == runner ]] && return 0
  rev_model=$(spec_model "$rev_spec")
  if [[ -z "$rev_model" ]]; then
    die "team-review has no model: ${rev_key} = ${rev_spec} — specify a model (cannot prove independent review; team-review/SKILL.md)"
  fi
  impl_model=$(spec_model "$impl_spec")
  if [[ "$impl_model" == "$rev_model" ]]; then
    die "implementer and reviewer use the same model: ${impl_key} = ${impl_spec} / ${rev_key} = ${rev_spec} — fix phase-map.conf or override with --phase-map"
  fi
}

PHASE=""
TASK_FILE=""
REPO_ARG=""
RUNNER=""
PHASE_MAP=""
FALLBACK=""
FALLBACK_SOURCE=""
KIND=""
MAP_FILE=""
SHOW_MAP=0
DESCRIPTION=""
TIER=""
LINEAR_ID=""
ANSWERS=""
CANDIDATE=0
TIMEOUT="30m"
CLAUDE_TOOLS="Read,Write,Edit,Glob,Grep,Bash"
DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --phase=*) PHASE=${arg#*=} ;;
    --task-file=*) TASK_FILE=${arg#*=} ;;
    --repo=*) REPO_ARG=${arg#*=} ;;
    --runner=*) RUNNER=${arg#*=} ;;
    --phase-map=*) PHASE_MAP=${arg#*=} ;;
    --fallback=*) FALLBACK=${arg#*=} ;;
    --description=*) DESCRIPTION=${arg#*=} ;;
    --tier=*) TIER=${arg#*=} ;;
    --kind=*) KIND=${arg#*=} ;;
    --map-file=*) MAP_FILE=${arg#*=} ;;
    --show-map) SHOW_MAP=1 ;;
    --linear-id=*) LINEAR_ID=${arg#*=} ;;
    --answers-file=*) ANSWERS=${arg#*=} ;;
    --candidate) CANDIDATE=1 ;;
    --timeout=*) TIMEOUT=${arg#*=} ;;
    --claude-tools=*) CLAUDE_TOOLS=${arg#*=} ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $arg" ;;
  esac
done

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
HARNESS_HOME="${HARNESS_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/harness}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_HINT=""
[[ -f "$HARNESS_HOME/repo" ]] && REPO_HINT=$(cat "$HARNESS_HOME/repo" 2>/dev/null || true)

MAP_FILE=${MAP_FILE:-${PHASE_MAP_FILE:-}}
if [[ -z "$MAP_FILE" ]]; then
  for candidate in \
    "$CONFIG_HOME/harness/phase-map.conf" \
    "$HOME/.claude/phase-map.conf" \
    "$SCRIPT_DIR/../phase-map.conf.example" \
    "${REPO_HINT:+$REPO_HINT/phase-map.conf.example}"; do
    if [[ -n "$candidate" && -f "$candidate" ]]; then
      MAP_FILE=$candidate
      break
    fi
  done
fi
map_load

# fallback chain: --fallback > conf fallback > default (codex,cline,pi)
if [[ -n "$FALLBACK" ]]; then
  FALLBACK_SOURCE=arg
elif [[ -n "$(map_get fallback)" ]]; then
  FALLBACK=$(map_get fallback)
  FALLBACK_SOURCE=conf
else
  FALLBACK="codex,cline,pi"
  FALLBACK_SOURCE=default
fi

# --show-map does not require --phase / --task-file / --repo / a git repository.
if ((SHOW_MAP)); then
  show_map
  independence_check
  exit 0
fi

[[ -n "$PHASE" ]] || die "--phase is required (${PHASES// /, })"
case " $PHASES " in
  *" $PHASE "*) ;;
  *) die "unknown phase: $PHASE (${PHASES// /, })" ;;
esac

[[ -n "$TASK_FILE" ]] || die "--task-file is required"
[[ -f "$TASK_FILE" ]] || die "task file not found: $TASK_FILE"
TASK_FILE=$(cd "$(dirname "$TASK_FILE")" && pwd)/$(basename "$TASK_FILE")

# The repository is the working directory (or --repo), never the TASK_FILE's
# location: TASK_FILEs live under ~/.local/share/harness/tasks/<repo>/.
REPO_DIR=${REPO_ARG:-$PWD}
[[ -d "$REPO_DIR" ]] || die "not a directory: $REPO_DIR"

check_level "$RUNNER"
for entry in ${PHASE_MAP//,/ }; do
  [[ -n "$entry" ]] && check_level "${entry#*=}"
done
for entry in ${FALLBACK//,/ }; do
  [[ -n "$entry" ]] && check_level "$entry"
done
# Validate conf specs by the same rules (bad @level silently breaks or is ignored per CLI)
for ((i = 0; i < ${#MAP_KEYS[@]}; i++)); do
  key=${MAP_KEYS[$i]}
  if [[ "$key" == fallback ]]; then
    for entry in ${MAP_SPECS[$i]//,/ }; do
      [[ -n "$entry" ]] && check_level "$entry"
    done
  else
    check_level "${MAP_SPECS[$i]}"
  fi
done

independence_check

# Phase definitions live in the harness checkout (agents/skills) — the same
# place orchestrate STEP 3P reads them from.
if [[ -z "${HARNESS:-}" ]]; then
  for candidate in "$SCRIPT_DIR/.." "${REPO_HINT:-}"; do
    [[ -n "$candidate" ]] || continue
    candidate=$(cd "$candidate" 2>/dev/null && pwd) || continue
    if [[ -f "$candidate/agents/skills/$PHASE/SKILL.md" ]]; then
      HARNESS=$candidate
      break
    fi
  done
fi

if [[ -n "${HARNESS:-}" && -f "$HARNESS/agents/skills/$PHASE/SKILL.md" ]]; then
  SKILL="$HARNESS/agents/skills/$PHASE/SKILL.md"
elif [[ -f "$HOME/.agents/skills/$PHASE/SKILL.md" ]]; then
  SKILL="$HOME/.agents/skills/$PHASE/SKILL.md"
else
  die "phase definition not found: set HARNESS to the harness checkout (looked for agents/skills/$PHASE/SKILL.md)"
fi

REPO=$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null || true)
[[ -n "$REPO" ]] || die "not inside a git repository: $REPO_DIR"

# Clamp to valid levels per CLI: claude warns and uses default, codex fails with API 400.
clamp_level() {
  local cli=$1 level=$2
  case "$cli:$level" in
    claude:minimal | codex:minimal)
      printf 'phase-run: %s has no @minimal; using @low\n' "$cli" >&2
      printf 'low'
      ;;
    # grok knows low / medium / high / xhigh only.
    grok:minimal)
      printf 'phase-run: grok has no @minimal; using @low\n' >&2
      printf 'low'
      ;;
    grok:max)
      printf 'phase-run: grok has no @max; using @xhigh\n' >&2
      printf 'xhigh'
      ;;
    *) printf '%s' "$level" ;;
  esac
}

spec_label() {
  local model
  model=$(spec_model "$1")
  if [[ -n "$model" ]]; then
    printf '%s/%s' "$(spec_cli "$1")" "$model"
  else
    printf '%s' "$(spec_cli "$1")"
  fi
}

build_prompt() { # label
  local args=""
  [[ -n "$DESCRIPTION" ]] && args+="$DESCRIPTION "
  args+="--task-file=$TASK_FILE"
  [[ -n "$TIER" ]] && args+=" --tier=$TIER"
  [[ -n "$LINEAR_ID" ]] && args+=" --linear-id=$LINEAR_ID"
  [[ -n "$ANSWERS" ]] && args+=" --answers-file=$ANSWERS"
  ((CANDIDATE)) && args+=" --candidate"
  [[ -n "$1" ]] && args+=" --label=$1"
  cat <<EOF
Read $SKILL and follow it.

Working directory: $REPO
Task file: $TASK_FILE
  (outside the repository - never commit it; relative paths inside it are resolved from $REPO)

The task file is created and updated with ~/.local/share/harness/bin/task-file.sh
(dir / new / find / resolve) when you need to locate others.

\$ARGUMENTS: "$args"
EOF
}

# Git directories for codex writable_roots (JSON array body).
# Normal checkout: $REPO/.git. In a worktree .git is a file and bubblewrap fails;
# pass both the worktree gitdir and the common dir holding objects/refs.
git_writable_roots() { # repo -> JSON array items (e.g. "<main>/.git/worktrees/x","<main>/.git")
  local repo=$1 dir out="" line seen="|"
  local -a dirs=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && dirs+=("$line")
  done < <(git -C "$repo" rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null)
  ((${#dirs[@]})) || dirs=("$repo/.git")
  for dir in ${dirs[@]+"${dirs[@]}"}; do
    # only real directories (an old git echoes unknown flags; a file root breaks bubblewrap)
    [[ -d "$dir" ]] || continue
    case "$seen" in *"|$dir|"*) continue ;; esac
    seen+="$dir|"
    out+="${out:+,}\"$dir\""
  done
  printf '%s' "$out"
}

build_cmd() { # spec prompt tmpdir -> fills global CMD
  local spec=$1 prompt=$2 tmp=$3
  local cli model level
  cli=$(spec_cli "$spec")
  model=$(spec_model "$spec")
  level=$(clamp_level "$cli" "$(spec_level "$spec")")
  CMD=()
  case "$cli" in
    claude)
      # --allowedTools is variadic: the "=" form keeps the prompt from being
      # swallowed as another tool name.
      CMD=(claude -p --model "${model:-opus}")
      [[ -n "$level" ]] && CMD+=(--effort "$level")
      CMD+=(--permission-mode auto "--allowedTools=$CLAUDE_TOOLS" "$prompt")
      ;;
    opencode2)
      CMD=(opencode2 run --standalone --agent build --auto)
      [[ -n "$model" ]] && CMD+=(-m "$model")
      CMD+=("$prompt")
      ;;
    opencode)
      CMD=(opencode run --agent build --dangerously-skip-permissions)
      [[ -n "$model" ]] && CMD+=(-m "$model")
      CMD+=("$prompt")
      ;;
    pi)
      CMD=(pi -p --no-session)
      [[ -n "$model" ]] && CMD+=(--model "$model")
      [[ -n "$level" ]] && CMD+=(--thinking "$level")
      CMD+=("$prompt")
      ;;
    codex)
      CMD=(codex exec -s workspace-write
        -c "sandbox_workspace_write.writable_roots=[$(git_writable_roots "$REPO")]"
        -o "$tmp/last.md")
      [[ -n "$model" ]] && CMD+=(-m "$model")
      [[ -n "$level" ]] && CMD+=(-c "model_reasoning_effort=$level")
      CMD+=("$prompt")
      ;;
    cline)
      CMD=(cline --json --auto-approve true -t 1800)
      [[ -n "$model" ]] && CMD+=(-m "$model")
      CMD+=("$prompt")
      ;;
    grok)
      # grok is the CLI that can call MCP tools from inside the session, so a
      # phase that needs them (Linear / Notion / browser) runs here. -p is the
      # single-turn mode: print the answer and exit. -m names the model
      # (`grok models` lists them; default is grok-4.7).
      CMD=(grok -p --always-approve --no-memory)
      [[ -n "$model" ]] && CMD+=(-m "$model")
      [[ -n "$level" ]] && CMD+=(--reasoning-effort "$level")
      CMD+=(-- "$prompt")
      ;;
    *) return 1 ;;
  esac
  if [[ -n "$level" ]]; then
    case "$cli" in
      opencode2|opencode|cline)
        printf 'phase-run: %s ignores @%s\n' "$cli" "$level" >&2
        ;;
    esac
  fi
}

tmpdir=$(mktemp -d) || { echo "phase-run: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$tmpdir"' EXIT

# Attempt order: the resolved spec (--runner / --phase-map / conf / fallback) first,
# then the fallback chain, without duplicates. sources[] keeps the key that
# produced each attempt so the run can say where the assignment came from.
resolve_spec "$PHASE"
attempts=("$RES_SPEC")
sources=("$RES_KEY")
IFS=',' read -ra chain <<<"$FALLBACK"
for spec in "${chain[@]}"; do
  [[ -n "$spec" ]] || continue
  duplicate=0
  for existing in "${attempts[@]}"; do
    if [[ "$existing" == "$spec" ]]; then
      duplicate=1
      break
    fi
  done
  if ((duplicate == 0)); then
    attempts+=("$spec")
    sources+=(fallback)
  fi
done

if ((DRY_RUN)); then
  printf '# phase=%s skill=%s repo=%s\n' "$PHASE" "$SKILL" "$REPO"
  for spec in "${attempts[@]}"; do
    label=$(spec_label "$spec")
    prompt=$(build_prompt "$label")
    if ! build_cmd "$spec" "$prompt" "$tmpdir"; then
      printf '# unknown runner: %s\n' "$spec"
      # Same rule as the real run: the primary runner is not a guess.
      [[ "$spec" == "${attempts[0]}" ]] && exit 2
      continue
    fi
    printf 'cd %q &&' "$REPO"
    printf ' %q' "${CMD[@]}"
    printf '\n'
  done
  exit 0
fi

last_index=$((${#attempts[@]} - 1))
for i in "${!attempts[@]}"; do
  spec=${attempts[i]}
  printf 'MAP=phase=%s source=%s spec=%s\n' "$PHASE" "${sources[i]}" "$spec" >&2
  label=$(spec_label "$spec")
  prompt=$(build_prompt "$label")
  if ! build_cmd "$spec" "$prompt" "$tmpdir"; then
    printf 'phase-run: unknown runner: %s\n' "$spec" >&2
    # A retired or mistyped primary runner stops here instead of quietly running
    # the rest of the chain.
    if (( i == 0 )); then
      printf 'phase-run: name a known runner (claude | opencode2 | opencode | pi | codex | cline | grok)\n' >&2
      exit 2
    fi
    continue
  fi

  out="$tmpdir/out"
  err="$tmpdir/err"
  : >"$out"
  : >"$err"
  (cd "$REPO" && timeout -k 1m "$TIMEOUT" "${CMD[@]}" </dev/null >"$out" 2>"$err")
  rc=$?

  if [[ $rc -eq 0 && -s "$out" ]]; then
    used_model=$(spec_model "$spec")
    cat "$out"
    printf 'PHASE=%s\n' "$PHASE" >&2
    printf 'RUNNER=%s\n' "$(spec_cli "$spec")" >&2
    printf 'MODEL=%s\n' "${used_model:-default}" >&2
    printf 'LABEL=%s\n' "$label" >&2
    printf 'EXIT=0\n' >&2
    # Record who wrote it next to TASK_FILE (parent reports / harness-daily read it)
    "$(cd "$(dirname "$0")" && pwd)/task-file.sh" ai add \
      --task-file="$TASK_FILE" --phase="$PHASE" --label="$label" \
      --runner="$(spec_cli "$spec")" --model="${used_model:-default}" \
      > /dev/null 2>&1 || true
    exit 0
  fi

  reason="exit ${rc}"
  [[ $rc -eq 124 || $rc -eq 137 ]] && reason="timeout"
  [[ $rc -eq 0 && ! -s "$out" ]] && reason="empty output"
  printf 'phase-run: %s failed (%s)\n' "$spec" "$reason" >&2
  grep -m1 -iE 'error|quota|unauthor|invalid' "$err" | cut -c1-160 | sed 's/^/  ↳ /' >&2
  if ((i < last_index)); then
    printf 'phase-run: trying %s\n' "${attempts[i + 1]}" >&2
  fi
done

printf 'PHASE=%s\n' "$PHASE" >&2
printf 'EXIT=1\n' >&2
printf 'phase-run: every runner failed for phase %s\n' "$PHASE" >&2
exit 1
