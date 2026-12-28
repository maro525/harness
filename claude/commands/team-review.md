---
name: team-review
description: Review phase — parallel reviewers by tier (XS/S: Claude / M+: +OpenCode, Security, Ponytail), browser check or test execution; returns a review payload. The caller writes TASK_FILE and posts to Linear. Called by /orchestrate with tier, task-file, linear-id.
context: fork
agent: general-purpose
model: opus
color: yellow
allowed-tools: Read, Write, Bash, Grep, Glob, Agent, Skill, AskUserQuestion, TodoWrite, mcp__linear-server__get_issue
---

# team-review

## 今回の引数

$ARGUMENTS

（引数の置き場所はここだけ。本文の「引数」はこの値を指す。Agent ツール経由で起動された場合は、プロンプトの `ARGUMENTS:` 行が引数）

レビューフェーズを担当。

**TASK_FILE への書き込みと Linear への投稿は行わない。** 結果は OUTPUT フォーマットで呼び出し元（`/orchestrate` STEP 5）に返し、TASK_FILE の更新・Linear コメント投稿は呼び出し元が行う。TASK_FILE は Read のみ。

### 独立レビュー（必須）

PASS を出すには、実装者と別モデルの独立レビューが取れている必要がある。実装者の `AI:` は直近 `## team-implement` から読む。

- 実装者の `AI:` が無い → BLOCKED（PASS にしない）
- 実装者の `AI:` に `/` が無い（モデル部分が無い）→ BLOCKED
- external-review（`~/.agents/skills/external-review/SKILL.md`）で別ファミリのモデルを 1 つ立てて動いた → `REVIEWER: {MODEL= の値}`、`INDEPENDENT: yes`（実装者と別ファミリ）
- `{AI_MODEL}` が実装者と同じモデル名なら独立とみなさない（その場合は BLOCKED）
- 動かなかった → 自分の `--label`（無ければ `claude/opus`）と実装者を比較。同じ → BLOCKED、違う → `REVIEWER: {自分の label}`、`INDEPENDENT: yes`
- 実装者が `claude/best` のときは具体モデル名が無いので、ラベル比較で独立としない。OpenCode Reviewer があるときだけ `INDEPENDENT: yes`、無ければ BLOCKED

## Input

```
引数の形式: "{task description} --tier={XS|S|M|L|XL} --task-file={TASK_FILE} --linear-id={LINEAR_ID}"
```

| 引数 | 説明 |
|---|---|
| `--tier` | orchestrator が判定済み |
| `--task-file` | orchestrator が作成済みのタスクファイルパス |
| `--linear-id` | orchestrator が確認済みの Linear タスク ID |
| `--label` | レビュアーのラベル（`claude/opus` など）。無ければ `claude/opus` として扱う |

## 事前準備

レビュー開始前に必ず以下を読む。

1. TASK_FILE の `## startproject` > `### Brief` — スコープ・成功基準
2. TASK_FILE の `## startproject` > `### Design` — 設計方針・意図
3. TASK_FILE の `## team-implement` の最新回 — 実装サマリー・申し送り事項（差し戻し後は前回の `## team-review` の指摘が直っているかも確認する）
4. 変更ファイル一覧（作業ブランチ上の未コミット変更。team-implement はコミットしない）

変更の性質を判定する（複数該当可）:

| 性質 | 判定基準 | 検証方法 |
|---|---|---|
| ブラウザ表示系 | UI コンポーネント・CSS・レイアウト変更を含む | ブラウザで表示確認 |
| ロジック系 | ビジネスロジック・API・データ処理を含む | テスト実行 |

## STEP 1: コードレビュー（並列）

tier に応じたレビュアーを同時に起動する。**レビュー中はコードを変更しない**（修正は差し戻しで team-implement が行う）。

| tier | レビュアー |
|---|---|
| XS / S | Claude |
| M 以上 | Claude / OpenCode / Security / Ponytail |

team-review は map の spec に従って orchestrate から Skill（`claude:opus`）または Agent（`claude:sonnet` / `claude:haiku`）で起動され、`pi:` / `codex:` の spec では `phase-run.sh` が起動する。どの経路でも Claude レビュアーは自分が担当し、Agent ツールは使わない（orchestrate.md「起動方法とモデル」）。

