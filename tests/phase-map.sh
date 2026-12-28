#!/bin/bash
# phase-map（claude/phase-map.conf）のテスト。--map-file= で一時ファイルだけを見せ、
# ~/.claude/phase-map.conf は読ませない（手元の設定でテストが変わらないように）。
#
# 確かめること:
#   1. 具体的なキーが優先される
#      （{kind}.{tier}.{phase} > {kind}.{phase} > {tier}.{phase} > {phase}）
#   2. fallback は conf から読み、--fallback が上書きする
#   3. team-review にモデルが無ければ exit 2（キー名を出す）
#   4. 実装者とレビューアが同じモデルなら exit 2（CLI 名が違っても同じ）
#   5. --show-map は --task-file 無し・git リポジトリの外でも動く
#   6. --runner は map のどの層よりも優先する
#   7. 実 run の stderr は試行ごとに MAP=（source と spec）を 1 行出す
#
# Usage: tests/phase-map.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/claude/scripts/phase-run.sh"
TMP=$(mktemp -d "/tmp/$(basename "$HARNESS").XXXXXX")
trap 'rm -rf "$TMP"' EXIT
fails=0

ok() { echo "ok   $1"; }
ng() {
  echo "NG   $1"
  fails=$((fails + 1))
}

check() { # name want got
  if [[ "$3" == "$2" ]]; then ok "$1"; else ng "$1（want=$2 got=$3）"; fi
}

contains() { # name pattern text
  if grep -qF -- "$2" <<<"$3"; then
    ok "$1"
  else
    ng "$1（'$2' が無い）"
    sed 's/^/     | /' <<<"$3"
  fi
}

show_map() { # conf tier kind [extra args...]
  local conf=$1 tier=$2 kind=$3
  shift 3
  "$SCRIPT" --show-map --map-file="$conf" --tier="$tier" --kind="$kind" "$@"
}

line_of() { sed -n "/^phase=$1 /p" <<<"$2"; }
source_of() { line_of "$1" "$2" | sed -n 's/.* source=\([^ ]*\) .*/\1/p'; }
spec_of() { line_of "$1" "$2" | sed -n 's/.* spec=\(.*\)$/\1/p'; }

# --- 1. 具体的なキーが優先される ---------------------------------------------
# モデル部分はすべて違える（同じモデルだと独立レビューの検査で止まる）
cat >"$TMP/layers.conf" <<'CONF'
# 層を上から順に消して、どのキーが勝つかを見る
feature.L.team-implement = pi:ollama-cloud/deepseek-v4.1-flash
feature.team-implement   = codex:gpt-6-sol
L.team-implement         = claude:sonnet
team-implement           = cline:glm-5.3

feature.L.team-review    = claude:opus
CONF

cp "$TMP/layers.conf" "$TMP/layer.conf"
expect_layer() { # key
  local out
  out=$(show_map "$TMP/layer.conf" L feature)
  check "layer: $1 wins（source）" "$1" "$(source_of team-implement "$out")"
  grep -v "^$1 " "$TMP/layer.conf" >"$TMP/layer.next" && mv "$TMP/layer.next" "$TMP/layer.conf"
}
expect_layer feature.L.team-implement
expect_layer feature.team-implement
expect_layer L.team-implement
expect_layer team-implement

out=$(show_map "$TMP/layers.conf" L feature)
check "layer: the most specific spec" \
  'pi:ollama-cloud/deepseek-v4.1-flash' "$(spec_of team-implement "$out")"

# --- 2. fallback は conf から読み、--fallback が上書きする --------------------
cat >"$TMP/fallback.conf" <<'CONF'
fallback = codex:gpt-6-sol,pi:ollama-cloud/deepseek-v4-pro
CONF
out=$(show_map "$TMP/fallback.conf" M feature)
contains "fallback: read from the conf" 'fallback source=conf spec=codex:gpt-6-sol,pi:ollama-cloud/deepseek-v4-pro' "$out"
out=$(show_map "$TMP/fallback.conf" M feature --fallback=cline:glm-5.3,claude:haiku)
contains "fallback: --fallback overrides the conf" 'fallback source=arg spec=cline:glm-5.3,claude:haiku' "$out"
out=$(show_map "$TMP/layers.conf" M feature) # conf に fallback が無い
contains "fallback: built-in default" 'fallback source=default spec=codex,cline,pi' "$out"

