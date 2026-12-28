#!/bin/bash
# Phase parity check — the 4 phases must be defined for all three systems and
# must satisfy docs/phase-contract.md.
#
# Checked here (structure only; behaviour is reviewed by hand):
#   1. every phase definition exists for claude / opencode / agents skills
#   2. every definition takes --task-file
#   3. the self-writing systems (opencode agents, agents skills) support --label
#      and therefore write the AI line
#   4. orchestrator-only: no phase definition contains a `status:` assignment
#      (the three orchestrators do own it)
#   5. the three orchestrators know all 4 phases and both extra modes (3F / 3P)
#   6. phase-run.sh exists, is executable, and knows every runner
#   7. the sync scripts list the files they distribute
#   8. docs/phase-contract.md still states the contract (RESULT / QUESTIONS /
#      --task-file / status are orchestrator-only)
#   9. TASK_FILEs live outside the repository: task-file.sh exists and is
#      distributed, phase-run.sh takes --repo=, no definition re-introduces
#      --finalize, and the orchestrators resolve paths through task-file.sh
#  10. phase-map.conf.example resolves for every tier and names known runners
#      (specs are read from phase-run.sh --show-map, never re-parsed here)
#  11. all 3 team-review definitions include the tier M+ Ponytail perspective
#  12. work kind (orchestrate / architect / consult) uses one vocabulary across
#      manager / naming / herdr-agent.sh / harness-daily.py
#
# Usage: checks/phases.sh
# Exit: 0 = ok / 1 = inconsistency

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
PHASES=(startproject team-implement team-review deploy)

fail=0
ng() {
  echo "NG: $*" >&2
  fail=1
}

ok() {
  echo "ok: $*"
}

readonly_path() {
  printf '%s/%s' "$HARNESS" "$1"
}

# --- 1 / 2 / 3 ---------------------------------------------------------------
for phase in "${PHASES[@]}"; do
  claude="claude/commands/$phase.md"
  opencode="opencode/agents/$phase.md"
  skill="agents/skills/$phase/SKILL.md"

  for rel in "$claude" "$opencode" "$skill"; do
    if [[ ! -f $(readonly_path "$rel") ]]; then
      ng "missing definition: $rel"
      continue
    fi
    grep -q -- '--task-file' "$(readonly_path "$rel")" ||
      ng "--task-file not mentioned: $rel"
  done

  # The self-writing systems must be able to record who ran them.
  for rel in "$opencode" "$skill"; do
    [[ -f $(readonly_path "$rel") ]] || continue
    grep -q -- '--label' "$(readonly_path "$rel")" ||
      ng "--label not mentioned: $rel"
    grep -qE '(^|[^A-Za-z])AI:' "$(readonly_path "$rel")" ||
      ng "AI: not mentioned: $rel"
  done
done

# --- 4: status is orchestrator-only (except the initial creation) -----------
for phase in "${PHASES[@]}"; do
  for rel in "claude/commands/$phase.md" "opencode/agents/$phase.md" "agents/skills/$phase/SKILL.md"; do
    [[ -f $(readonly_path "$rel") ]] || continue
    while IFS= read -r value; do
      [[ -z "$value" ]] && continue
      if [[ "$value" != "planning" ]]; then
        ng "phase definition writes status: $value (orchestrator-only): $rel"
      fi
    done < <(awk -F'status:' '/^[[:space:]]*(-[[:space:]]*)?status:/ { v=$2; gsub(/^[ \t]+|[ \t]+$/, "", v); print v }' "$(readonly_path "$rel")")
  done
done

# --- 5: orchestrators --------------------------------------------------------
for rel in claude/commands/orchestrate.md opencode/commands/orchestrate.md agents/skills/orchestrate/SKILL.md; do
  path=$(readonly_path "$rel")
  if [[ ! -f $path ]]; then
    ng "no orchestrator: $rel"
    continue
  fi
  for phase in "${PHASES[@]}"; do
    grep -q -- "$phase" "$path" || ng "$rel does not mention $phase"
  done
  for mode in 3F 3P; do
    grep -q -- "STEP $mode" "$path" || ng "$rel does not mention STEP ${mode} (${mode} mode)"
  done
