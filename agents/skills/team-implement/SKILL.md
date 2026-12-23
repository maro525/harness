---
name: team-implement
description: Implementation phase for a task file — read Brief / Design / Plan, work on a feature branch with tests first, then append an implementation report to the team-implement section of TASK_FILE without committing. Use when asked to implement a planned task or fix review findings recorded in a TASK_FILE.
metadata:
  phase: team-implement
  writes: "## team-implement / ## Meta の branch: と base:"
---

# team-implement

実装フェーズを担当する。TASK_FILE の `## startproject` に沿ってコード（実装・テスト）を書き、作業ブランチの作成も自分で行う。
結果は TASK_FILE の `## team-implement` に**自分で書き込む**。**コミットはしない**（レビュー通過後に deploy が行う）。

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={実行者名}]"
```

| 引数 | 説明 |
|---|---|
| `--task-file` | **必須**。存在しなければ中止して報告する（計画フェーズが先） |
| `--tier` | 省略時は `## Meta` の `tier:`、それも無ければ S |
| `--linear-id` | 省略時は `## Meta` の `linear_id:`。無い／`NOLINEAR` なら Linear には投稿しない |
| `--label` | 実行者名（例 `{ai}/{model}`）。見出しの直下の `AI:` 行に書く。直接呼ぶときは省略可 |

## 書き込み規約

- 書くのは `## team-implement` と、`## Meta` の `branch:` / `base:` だけ。**`## Meta` の `status:` は絶対に書かない**。それ以外の場所には何も追記しない
- `##` 見出しを増やさない（かんばんが `##` 見出しで列を判定する。`###` 以下は自由）
- `## team-implement` の**末尾**に `### round {m}` を追記する。見出しに実行者名や日時を入れない。m は既存の `### round {m}` の最大 + 1（初回は 1）。追加依頼の番号 `{n}` とは別に数える
- `--label` があれば見出しの**すぐ下の行**（空行を挟まない）に `AI: {label}（{YYYY-MM-DD HH:MM}）` を書く。無ければこの行は書かない（自分の名前を推定して書かない）
- 節の中に「どの経路で・どのツールから実行されたか」の説明は書かない（実行者は `AI:` の行だけで示す）
- 既存の回は上書きしない
- 日時は `date '+%Y-%m-%d %H:%M'` の形式。呼び出し元がプロンプトで日時を渡していればその値を使い、無ければ `date` で取る（推定でつくらない）

### 手順の記録

- `### Plan` / `### round {m}` の各手順は消さずに残す
- やらない手順は `- skip: {理由}`、できない手順は `- BLOCKED: {理由}` に書き換える（行は消さない）
- 理由の無い `- skip:` は書かない

## 対話と外部ツール

- ユーザーに質問できる環境なら質問してよい。できない（非対話実行・応答が返らない）なら止まらず妥当な推定で続行し、置いた前提を今回の回の `#### assumptions (inferred)` に残す
- サブエージェント・Linear 連携は「使えるなら使う、無ければ自分で行い、その旨を節に書く」。再試行やモデルの差し替えはしない
- Linear: 連携ツールがあれば LINEAR_ID に実装完了コメントを投稿し、無ければ投稿しない。Linear のステータスは変えない。**3 行以上になるなら文面は `~/.claude/scripts/draft.sh --kind=comment` に下書きさせる**（投稿は自分。事実・数値は照合する）

## 事前準備

実装開始前に必ず TASK_FILE の以下を読む。

1. `## startproject` > `### Brief` — 概要・スコープ・成功基準
2. `## startproject` > `### Design` — 設計方針とその理由
3. `## startproject` > `### Plan` — 実装タスクリスト
4. `### Plan` 末尾の `#### 追加依頼 {n}`（追加修正時のみ存在）— その「前提」行に従う。既存 PR で実装済みの部分は実装しない
5. `## team-review`（差し戻し時のみ存在）— 最新回の critical / major 指摘。**これの修正を最優先する**
6. `## Meta` の `branch:` / `base:` — 作業ブランチの有無

`### Brief` / `### Design` / `### Plan` が無く `### option {k}` だけがある場合は、候補が未採用なので中止して報告する（採用は呼び出し元が行う）。

`## Resume brief`（orchestrator が置く 3 行）があれば、全文より先にそれを読む。

読み方・作業ディレクトリの規律:

- **ファイルは `grep -n` で位置を特定し、必要な範囲だけ読む。** `cat` / `sed` でファイル全体を文脈に流し込まない（`cat` をコマンド引数に使うのは許容）
- **コマンドは指定の作業ディレクトリから実行する。** 間違ったディレクトリで失敗しても `cd <dir> &&` を前置きして再実行せず、`git -C {repo}` か `cd {repo}` を 1 回行ってから続ける
- **文脈予算:** フェーズ実行は実行環境の既定窓に収める（窓を広げる指定をしない）。読む量が窓を超えそうなとき（目安 20 ファイル超 / 10 万トークン超）はモジュール単位に分割して読む

### 最初に 1 回だけ回すもの

```bash
~/.claude/scripts/preflight.sh "$PWD"
```

`tsc` / `vitest` / `node_modules` / `.env*` の有無を 1 回で出す。`command -v tsc` や `ls node_modules/.bin/vitest` を個別に叩き直さない（足りない物は最初に分かる）。結果は今回の回の `#### assumptions (inferred)` に残す。

## ブランチ

