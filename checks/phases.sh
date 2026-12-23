#!/bin/bash
# Phase parity check — the 4 phases must be defined for all three systems and
# must satisfy docs/phase-contract.md.
#
# Checked here (structure only; behaviour is reviewed by hand):
#   1. every phase definition exists for claude / opencode / agents skills
#   2. every definition takes --task-file
#   3. the self-writing systems (opencode agents, agents skills) support --label
#      and therefore write the AI line
#   4. orchestrator 専権: no phase definition contains a `status:` assignment
#      (the three orchestrators do own it)
#   5. the three orchestrators know all 4 phases and both extra modes (3F / 3P)
#   6. phase-run.sh exists, is executable, and knows every runner
#   7. the sync scripts list the files they distribute
#   8. docs/phase-contract.md still states the contract (RESULT / QUESTIONS /
#      --task-file / status は orchestrator 専権)
#   9. TASK_FILEs live outside the repository: task-file.sh exists and is
#      distributed, phase-run.sh takes --repo=, no definition re-introduces
#      --finalize, and the orchestrators resolve paths through task-file.sh
#  10. claude/phase-map.conf resolves for every tier and names known runners
#      (specs are read from phase-run.sh --show-map, never re-parsed here)
#  11. tier M 以上の Ponytail 観点が team-review の 3 系統そろっている
#  12. work kind（orchestrate / architect / consult）は 1 つの語彙で、
#      manager / naming / herdr-agent.sh / harness-daily.py が同じ 3 語を使う
#
# Usage: checks/phases.sh
# Exit: 0 = ok / 1 = 不整合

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
      ng "定義が無い: $rel"
      continue
    fi
    grep -q -- '--task-file' "$(readonly_path "$rel")" ||
      ng "--task-file の記述が無い: $rel"
  done

  # The self-writing systems must be able to record who ran them.
  for rel in "$opencode" "$skill"; do
    [[ -f $(readonly_path "$rel") ]] || continue
    grep -q -- '--label' "$(readonly_path "$rel")" ||
      ng "--label の記述が無い: $rel"
    grep -qE '(^|[^A-Za-z])AI:' "$(readonly_path "$rel")" ||
      ng "AI: の記述が無い: $rel"
  done
done

# --- 4: status is orchestrator-only (except the initial creation) -----------
for phase in "${PHASES[@]}"; do
  for rel in "claude/commands/$phase.md" "opencode/agents/$phase.md" "agents/skills/$phase/SKILL.md"; do
    [[ -f $(readonly_path "$rel") ]] || continue
    while IFS= read -r value; do
      [[ -z "$value" ]] && continue
      if [[ "$value" != "planning" ]]; then
        ng "フェーズ定義が status: $value を書いている（orchestrator 専権）: $rel"
      fi
    done < <(awk -F'status:' '/^[[:space:]]*(-[[:space:]]*)?status:/ { v=$2; gsub(/^[ \t]+|[ \t]+$/, "", v); print v }' "$(readonly_path "$rel")")
  done
done

# --- 5: orchestrators --------------------------------------------------------
for rel in claude/commands/orchestrate.md opencode/commands/orchestrate.md agents/skills/orchestrate/SKILL.md; do
  path=$(readonly_path "$rel")
  if [[ ! -f $path ]]; then
    ng "orchestrator が無い: $rel"
    continue
  fi
  for phase in "${PHASES[@]}"; do
    grep -q -- "$phase" "$path" || ng "$rel に $phase の記述が無い"
  done
  for mode in 3F 3P; do
    grep -q -- "STEP $mode" "$path" || ng "$rel に STEP $mode（$mode モード）が無い"
  done
done

# --- 6: dispatcher -----------------------------------------------------------
dispatcher="claude/scripts/phase-run.sh"
if [[ ! -f $(readonly_path "$dispatcher") ]]; then
  ng "ディスパッチャが無い: $dispatcher"