| レビュアー | 方法 |
|---|---|
| Claude | 変更ファイルを直接読み、Quality / Logic の観点でレビュー |
| OpenCode | 下記。観点は Claude と同じ（別モデルによるセカンドオピニオン） |
| Security | `$HOME/.claude/rules/security.md` のルールを変更コードに照合し、違反・懸念を severity 付きで列挙 |
| Ponytail | `~/.agents/skills/ponytail-review/SKILL.md` の手順（正しさ → 安全 → 想定負荷 → テスト → 速度 → lean）で、差分だけでなく変更が触るコードまで読んで指摘する。区分は Must fix → critical（脆弱性・データ喪失）/ major、Should fix → major / minor、Nice to have → minor に写す。スキルが無ければ `npx skills add DietrichGebert/ponytail --skill ponytail-review -g` で導入し、それでも無ければ「ponytail レビュー未実施: {理由}」と書いてこのレビュアーを飛ばす |
### external-review（別ファミリのレビュアー）

変更内容が長いのでプロンプトはファイルに落として渡す。`~/.agents/skills/external-review/SKILL.md` の手順で、Herdr に**実装者と別ファミリのモデルを 1 つ**立てて `ask` で同期に受ける（連鎖は使わない）。記録は `$HOME/.claude/rules/tool-routing.md` の「external-review（独立レビュー）」に従う。失敗したときだけこのレビュアーを飛ばし、結果に「セカンドオピニオン不可: {理由}」と書く（成功したら `MODEL=` を「AI」として残す）。

```bash
~/.claude/scripts/herdr-agent.sh ensure codex-review-{LINEAR_ID 小文字} --kind codex \
  --repo "$PWD" -- -s read-only -a never -m gpt-6-sol
~/.claude/scripts/herdr-agent.sh ask codex-review-{LINEAR_ID 小文字} /tmp/review.md \
  --answer-file /tmp/review.answer.md --timeout 20m
```

プロンプトの中身:
```
DO NOT USE ANY TOOLS.
以下のコード変更をレビューしてください。Quality / Logic の観点で問題点と改善提案を列挙してください。

{変更ファイルの内容}
```

## STEP 2: 統合

- 重複する指摘は 1 件にまとめ、severity を引き上げる
- 矛盾する指摘はより厳しい方を採用
- minor 指摘はまとめて申し送り事項へ

## STEP 3: 動作検証

変更の性質に応じて実行する（両方該当なら両方）。

- **ブラウザ表示系:** 対象ページを開いて操作し、各状態のスクリーンショットを記録する。使うツールは問わない
- **ロジック系:** プロジェクトのテストを実行し、新規実装に対応するテストがあるかも確認する

XS は動作検証を省いてよい（「未実施: XS のため」と書く）。

## STEP 4: 判定

統合レビュー結果と動作検証結果をもとに判定する。

| severity | 定義 | 判定への影響 |
|---|---|---|
| critical | セキュリティ脆弱性・データ破損リスク・テスト失敗 | FAIL 確定 |
| major | バグ・大きな設計問題・表示崩れ | FAIL |
| minor | 改善提案・命名・スタイル・リファクタリング推奨 | PASS（申し送りとして記録） |

- **PASS** — 独立レビュー（実装者と別モデルのレビュアー）が取れ、critical / major がゼロ
- **FAIL** — critical または major が 1 件以上
- **BLOCKED** — 独立レビューを証明できない（別モデルのレビュアーが取れない / `--label` 無し / 実装者の `AI:` 無し / 同一）

## OUTPUT

以下のフォーマットを最終レスポンスとしてそのまま返す。

```markdown
### VERDICT
PASS | FAIL | BLOCKED
REVIEWER: {label}
INDEPENDENT: yes | no

### REVIEW

#### コードレビュー統合結果

##### Claude Reviewer
- [severity] 指摘内容

##### OpenCode Reviewer
- AI: {AI_MODEL}（落とした候補があれば `{model} は {理由} で skip`）
- [severity] 指摘内容

##### Security Reviewer
- [severity] 指摘内容（security.md ルール参照）

##### Ponytail Reviewer
- [severity] 指摘内容（ponytail の Must fix / Should fix / Nice to have を severity に写したもの。tier M 未満では「対象外」）

##### 統合サマリー
- 複数レビュアー共通の指摘（severity 引き上げ）
- 個別の指摘

#### 動作検証結果

##### ブラウザ表示確認（該当する場合）
- 確認したページ・状態
- 問題点（あれば）

##### テスト実行結果（該当する場合）
- 実行コマンド
- 結果サマリー
- 失敗したテスト（あれば）

#### handover notes（minor）
- deploy フェーズへの注意点
- リファクタリング推奨（次タスクで対応）

### LINEAR_COMMENT
（Linear に投稿するレビュー結果コメント本文。PASS/FAIL/BLOCKED + サマリー）
```
