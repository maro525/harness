#!/bin/bash
# external-ask.sh — ask another model one question, one shot, no session.
#
# The replacement for `consult.sh -b print` and `consult.sh --to pi`: a single
# question to a different family, answered on stdout, with no Herdr tab and no
# saved conversation. For anything that needs a session (a review you can
# follow up, a design discussion), use the external-review skill instead.
#
#   external-ask.sh --to agy|pi|codex [-m MODEL] [-t TIMEOUT] [-o FILE] <prompt-file> | -
#   echo "question" | external-ask.sh --to agy -
#
# agy is the Antigravity CLI, and the target for a gemini answer (research and
# drafts). `agy models` lists the ids, and they rotate: gemini-3.8-flash-*
# disappeared during 2026-12-01. Without -m the answer comes from agy's own
# default (settings.json `model`), which survives a rotation.
# Its print mode is agentic — no --no-tools, it may run commands or write files —
# so it runs in a scratch directory: a stray write lands there, not in the
# caller's tree. Without this, `-p` inherits whatever the cwd contains.
#
# Why the flags for pi: a draft or a research answer does not need the caller's
# AGENTS.md, skills, MCP servers or tools. Loading them made the same request
# take 232s instead of 66s (measured 2026-11), and it made the answer's shape
# depend on whatever the caller had configured. Pass --tools to allow them.
#
# stdout : the answer body
# stderr : ANSWER_FILE=<path> / AI_MODEL=<target>/<model>
# exit   : 0 = answered, 1 = failed (auth, quota, timeout, empty), 2 = usage

set -uo pipefail

PROG=$(basename "$0")
TARGET=""
MODEL=""
TIMEOUT=${EXTERNAL_ASK_TIMEOUT:-20m}
OUT=""
TOOLS=0

die() {
  echo "$PROG: $1" >&2
  exit "${2:-1}"
}

usage() {
  cat <<'EOF'
usage: external-ask.sh --to agy|pi|codex [-m MODEL] [-t TIMEOUT] [-o FILE] <prompt-file> | -

  --to TARGET     agy (gemini) | pi | codex
  -m, --model M   model. agy optional (id from `agy models`; default agy model), pi required, codex optional
  -t, --timeout T deadline (default 20m; 20m / 600s / 600)
  -o, --out FILE  answer path (default: $TMPDIR/external-ask-<target>-<timestamp>.md)
  --tools         give pi tools (agy always has tools)
  -h, --help

  Body on stdout; ANSWER_FILE and AI_MODEL=<target>/<model> on stderr.
  One shot only; never switch models on failure.
EOF
}

need_value() { (( $2 >= 2 )) || die "$1 needs a value" 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --to) need_value "$1" $#; TARGET=$2; shift 2 ;;
    -m | --model) need_value "$1" $#; MODEL=$2; shift 2 ;;
    -t | --timeout) need_value "$1" $#; TIMEOUT=$2; shift 2 ;;
    -o | --out) need_value "$1" $#; OUT=$2; shift 2 ;;
    --tools) TOOLS=1; shift ;;
    -h | --help) usage; exit 0 ;;
    --) shift; break ;;
    -) break ;;
    -*) usage >&2; exit 2 ;;
    *) break ;;
  esac
done

case "$TARGET" in
  agy | pi | codex) ;;
  "") die "--to is required (agy | pi | codex)" 2 ;;
  *) die "unknown --to: $TARGET (agy | pi | codex)" 2 ;;
esac
[[ -n "$MODEL" || "$TARGET" != "pi" ]] ||
  die "--model is required for pi (e.g. google/gemini-3-flash-preview)" 2
[[ "$TARGET" != "agy" ]] ||
  command -v agy >/dev/null 2>&1 ||
  die "agy is not installed (Antigravity CLI)"

prompt=""
if [[ "${1:-}" == "-" || $# -eq 0 ]]; then
  prompt=$(cat) # stdin (no argument also reads stdin: `cat q.md | external-ask.sh --to agy -`)
else
  [[ -f "$1" ]] || die "prompt file not found: $1" 2
  prompt=$(cat "$1")
fi
[[ -n "${prompt//[[:space:]]/}" ]] || die "empty prompt" 2

# 20m / 600s / 600 -> seconds
num=${TIMEOUT%[smh]}
unit=${TIMEOUT#"$num"}
case "$unit" in
  m) mult=60 ;;
  s) mult=1 ;;
  h) mult=3600 ;;
  "") mult=1 ;;
  *) die "invalid --timeout: $TIMEOUT" 2 ;;
esac
[[ "$num" =~ ^[0-9]+$ ]] || die "invalid --timeout: $TIMEOUT" 2
timeout_s=$((num * mult))

[[ -n "$OUT" ]] ||
  OUT="${TMPDIR:-/tmp}/external-ask-${TARGET}-$(date +%Y%m%d-%H%M%S).md"
mkdir -p "$(dirname "$OUT")" 2>/dev/null || die "cannot create $(dirname "$OUT")"
# agy runs from a scratch directory, so the answer and log paths must not depend
# on the caller's cwd.
out_dir=$(cd "$(dirname "$OUT")" && pwd) || die "cannot resolve $(dirname "$OUT")"
OUT="$out_dir/$(basename "$OUT")"
raw="${OUT%.md}.log"
: >"$OUT"

model_label=${MODEL:-default}
rc=0
case "$TARGET" in
  agy)
    # Print mode has no --no-tools: the model may run commands or write files. A
    # scratch cwd keeps a stray write out of the caller's tree (it is not a jail —
    # an absolute path still lands wherever the model points it).
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/external-ask-agy.XXXXXX") || die "mktemp failed"
    args=(--disable-slash-commands --print-timeout 0)
    [[ -n "$MODEL" ]] && args+=(--model "$MODEL")
    ( cd "$scratch" &&
      timeout -k 1m "${timeout_s}s" agy "${args[@]}" "-p=$prompt" </dev/null ) \
      >"$OUT" 2>"$raw" || rc=$?
    rm -rf "$scratch"
    ;;
  pi)
    args=(-p --no-session --no-mcp --no-extensions --no-skills --no-context-files)
    ((TOOLS)) || args+=(--no-tools)
    args+=(--model "$MODEL")
    timeout -k 1m "${timeout_s}s" pi "${args[@]}" -- "$prompt" \
      </dev/null >"$OUT" 2>"$raw" || rc=$?
    ;;
  codex)
    args=(exec -s read-only --ephemeral --skip-git-repo-check --color never -o "$OUT")
    [[ -n "$MODEL" ]] && args+=(-m "$MODEL")
    timeout -k 1m "${timeout_s}s" codex "${args[@]}" -- "$prompt" \
      </dev/null >"$raw" 2>&1 || rc=$?
    ;;
esac

if ((rc != 0)); then
  [[ -s "$raw" ]] && { echo "$PROG: $TARGET exited with $rc (see $raw)" >&2; tail -n 5 "$raw" >&2; }
  die "$TARGET did not answer" 1
fi
if [[ ! -s "$OUT" ]]; then
  echo "$PROG: $TARGET returned nothing (see $raw)" >&2
  exit 1
fi
[[ -n "$(tail -c 1 "$OUT")" ]] && echo >>"$OUT"

echo "ANSWER_FILE=$OUT" >&2
echo "AI_MODEL=$TARGET/$model_label" >&2
cat "$OUT"