else
  [[ -x $(readonly_path "$dispatcher") ]] || ng "$dispatcher に実行ビットが無い"
  for runner in claude opencode2 opencode pi codex cline grok; do
    grep -q "^    $runner)" "$(readonly_path "$dispatcher")" ||
      ng "$dispatcher に runner '$runner' が無い"
  done
fi

# --- 7: sync scripts ---------------------------------------------------------
declare -A sync_lists=(
  [sync-claude.sh]="commands/orchestrate.md commands/team-review.md rules/tool-routing.md scripts/phase-run.sh scripts/task-file.sh scripts/herdr-agent.sh scripts/firecrawl.sh skills/manager/SKILL.md phase-map.conf"
  [sync-opencode.sh]="commands/orchestrate.md agents/team-review.md"
)
for script in "${!sync_lists[@]}"; do
  path=$(readonly_path "$script")
  if [[ ! -f $path ]]; then
    ng "同期スクリプトが無い: $script"
    continue
  fi
  for entry in ${sync_lists[$script]}; do
    grep -q -- "$entry" "$path" || ng "$script の配布対象に $entry が無い"
  done
done

# The skill and prompt lists are derived from the filesystem, so a skill nobody
# distributes fails here (2026-11: harness-status, pm-mode).
agent_array=$(grep -m1 '^AGENT_SKILLS=' "$(readonly_path sync-agents.sh)" 2>/dev/null | tr '()' '  ')
for dir in "$HARNESS"/agents/skills/*/; do
  name=$(basename "$dir")
  [[ -f "$dir/SKILL.md" ]] || continue
  case " $agent_array " in
    *" $name "*) ;;
    *) ng "sync-agents.sh の AGENT_SKILLS に $name が無い" ;;
  esac
done

prompt_array=$(grep -m1 '^PI_PROMPTS=' "$(readonly_path sync-pi.sh)" 2>/dev/null | tr '()' '  ')
for prompt in "$HARNESS"/pi/prompts/*.md; do
  name=$(basename "$prompt")
  case " $prompt_array " in
    *" $name "*) ;;
    *) ng "sync-pi.sh の PI_PROMPTS に $name が無い" ;;
  esac
done

# The extension list is explicit (sync-pi.sh names every file it owns), so a
# renamed or deleted file shows up here instead of at distribution time.
ext_array=$(awk '/^PI_EXTENSIONS=\(/ { f = 1; next } f && /^\)/ { exit } f { gsub(/^[[:space:]]+/, ""); print }' \
  "$(readonly_path sync-pi.sh)" 2>/dev/null)
while IFS= read -r ext; do
  [[ -n $ext ]] || continue
  [[ -f $(readonly_path "pi/$ext") ]] || ng "sync-pi.sh が配布する pi/$ext が無い"
done <<<"$ext_array"

# --- 7b: pi prompt wrapper ---------------------------------------------------
pi_prompt="pi/prompts/orchestrate.md"
if [[ ! -f $(readonly_path "$pi_prompt") ]]; then
  ng "pi の orchestrate プロンプトが無い: $pi_prompt"
else
  for token in '~/.agents/skills/orchestrate/SKILL.md' '--task-file' '--phase' '--tier'; do
    grep -qF -- "$token" "$(readonly_path "$pi_prompt")" ||
      ng "$pi_prompt に '$token' の記述が無い"
  done
fi

pm_prompt="pi/prompts/pm-mode.md"
grep -qF -- '~/.agents/skills/pm-mode/SKILL.md' "$(readonly_path "$pm_prompt")" 2>/dev/null ||
  ng "$pm_prompt が ~/.agents/skills/pm-mode/SKILL.md を指していない"

manager_entry="claude/skills/manager/SKILL.md"
grep -qF -- '~/.agents/skills/manager/SKILL.md' "$(readonly_path "$manager_entry")" 2>/dev/null ||
  ng "$manager_entry が汎用版 ~/.agents/skills/manager/SKILL.md を指していない"

# --- 8: contract -------------------------------------------------------------
contract="docs/phase-contract.md"
if [[ ! -f $(readonly_path "$contract") ]]; then
  ng "契約が無い: $contract"
else
  for token in '--task-file' '### RESULT' '### SECTION' '### QUESTIONS' 'orchestrator 専権'; do
    grep -qF -- "$token" "$(readonly_path "$contract")" ||
      ng "$contract に '$token' の記述が無い"
  done
fi

# --- 9: TASK_FILE out of the repository --------------------------------------
task_file_script="claude/scripts/task-file.sh"
if [[ ! -f $(readonly_path "$task_file_script") ]]; then
  ng "TASK_FILE の解決スクリプトが無い: $task_file_script"
else
  [[ -x $(readonly_path "$task_file_script") ]] || ng "$task_file_script に実行ビットが無い"
fi

if [[ -f $(readonly_path "$dispatcher") ]]; then
  grep -q -- '--repo=' "$(readonly_path "$dispatcher")" ||
    ng "$dispatcher が --repo= を受け付けていない（TASK_FILE から repo を推定してしまう）"
fi

for rel in claude/commands/deploy.md opencode/agents/deploy.md agents/skills/deploy/SKILL.md; do
  [[ -f $(readonly_path "$rel") ]] || continue
  if grep -q -- '--finalize' "$(readonly_path "$rel")"; then
    ng "$rel に --finalize が残っている（TASK_FILE はリポジトリ外なのでコミットしない）"
  fi
done

for rel in claude/commands/orchestrate.md opencode/commands/orchestrate.md agents/skills/orchestrate/SKILL.md; do
  [[ -f $(readonly_path "$rel") ]] || continue
  grep -q -- 'task-file.sh' "$(readonly_path "$rel")" ||
    ng "$rel が task-file.sh を使っていない"
  if grep -q 'docs/decisions/task-{' "$(readonly_path "$rel")"; then
    ng "$rel に旧パス（.claude/docs/decisions/task-…）が残っている"
  fi
done

# --- 10: phase-map -----------------------------------------------------------
# フェーズの既定の runner は claude/phase-map.conf が決める。tier / kind ごとに
# 解決できて、出てくる spec が実在の runner であること（--show-map の出力を
# 唯一の材料にするので、解釈は phase-run.sh 側だけにある）。
phase_map="claude/phase-map.conf"
if [[ -f $(readonly_path "$phase_map") ]] && [[ -f $(readonly_path "$dispatcher") ]]; then
  known_runners=" claude opencode2 opencode pi codex cline "
  for tier in XS S M L XL; do
    if ! map_out=$("$(readonly_path "$dispatcher")" --show-map --tier="$tier" --kind=feature \
      --map-file="$(readonly_path "$phase_map")" 2>&1); then
      ng "phase-map の解決に失敗（tier=$tier）: $map_out"
      continue
    fi
    for want in 'phase=team-implement' 'phase=team-review'; do
      grep -q -- "$want" <<<"$map_out" ||
        ng "phase-map の --show-map に $want が無い（tier=$tier）"
    done
    while IFS= read -r spec; do
      [[ -n $spec ]] || continue
      for one in ${spec//,/ }; do
        cli=${one%%:*}
        [[ "$cli" == *@* ]] && cli=${cli%@*}
        case "$known_runners" in
          *" $cli "*) ;;
          *) ng "phase-map に未知の runner: $one（tier=$tier）" ;;
        esac
      done
    done < <(sed -n 's/.*spec=//p' <<<"$map_out")
  done
fi

# --- poteto first batch ------------------------------------------------------
for rel in claude/commands/team-review.md opencode/agents/team-review.md agents/skills/team-review/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "定義が無い: $rel"; continue; }
  grep -q -- 'BLOCKED' "$path" || ng "$rel に BLOCKED が無い"
  grep -q -- '独立' "$path" || ng "$rel に 独立 が無い"
done

# tier M 以上の Ponytail 観点（外部スキル。無い環境の扱いも含めて 3 系統そろえる）
for rel in claude/commands/team-review.md opencode/agents/team-review.md agents/skills/team-review/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || continue
  grep -qF -- 'Ponytail' "$path" || ng "$rel に Ponytail（tier M 以上の観点）が無い"
  grep -qF -- 'ponytail-review' "$path" || ng "$rel が ponytail-review スキルを指していない"
done

for rel in claude/commands/orchestrate.md opencode/commands/orchestrate.md agents/skills/orchestrate/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "orchestrator が無い: $rel"; continue; }
  grep -q -- 'BLOCKED' "$path" || ng "$rel に BLOCKED が無い"
done

for rel in claude/commands/deploy.md opencode/agents/deploy.md agents/skills/deploy/SKILL.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "定義が無い: $rel"; continue; }
  grep -q -- 'BLOCKED' "$path" || ng "$rel に BLOCKED が無い"
done

for token in 'BLOCKED' '@level' 'skip:' 'Attention'; do
  grep -qF -- "$token" "$(readonly_path "$contract")" ||
    ng "$contract に '$token' の記述が無い"
done

for token in '--thinking' '--effort' 'model_reasoning_effort' 'ignores @'; do
  grep -qF -- "$token" "$(readonly_path "$dispatcher")" ||
    ng "$dispatcher に '$token' の記述が無い"
done

# P0 wiring: keep the normal-mode independent-review routes.
check_tokens() {
  local rel=$1
  shift
  for token in "$@"; do
    grep -qF -- "$token" "$(readonly_path "$rel")" || ng "$rel に '$token' の記述が無い"
  done
}
check_tokens claude/commands/orchestrate.md 'AI: claude/' '--label=claude/' '--show-map' '起動方法とモデル'
check_tokens claude/commands/team-review.md 'REVIEWER' 'INDEPENDENT'
check_tokens opencode/commands/orchestrate.md 'phase-run.sh --phase=team-review' '--fallback=pi:ollama-cloud/kimi-k3'
check_tokens agents/skills/team-review/SKILL.md 'モデル部分' '実装者の `AI:` に `/` が無い' '`--label` に `/` が無い'
check_tokens docs/phase-contract.md '実装者の `AI:` に `/` が無い' '`LABEL=` を正として'
check_tokens claude/commands/team-review.md '実装者の `AI:` に `/` が無い'
check_tokens opencode/agents/team-review.md '`--label` に `/` が無い' '実装者の `AI:` に `/` が無い'
check_tokens agents/skills/orchestrate/SKILL.md '`LABEL=`'

# --- 12: work kind の語彙は 1 つ ---------------------------------------------
# manager が決めた種別が名前の接頭辞・記録・依頼文の節・harness-daily の分類に
# 同じ語で流れる。どれか 1 つが別の語になったら気づけるようにする。
WORK_KINDS=(orchestrate architect consult)
for rel in agents/skills/manager/SKILL.md docs/naming.md; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "定義が無い: $rel"; continue; }
  grep -qF -- '--work' "$path" || ng "$rel に --work の記述が無い"
  for kind in "${WORK_KINDS[@]}"; do
    grep -qF -- "$kind" "$path" || ng "$rel に work kind '$kind' が無い"
  done
done
for rel in claude/scripts/herdr-agent.sh claude/scripts/harness-daily.py; do
  path=$(readonly_path "$rel")
  [[ -f $path ]] || { ng "定義が無い: $rel"; continue; }
  for kind in "${WORK_KINDS[@]}"; do
    grep -qF -- "$kind" "$path" || ng "$rel に work kind '$kind' が無い"
  done
done
grep -qF -- '--work' "$(readonly_path claude/scripts/herdr-agent.sh)" ||
  ng "herdr-agent.sh に --work が無い（種別の入力口は 1 つ）"

if [[ $fail -eq 0 ]]; then
  ok "phase parity (${PHASES[*]}) / 3 系統 / orchestrator 3 本 / phase-run.sh"
  exit 0
fi

echo "phases: 不整合あり。docs/phase-contract.md と 3 系統の定義を揃える。" >&2
exit 1