# --- 3. team-review にモデルが無ければ exit 2 --------------------------------
cat >"$TMP/rev-nomodel.conf" <<'CONF'
M.team-implement = pi:ollama-cloud/deepseek-v4.1-flash
M.team-review    = codex
CONF
show_map "$TMP/rev-nomodel.conf" M feature >"$TMP/o3" 2>"$TMP/e3"
code=$?
check "no-model: exit 2" 2 "$code"
contains "no-model: names the key" 'M.team-review' "$(cat "$TMP/e3")"
contains "no-model: says why" 'team-review はモデルまで指定すること' "$(cat "$TMP/e3")"

# --- 4. 実装者と同じモデルなら exit 2（CLI が違っても同じ） ------------------
cat >"$TMP/same-model.conf" <<'CONF'
M.team-implement = pi:ollama-cloud/deepseek-v4.1-flash
M.team-review    = codex:ollama-cloud/deepseek-v4.1-flash@high
CONF
show_map "$TMP/same-model.conf" M feature >"$TMP/o4" 2>"$TMP/e4"
code=$?
check "same-model: exit 2" 2 "$code"
contains "same-model: names the implementer" 'M.team-implement' "$(cat "$TMP/e4")"
contains "same-model: names the reviewer" 'M.team-review' "$(cat "$TMP/e4")"
contains "same-model: says why" '実装者と同じモデルでは独立レビューにならない' "$(cat "$TMP/e4")"

# --- 5. --task-file 無し・git リポジトリの外でも --show-map は動く -----------
if git -C "$TMP" rev-parse --show-toplevel >/dev/null 2>&1; then
  ng "5: $TMP が git リポジトリの中にある（テストの前提が崩れている）"
else
  out=$(cd "$TMP" && show_map "$TMP/layers.conf" L feature)
  code=$?
  check "outside git: exit 0（no --task-file / --repo）" 0 "$code"
  contains "outside git: team-implement を出す" 'phase=team-implement' "$out"
  contains "outside git: team-review を出す" 'phase=team-review' "$out"
fi

# --- 6. --runner は map のどの層よりも優先する ------------------------------
out=$(show_map "$TMP/layers.conf" L feature --runner=codex:gpt-6-sol)
code=$?
check "runner: exit 0" 0 "$code"
check "runner: all four phases" 4 "$(grep -c 'source=runner' <<<"$out")"
check "runner: the spec is used as-is" \
  'codex:gpt-6-sol' "$(spec_of team-review "$out")"

# --- 7. 実 run の stderr は試行ごとに MAP= を出す ---------------------------
mkdir -p "$TMP/bin"
cat >"$TMP/bin/claude" <<'FAKE_CLAUDE'
#!/bin/bash
echo "### RESULT"
echo "phase: fake"
FAKE_CLAUDE
chmod +x "$TMP/bin/claude"
: >"$TMP/task.md"
out=$(PATH="$TMP/bin:$PATH" "$SCRIPT" --phase=team-review --task-file="$TMP/task.md" \
  --repo="$HARNESS" --map-file="$TMP/layers.conf" --tier=L --kind=feature \
  --fallback=claude:haiku 2>"$TMP/e7")
code=$?
check "run: exit 0" 0 "$code"
contains "run: MAP= names the source" \
  'MAP=phase=team-review source=feature.L.team-review spec=claude:opus' "$(cat "$TMP/e7")"
contains "run: the existing PHASE= line survives" 'PHASE=team-review' "$(cat "$TMP/e7")"

echo ""
if ((fails == 0)); then
  echo "all pass"
  exit 0
fi
echo "$fails failed"
exit 1