done

# --- 6: dispatcher -----------------------------------------------------------
dispatcher="scripts/phase-run.sh"
if [[ ! -f $(readonly_path "$dispatcher") ]]; then
  ng "missing dispatcher: $dispatcher"
else
  [[ -x $(readonly_path "$dispatcher") ]] || ng "$dispatcher is not executable"
  for runner in claude opencode2 opencode pi codex cline grok; do
    grep -q "^    $runner)" "$(readonly_path "$dispatcher")" ||
      ng "$dispatcher has no runner '$runner'"
  done
fi

# --- 7: sync scripts ---------------------------------------------------------
check_sync_list() {
  local script="$1"; shift
  local path entry
  path=$(readonly_path "$script")
  if [[ ! -f $path ]]; then
    ng "missing sync script: $script"
    return 0
  fi
  for entry in "$@"; do
    grep -q -- "$entry" "$path" || ng "$script does not distribute $entry"
  done
}
check_sync_list sync-claude.sh \
  commands/orchestrate.md commands/team-review.md rules/tool-routing.md \
  skills/manager/SKILL.md
grep -q -- 'scripts/' "$(readonly_path sync-claude.sh)" ||
  ng "sync-claude.sh does not distribute shared scripts/"
check_sync_list sync-opencode.sh commands/orchestrate.md agents/team-review.md