| `## Meta` の `branch:` | 動作 |
|---|---|
| あり（差し戻し・追加修正） | そのブランチに切り替えて使う。`base:` は既存の値を残す |
| なし | 現在のブランチを base として `git checkout -b feature/{LINEAR_ID を小文字}-{短い名前}` で作成する（LINEAR_ID が無い／`NOLINEAR` なら `feature/{短い名前}`） |

- ブランチ名: 短い名前は英小文字とハイフン（例: `feature/nsketch-1983-deploy-issue-linking`）。Linear はブランチ名の ID でも PR を issue に紐づける。既存の `branch:` は名前が規則と違っても変えない

- **main / master / release / staging 上では作業しない。** そこにいたら必ず feature ブランチを切る
- 切り替え前後で作業ツリーにスコープ外の未コミット変更があっても触らない（stash・破棄・巻き込みをしない）

## IMPLEMENTATION

テストを先に書く（TDD）。tier によって体制を切り替える。

| tier | 体制 |
|---|---|
| XS | 自分で実装する |
| S | 自分で実装する |
| M | 自分で実装する。サブエージェントが使えれば、独立したモジュールを 1〜2 個並列に任せて統合してもよい |
| L | モジュール単位で分割し、サブエージェントが使えれば各モジュールを割り当てる（実装・テストまで担当モジュール内で完結）。依存の調整と統合は自分が行う。使えなければ自分で順に実装する |
| XL | L と同じ。移行を伴うなら Design の位相（フェーズ境界）ごとに区切って実装し、位相の最後でテストを通す |

実装中の原則:

- Plan の順序と Design の方針に従う。方針を変える必要が出たら、変えた理由を `#### implementation summary` に書く
- 差し戻し時は critical / major の修正を先に済ませ、前回の指摘ごとに対応内容を `#### implementation summary` に書く
- TASK_FILE のスコープ外のファイルは変更しない

### エスカレーション

実装中に次のいずれかに当たったら tier を引き上げる必要がある。

- 変更ファイル数が tier の上限（XS: 1、S: 3、M: 10、L: 20、XL: 上限なし）を超える
- 未解決の設計上の質問が積み上がる
- 新規依存（ライブラリ・サービス）の追加が必要になる
- Hard Trigger（DB スキーマ変更・認証認可・決済・公開 API の変更）に触れた

該当したら**実装を中断**し、今回の `### round {m}` に `#### ESCALATION` を書き、最終メッセージの `escalation:` に新しい tier と理由を書く。それまでの変更は作業ブランチに残したままにする。tier の更新と計画のやり直しは呼び出し元が行う。

### 完了条件

Plan のタスクがすべて完了し、テストがすべて通過したら書き込みへ進む。**変更はコミットしない。**

書き込みの前に、作業ツリーが片付いていることを確かめる。

```bash
git status --short   # 意図した変更だけか。`.tmp-*` や一時 config が残っていないか
```

- 一時ファイル（検証用の config・スクリプト・スクリーンショット）は**リポジトリ内に作らない**。作る必要があるときは `/tmp/$(basename "$PWD").$$/` に置き、`trap 'rm -rf ...' EXIT` で消す
- **自分で立てた dev サーバとブラウザは、このフェーズの終わりに落とす（[MUST]）**。`pnpm dev` / `next dev` / `vite` は背景で走らせても、確認が終わったらポートと PID を控えて停止する（`ss -ltnp | grep -E 'next|vite'`）。`agent-browser` は `agent-browser close`。落とし忘れると 1 日残ってメモリを食い続ける（2026-12-23 は孤児の headless Chrome 23 本と `next dev` 8 本で RSS 18GB）。**生かしたまま報告しない**
- 消し損ねたときは `rm -f`（`rm` は既に無いと exit 1 になる。同じパスを何度も消しに行かない）
- `node_modules/.bin` や `tsc` の有無は冒頭の `preflight.sh` で見ているので、`command -v` / `ls node_modules/.bin` を何度も叩き直さない

## 書き込み

**[MUST]** `## team-implement` の末尾に今回の回を追記し、`## Meta` の `branch:` に作業ブランチ、`base:` に分岐元を記入する（差し戻し・追加修正では既存の `base:` をそのまま残す）。

```markdown
### round {m}
AI: {label}（{YYYY-MM-DD HH:MM}）

#### implementation summary
- 実装したモジュール・ファイル一覧
- 主要な実装判断とその理由
- （差し戻し時）前回の critical / major 指摘への対応

#### 変更ファイル
- path/to/file — 変更内容の概要

#### テスト
- テストファイルの場所
- 実行コマンドと結果（通過数・失敗数）

#### 残課題・注意点
- レビュアーへの申し送り事項

#### assumptions (inferred)
（質問できずに推定した前提があるときだけ）

#### ESCALATION
（中断した場合のみ）{新しい tier}: {理由}
```

Linear 連携ツールがあれば、LINEAR_ID に実装完了コメント（実装サマリー・変更ファイル数・テスト結果・ブランチ名）を投稿する。

## 最終メッセージ

最後に必ず次の形で終える（TASK_FILE に書けなかった環境では、呼び出し元がこの内容を代筆する）。

```markdown
### RESULT
- phase: team-implement
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## team-implement` > `### round {m}`
- linear: posted | not posted (reason)
- branch: {branch}
- base: {base}
- escalation: none | {新しい tier}: {理由}

### SECTION
{the section verbatim from its heading (### …); include it even when written: no}
```
