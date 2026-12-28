#!/usr/bin/env bash
# draft.sh — thin wrapper that sends an outward-document draft request to gemini (Antigravity CLI) once.
#
#   draft.sh --kind=pr|comment|commit|section|reply [--material FILE] [--out FILE]
#   (every option accepts both `--opt VALUE` and `--opt=VALUE`)
#   cat notes.md | draft.sh --kind=commit
#
# Purpose: avoid hand-writing `external-ask.sh --to agy - <<'EOF' ... EOF`
# every time (heredoc and empty-output checks live here).
#
#   stdout : the draft body (paste-ready)
#   stderr : ANSWER_FILE=<path> / Draft: agy/<model|default>
#   exit   : 0 = written / 1 = failure (empty, quota, timeout) / 2 = usage
#
# Never fall back to another model on failure (the record would lose which model wrote it).
# Skip the draft phase and let the caller write it.

set -uo pipefail

PROG=$(basename "$0")
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONSULT="${EXTERNAL_ASK:-$SCRIPT_DIR/external-ask.sh}"
TARGET=agy
# agy model ids change over time. Do not pin; use agy's default
# (`model` in `~/.gemini/antigravity-cli/settings.json`).
MODEL_DEFAULT=""

die() {
  echo "$PROG: $*" >&2
  exit 2
}

usage() {
  cat <<'EOF'
usage: draft.sh --kind KIND [--material FILE] [--out FILE] [--model MODEL]

  --kind KIND      pr | comment | commit | section | reply (required)
  --material FILE  source material; read stdin when omitted (empty -> exit 2)
  --out FILE       output path (default: $TMPDIR/draft-KIND-<timestamp>.md)
  --model MODEL    defaults to agy default (check ids with `agy models`)

  Every option accepts both `--opt VALUE` and `--opt=VALUE`.

  Body on stdout; ANSWER_FILE and `Draft: agy/<model>` on stderr.
EOF
}

# need_value <option> <args left>: a value-taking option at the end is a usage error.
need_value() {
  (( $2 >= 2 )) && return 0
  die "$1 needs a value"
}

kind="" material="" out="" model="$MODEL_DEFAULT"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --kind=*) kind=${1#*=}; shift ;;
    --material=*) material=${1#*=}; shift ;;
    --out=*) out=${1#*=}; shift ;;
    --model=*) model=${1#*=}; shift ;;
    --kind) need_value "$1" $#; kind=$2; shift 2 ;;
    --material) need_value "$1" $#; material=$2; shift 2 ;;
    --out) need_value "$1" $#; out=$2; shift 2 ;;
    --model) need_value "$1" $#; model=$2; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
done

[[ -n "$kind" ]] || die "--kind is required（pr|comment|commit|section|reply）"
[[ -x "$CONSULT" ]] || die "external-ask.sh not found: $CONSULT"
command -v agy >/dev/null 2>&1 || die "agy is not installed (gemini runs on Antigravity CLI)"

case "$kind" in
  pr) what="a PR/MR body (use ## headings: what changed / what was verified / impact and notes)" ;;
  comment) what="a Linear comment (or issue description): 3-6 key points with evidence and next steps" ;;
  commit) what="a commit message (imperative subject <= 50 chars, follow material conventions, blank line then body if needed)" ;;
  section) what="a Markdown section for a TASK_FILE (headings matching the material structure)" ;;
  reply) what="a review-comment reply (polite but concise, with changes and evidence)" ;;
  *) die "unknown --kind: $kind（pr|comment|commit|section|reply）" ;;
esac

src=""
if [[ -n "$material" ]]; then
  [[ -f "$material" ]] || die "material not found: $material"
  src="$material"
elif [[ -t 0 ]]; then
  die "no material (pass --material FILE or stdin)"
fi

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/draft.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$tmpdir"' EXIT

if [[ -n "$src" ]]; then
  cat "$src" > "$tmpdir/material.md"
else
  cat > "$tmpdir/material.md"
fi
[[ -s "$tmpdir/material.md" ]] || die "material is empty"

{
  printf '%s\n' "You are an editor writing technical documentation. Using only the material below, write $what."
  printf '\n%s\n' "Rules:"
  printf '%s\n' "- Output only the body. No preamble, postscript, \"here is a draft\", or wrapping code fence."
  printf '%s\n' "- Never invent facts, numbers, or names not in the material. Omit what cannot be supported."
  printf '%s\n' "- Avoid filler openers; keep only information a reader needs to decide."
  printf '%s\n' "- One idea per sentence. Split sentences that need re-reading."
  printf '%s\n' "- Use active voice and name the actor (omit when unknown)."
  printf '%s\n' "- Call the same thing by the same name; do not paraphrase."
  printf '%s\n' "- Show mechanism or numbers; cut empty openers, closers, and \"this is important\"."
  printf '%s\n' "- Use plain words; avoid metaphor, aphorism, and anthropomorphism."
  printf '%s\n' "- Spell out arrows and abbreviations."
  printf '%s\n' "- Do not use dashes as separators; use colons only before lists or examples."
  printf '%s\n' "- Bold only when necessary; no **Label:** restatements; no emoji."
  printf '%s\n' "- No praise/agreement openers or \"hope this helps\"; at most one hedge."
  printf '%s\n' "- Write in English."
  printf '\n%s\n\n' "--- Material ---"
  cat "$tmpdir/material.md"
} > "$tmpdir/prompt.md"

[[ -n "$out" ]] || out="${TMPDIR:-/tmp}/draft-${kind}-$(date +%Y%m%d-%H%M%S).md"
mkdir -p "$(dirname "$out")" 2>/dev/null

err="$tmpdir/external-ask.err"
ask=("$CONSULT" --to "$TARGET")
[[ -n "$model" ]] && ask+=(-m "$model")
if ! "${ask[@]}" - < "$tmpdir/prompt.md" > "$out" 2> "$err"; then
  echo "$PROG: gemini could not write (no draft created). Check the material or network" >&2
  sed 's/^/  /' "$err" >&2
  echo "$PROG: skipping drafting. The caller writes it and records its own model in AI:" >&2
  exit 1
fi

if [[ ! -s "$out" ]]; then
  echo "$PROG: empty draft returned ($out)" >&2
  exit 1
fi

echo "ANSWER_FILE=$out" >&2
echo "Draft: $TARGET/${model:-default}" >&2
cat "$out"