# The skill and prompt lists are derived from the filesystem, so a skill nobody
# distributes fails here (2026-11: harness-status, pm-mode).
agent_array=$(grep -m1 '^AGENT_SKILLS=' "$(readonly_path sync-agents.sh)" 2>/dev/null | tr '()' '  ')
for dir in "$HARNESS"/agents/skills/*/; do
  name=$(basename "$dir")
  [[ -f "$dir/SKILL.md" ]] || continue
  case " $agent_array " in
    *" $name "*) ;;
    *) ng "sync-agents.sh AGENT_SKILLS lacks $name" ;;
  esac
done

prompt_array=$(grep -m1 '^PI_PROMPTS=' "$(readonly_path sync-pi.sh)" 2>/dev/null | tr '()' '  ')
for prompt in "$HARNESS"/pi/prompts/*.md; do
  name=$(basename "$prompt")
  case " $prompt_array " in
    *" $name "*) ;;
    *) ng "sync-pi.sh PI_PROMPTS lacks $name" ;;
  esac
done

# The extension list is explicit (sync-pi.sh names every file it owns), so a
# renamed or deleted file shows up here instead of at distribution time.
ext_array=$(awk '/^PI_EXTENSIONS=\(/ { f = 1; next } f && /^\)/ { exit } f { gsub(/^[[:space:]]+/, ""); print }' \
  "$(readonly_path sync-pi.sh)" 2>/dev/null)
while IFS= read -r ext; do
  [[ -n $ext ]] || continue
  [[ -f $(readonly_path "pi/$ext") ]] || ng "pi/$ext distributed by sync-pi.sh is missing"
done <<<"$ext_array"

# --- 7b: pi prompt wrapper ---------------------------------------------------
pi_prompt="pi/prompts/orchestrate.md"
if [[ ! -f $(readonly_path "$pi_prompt") ]]; then
  ng "missing pi orchestrate prompt: $pi_prompt"
else
  for token in '~/.agents/skills/orchestrate/SKILL.md' '--task-file' '--phase' '--tier'; do
    grep -qF -- "$token" "$(readonly_path "$pi_prompt")" ||
      ng "$pi_prompt does not mention '$token'"
  done
fi

pm_prompt="pi/prompts/pm-mode.md"
grep -qF -- '~/.agents/skills/pm-mode/SKILL.md' "$(readonly_path "$pm_prompt")" 2>/dev/null ||
  ng "$pm_prompt does not point to ~/.agents/skills/pm-mode/SKILL.md"

manager_entry="claude/skills/manager/SKILL.md"
grep -qF -- '~/.agents/skills/manager/SKILL.md' "$(readonly_path "$manager_entry")" 2>/dev/null ||
  ng "$manager_entry does not point to ~/.agents/skills/manager/SKILL.md"

# --- 8: contract -------------------------------------------------------------
contract="docs/phase-contract.md"
if [[ ! -f $(readonly_path "$contract") ]]; then
  ng "missing contract: $contract"
else
  for token in '--task-file' '### RESULT' '### SECTION' '### QUESTIONS' 'orchestrator-only'; do
    grep -qF -- "$token" "$(readonly_path "$contract")" ||
      ng "$contract does not mention '$token'"
  done
fi

# --- 9: TASK_FILE out of the repository --------------------------------------
task_file_script="scripts/task-file.sh"
if [[ ! -f $(readonly_path "$task_file_script") ]]; then
  ng "missing TASK_FILE resolver: $task_file_script"
else
  [[ -x $(readonly_path "$task_file_script") ]] || ng "$task_file_script is not executable"
fi

if [[ -f $(readonly_path "$dispatcher") ]]; then
  grep -q -- '--repo=' "$(readonly_path "$dispatcher")" ||
    ng "$dispatcher does not accept --repo= (would infer repo from TASK_FILE)"
fi

for rel in claude/commands/deploy.md opencode/agents/deploy.md agents/skills/deploy/SKILL.md; do
  [[ -f $(readonly_path "$rel") ]] || continue
  if grep -q -- '--finalize' "$(readonly_path "$rel")"; then
    ng "$rel still has --finalize (TASK_FILE lives outside the repo; never commit it)"
  fi
done

for rel in claude/commands/orchestrate.md opencode/commands/orchestrate.md agents/skills/orchestrate/SKILL.md; do
  [[ -f $(readonly_path "$rel") ]] || continue
  grep -q -- 'task-file.sh' "$(readonly_path "$rel")" ||
    ng "$rel does not use task-file.sh"
  if grep -q 'docs/decisions/task-{' "$(readonly_path "$rel")"; then
    ng "$rel still contains the legacy path (.claude/docs/decisions/task-...)"
  fi
done

# --- 10: phase-map -----------------------------------------------------------
# phase-map.conf.example decides default runners. Each tier/kind must resolve and
# every spec must name a known runner (interpretation lives only in phase-run.sh).
phase_map="phase-map.conf.example"
if [[ -f $(readonly_path "$phase_map") ]] && [[ -f $(readonly_path "$dispatcher") ]]; then
  known_runners=" claude opencode2 opencode pi codex cline "
  for tier in XS S M L XL; do
    if ! map_out=$("$(readonly_path "$dispatcher")" --show-map --tier="$tier" --kind=feature \
      --map-file="$(readonly_path "$phase_map")" 2>&1); then
      ng "phase-map resolution failed (tier=${tier}): $map_out"
      continue
    fi
    for want in 'phase=team-implement' 'phase=team-review'; do
      grep -q -- "$want" <<<"$map_out" ||
        ng "phase-map --show-map lacks $want (tier=${tier})"
    done
    while IFS= read -r spec; do
      [[ -n $spec ]] || continue
      for one in ${spec//,/ }; do
        cli=${one%%:*}
        [[ "$cli" == *@* ]] && cli=${cli%@*}
        case "$known_runners" in
          *" $cli "*) ;;
          *) ng "phase-map has unknown runner: ${one} (tier=${tier})" ;;
        esac
      done
    done < <(sed -n 's/.*spec=//p' <<<"$map_out")
  done
fi

# --- poteto first batch ------------------------------------------------------
for rel in claude/commands/team-review.md opencode/agents/team-review.md agents/skills/team-review/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "missing definition: $rel"; continue; }
  grep -q -- 'BLOCKED' "$path" || ng "$rel does not mention BLOCKED"
  grep -qi -- 'independent' "$path" || ng "$rel does not mention independent"
done

# tier M+ Ponytail perspective (present in all 3 systems, including missing-skill handling)
for rel in claude/commands/team-review.md opencode/agents/team-review.md agents/skills/team-review/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || continue
  grep -qF -- 'Ponytail' "$path" || ng "$rel lacks the Ponytail perspective (tier M+)"
  grep -qF -- 'ponytail-review' "$path" || ng "$rel does not reference the ponytail-review skill"
done

for rel in claude/commands/orchestrate.md opencode/commands/orchestrate.md agents/skills/orchestrate/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "no orchestrator: $rel"; continue; }
  grep -q -- 'BLOCKED' "$path" || ng "$rel does not mention BLOCKED"
done

for rel in claude/commands/deploy.md opencode/agents/deploy.md agents/skills/deploy/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "missing definition: $rel"; continue; }
  grep -q -- 'BLOCKED' "$path" || ng "$rel does not mention BLOCKED"
done

for token in 'BLOCKED' '@level' 'skip:' 'Attention'; do
  grep -qF -- "$token" "$(readonly_path "$contract")" ||
    ng "$contract does not mention '$token'"
done

for token in '--thinking' '--effort' 'model_reasoning_effort' 'ignores @'; do
  grep -qF -- "$token" "$(readonly_path "$dispatcher")" ||
    ng "$dispatcher does not mention '$token'"
done

# P0 wiring: keep the normal-mode independent-review routes.
check_tokens() {
  local rel=$1
  shift
  for token in "$@"; do
    grep -qF -- "$token" "$(readonly_path "$rel")" || ng "$rel does not mention '$token'"
  done
}
check_tokens claude/commands/orchestrate.md 'AI: claude/' '--label=claude/' '--show-map' 'Launch and models'
check_tokens claude/commands/team-review.md 'REVIEWER' 'INDEPENDENT'
check_tokens opencode/commands/orchestrate.md 'phase-run.sh --phase=team-review' '--fallback=pi:ollama-cloud/kimi-k3'
check_tokens agents/skills/team-review/SKILL.md 'model part' 'Implementer `AI:` without `/`' '`--label` without `/`'
check_tokens docs/phase-contract.md 'Implementer `AI:` without `/`' 'LABEL=` from `phase-run.sh`'
check_tokens claude/commands/team-review.md 'Implementer `AI:` without `/`'
check_tokens opencode/agents/team-review.md '`--label` without `/`' 'Implementer `AI:` without `/`'
check_tokens agents/skills/orchestrate/SKILL.md '`LABEL=`'

# --- 12: one work-kind vocabulary --------------------------------------------
# The manager-selected kind flows through name prefix, records, request sections,
# and harness-daily classification with the same words.
WORK_KINDS=(orchestrate architect consult)
for rel in agents/skills/manager/SKILL.md docs/naming.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "missing definition: $rel"; continue; }
  grep -qF -- '--work' "$path" || ng "$rel does not mention --work"
  for kind in "${WORK_KINDS[@]}"; do
    grep -qF -- "$kind" "$path" || ng "$rel lacks work kind '$kind'"
  done
done
for rel in scripts/herdr-agent.sh scripts/harness-daily.py; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "missing definition: $rel"; continue; }
  for kind in "${WORK_KINDS[@]}"; do
    grep -qF -- "$kind" "$path" || ng "$rel lacks work kind '$kind'"
  done
done
grep -qF -- '--work' "$(readonly_path scripts/herdr-agent.sh)" ||
  ng "herdr-agent.sh lacks --work (one kind input)"

if [[ $fail -eq 0 ]]; then
  ok "phase parity (${PHASES[*]}) / 3 systems / 3 orchestrators / phase-run.sh"
  exit 0
fi

echo "phases: inconsistencies found. Align docs/phase-contract.md and the 3 definitions." >&2
exit 1
