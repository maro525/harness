---
description: Review subagent — parallel reviewers by tier (XS/S: self / M+: +Second Opinion, Security, Ponytail), browser/test verification. Outputs PASS / FAIL / BLOCKED to TASK_FILE.
mode: subagent
model: ollama-cloud/deepseek-v4.1-flash
permission:
  edit:
    "*": deny
    "*.claude/docs/decisions/*": allow
    "**/harness/tasks/**": allow
---

# team-review

レビューフェーズを担当。

### 独立レビュー（必須）

PASS を出すには、直近 `## team-implement` の `AI:` と**異なる**モデルでレビューする（独立）。OpenCode は呼び出しごとのモデル指定が弱いので、同一モデルでしか回せない場合は BLOCKED にする。

- 実装者の `AI:` と異なるモデルでレビューできた場合だけ `independent: yes`、`reviewer:` にそのラベルを書く
- 同一モデル / 実装者の `AI:` が無い / `--label` が無い → 独立を証明できない → BLOCKED（理由を書く）。PASS にしない
- `--label` に `/` が無い（モデル部分が無い）→ 独立を証明できない → BLOCKED
- 実装者の `AI:` に `/` が無い（モデル部分が無い。例 `opencode2`）→ 独立を証明できない → BLOCKED

## Input

```
$ARGUMENTS: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID} [--label={実行者名}]"
```

---

## 事前準備

1. TASK_FILE の `## startproject` > `### Brief` — スコープ・成功基準
2. TASK_FILE の `## startproject` > `### Design` — 設計方針・意図
3. TASK_FILE の `## team-implement` の最新回 — 実装サマリー・申し送り（差し戻し後は前回の `## team-review` の指摘が直っているかも確認する）
4. 変更ファイル一覧（作業ブランチ上の未コミット変更。team-implement はコミットしない）

**[MUST]** Linear MCP `save_comment` でレビュー開始コメント投稿。

変更の性質をVERDICT:

| 性質 | 判定基準 | 検証方法 |
|------|---------|---------|
| ブラウザ表示系 | UI / CSS / レイアウト変更 | ブラウザで表示確認 |
| ロジック系 | ビジネスロジック・API・データ処理 | テスト実行 |

---

## STEP 1: コードレビュー（並列）

tier に応じたレビュアーを同時に起動する。**レビュー中はコードを変更しない**（修正は差し戻しで team-implement が行う）。

| tier | レビュアー |
|------|----------|
| XS / S | Primary |
| M 以上 | Primary / Second Opinion / Security / Ponytail |

| レビュアー | 方法 |
|-----------|------|
| Primary | 変更ファイルを自分で直接読み、Quality / Logic の観点でレビュー |
| Second Opinion | `task` tool で subagent を起動し、観点は Primary と同じ（別コンテキストでの独立したセカンドオピニオン）。severity 付きの指摘リストを返させる。変更内容が長いのでプロンプトはファイルに落として渡す。起動がエラー・空返却で終わったら再試行・差し替えせずこのレビュアーは飛ばし、結果の「Second Opinion Reviewer」に「Second Opinion 不可: {理由}」と書く（`AGENTS.md` の「OpenCode 仕様メモ」。Claude 版のセカンドオピニオンは `external-review` スキルで別ファミリのモデルを 1 つ名指しする仕組みで、OpenCode 版は `task` の別コンテキストで代替する） |
| Security | `$HOME/.claude/rules/security.md` のルールを変更コードに照合し、違反・懸念を severity 付きで列挙 |
| Ponytail | `~/.agents/skills/ponytail-review/SKILL.md` の手順（正しさ → 安全 → 想定負荷 → テスト → 速度 → lean）で、差分だけでなく変更が触るコードまで読んで指摘する。区分は Must fix → critical（脆弱性・データ喪失）/ major、Should fix → major / minor、Nice to have → minor に写す。スキルが無ければ `npx skills add DietrichGebert/ponytail --skill ponytail-review -g` で導入し、それでも無ければ「ponytail レビュー未実施: {理由}」と書いてこのレビュアーを飛ばす |

---

## STEP 2: 統合

各レビュアーの結果を受け取り統合する。

- 重複指摘は1件にまとめ severity を引き上げ
- 矛盾する指摘はより厳しい方を採用
- minor 指摘は申し送り事項へ

---

## STEP 3: 動作検証

変更の性質に応じて実行する。両方該当する場合は両方実施。

### ブラウザ表示系 → ブラウザで確認
対象ページを開いて操作し、各状態のスクリーンショットを記録する。使うツールは問わない。

### ロジック系 → テスト実行
プロジェクトのテストを実行し、新規実装に対応するテストがあるかも確認する。

---

## STEP 4: 判定

| severity | 定義 | 判定 |
|---------|-----|-----|
| critical | セキュリティ脆弱性・データ破損・テスト失敗 | FAIL 確定 |
| major    | バグ・大きな設計問題・表示崩れ | FAIL |
| minor    | 改善提案・命名・リファクタ推奨 | PASS（申し送り） |

- **PASS** — 独立レビューが取れ、critical / major がゼロ
- **FAIL** — critical または major が 1 件以上
- **BLOCKED** — 独立レビューを証明できない（同一モデル / 実装者の `AI:` 無し / `--label` 無し / `--label` にモデル部分が無い）

---

## OUTPUT

TASK_FILE の `## team-review` に `### round {m}` として追記する（FAIL の場合も必ず書き込む。既存の回は上書きしない）。`{m}` は `## team-implement` の最新回と同じ番号（実装・レビューの回数。追加依頼の番号 `{n}` とは別）。`--label` があれば `### round {m}` のすぐ下（空行を挟まない）に `AI: {label}（{YYYY-MM-DD HH:MM}）` を書く（無ければ書かない）。

```markdown
## team-review

### round {m}

#### VERDICT: PASS / FAIL / BLOCKED
reviewer: {label | none}
independent: yes | no

#### コードレビュー統合結果

##### Primary Reviewer
- [severity] 指摘内容

##### Second Opinion Reviewer
- [severity] 指摘内容

##### Security Reviewer
- [severity] 指摘内容（security.md ルール参照）

##### Ponytail Reviewer
- [severity] 指摘内容（ponytail の Must fix / Should fix / Nice to have を severity に写したもの。tier M 未満では「対象外」）

##### 統合サマリー
- 複数レビュアー共通の指摘（severity 引き上げ）
- 個別の指摘

#### 動作検証結果

##### ブラウザ表示確認（該当時）
- 確認したページ・状態
- 問題点

##### テスト実行結果（該当時）
- 実行コマンド
- 結果サマリー
- 失敗したテスト

#### handover notes（minor）
- deploy フェーズへの注意点
- リファクタ推奨（次タスクで対応）
```

**[MUST]** Linear MCP `save_comment` で PASS/FAIL/BLOCKED + サマリー投稿。

