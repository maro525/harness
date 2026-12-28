#!/bin/bash
# Optional cross-repo reference check — harness -> dotfiles (one direction only).
#
# Reference direction:
#   harness is an optional workflow layer and may know about dotfiles; dotfiles
#   does not know about harness. Cross-reference checks live in this repository.
#
# Only dependencies on dotfiles-owned files are checked (shared ~/.claude and
# ~/.config/opencode). Without a dotfiles checkout (path or $DOTFILES), this
# check skips and succeeds.
#
# Contract checked:
#   1. Section existence — sections referenced from opencode/{commands,agents}/*.md
#      as `AGENTS.md` "X" must exist as `## X` in dotfiles opencode/AGENTS.md
#   2. Nested item existence — items referenced inside X must exist in X
#   3. Required shared-rule words — X must contain the words listed in REQUIRED
#   4. Referenced files — files referenced by dotfiles opencode/AGENTS.md as
#      `agents/x.md` / `commands/x.md` must exist under harness opencode/
#
# Usage: checks/crossrefs.sh [dotfiles-path]
#   Skips unless a path or $DOTFILES is given (optional integration).
# Exit: 0 = ok (including skip) / 1 = inconsistency

set -euo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)

# Required words in section X (shared rules harness depends on)
REQUIRED=(
  "ADAPTIVE EXECUTION:escalation|エスカレーション"
  "GIT RULES:protected branch|保護ブランチ"
)

# Optional integration: only run when a dotfiles checkout is passed explicitly
# (argument or DOTFILES). The public harness repository does not assume a
# particular dotfiles layout.
DOTFILES=${1:-${DOTFILES:-}}
if [[ -z "$DOTFILES" || ! -f "$DOTFILES/opencode/AGENTS.md" ]]; then
  echo "crossrefs: skip (pass a dotfiles checkout path or set DOTFILES to enable)"
  exit 0
fi

AGENTS="$DOTFILES/opencode/AGENTS.md"

fail=0
ng() {
  echo "NG: $*" >&2
  fail=1
}

# Strip backticks and emphasis for comparison.
strip_marks() {
  tr -d '`*' <<< "$1"
}

# Return the body of section X (up to the next `## `).
section_body() {
  awk -v h="## $1" '$0 == h { f = 1; next } f && /^## / { f = 0 } f' "$AGENTS"
}

# --- 1. Section existence ----------------------------------------------------
refs=$(grep -rhoE 'AGENTS\.md`[[:space:]]*("[^"]+"|の「[^」]+」)' "$HARNESS/opencode" || true)
if [[ -z "$refs" ]]; then
  ng "no `AGENTS.md` references found in harness/opencode (format changed?)"
else
  while IFS= read -r section; do
    [[ -z "$section" ]] && continue
    grep -qxF "## $section" "$AGENTS" ||
      ng "section \"## ${section}\" missing in $AGENTS (referenced by harness/opencode)"
  done < <(printf '%s\n' "$refs" | sed -E 's/.*"([^"]+)".*/\1/; s/.*「(.+)」$/\1/' | sort -u)
fi

# --- 2. Nested item existence ------------------------------------------------
nested=$(grep -rhoE 'AGENTS\.md` の「[^」]+」の「[^」]+」' "$HARNESS/opencode" || true)
if [[ -n "$nested" ]]; then
  while IFS=$'\t' read -r section item; do
    [[ -z "$section" || -z "$item" ]] && continue
    body=$(strip_marks "$(section_body "$section")")
    printf '%s\n' "$body" | grep -qF "$(strip_marks "$item")" ||
      ng "item \"${item}\" missing in section \"## ${section}\" (referenced by harness/opencode)"
  done < <(printf '%s\n' "$nested" | while IFS= read -r line; do
    outer=$(sed -E 's/.*AGENTS\.md` の「([^」]+)」.*/\1/' <<< "$line")
    inner=$(sed -E 's/.*AGENTS\.md` の「[^」]+」の「([^」]+)」.*/\1/' <<< "$line")
    printf '%s\t%s\n' "$outer" "$inner"
  done | sort -u)
fi

# --- 3. Required shared-rule items -------------------------------------------
for entry in "${REQUIRED[@]}"; do
  section=${entry%%:*}
  words=${entry#*:}
  if ! grep -qxF "## $section" "$AGENTS"; then
    ng "section \"## ${section}\" missing in $AGENTS (shared-rule precondition)"
    continue
  fi
  body=$(strip_marks "$(section_body "$section")")
  ok_word=0
  IFS='|' read -ra alts <<<"$words"
  for w in "${alts[@]}"; do
    if printf '%s\n' "$body" | grep -qF "$(strip_marks "$w")"; then ok_word=1; break; fi
  done
  [[ $ok_word -eq 1 ]] ||
    ng "word \"${words}\" missing in section \"## ${section}\" (precondition of harness steps)"
done

# --- 4. Referenced file existence --------------------------------------------
paths=$(grep -oE '`(agents|commands)/[A-Za-z0-9._-]+\.md`' "$AGENTS" || true)
if [[ -z "$paths" ]]; then
  ng "no `agents/*.md` / `commands/*.md` references in $AGENTS (format changed?)"
else
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    [[ -f "$HARNESS/opencode/$path" ]] ||
      ng "$path missing in harness/opencode (referenced by $AGENTS)"
  done < <(printf '%s\n' "$paths" | tr -d '`' | sort -u)
fi

if [[ $fail -eq 0 ]]; then
  echo "crossrefs: ok (harness -> $DOTFILES)"
  exit 0
fi

echo "crossrefs: inconsistencies found. Fix the references on the dotfiles (opencode/AGENTS.md) or harness side." >&2
exit 1
