---
name: startproject
description: Planning phase for a task file — read the codebase, clarify requirements, research and design, then write Brief / Design / Plan into the startproject section of TASK_FILE (or append a labeled candidate plan). Use when asked to plan, kick off, or design a task that has (or needs) a TASK_FILE.
metadata:
  phase: startproject
  writes: "## startproject"
---

# startproject

計画フェーズ（PHASE 1〜3）を担当する。成果物は TASK_FILE の `## startproject` に**自分で書き込む**。
このフェーズでは作業ツリーのファイルを TASK_FILE 以外変更しない（コードは書かない）。コードベースを読む・git 履歴を見る・テスト構造を確認するのは自分で行う。

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={実行者名}]"
```

| 引数 | 説明 |
|---|---|
| `--task-file` | **必須**。存在しなければ「TASK_FILE の新規作成」のテンプレートから作る |
| `--tier` | 省略時は `## Meta` の `tier:`、それも無ければ S |
| `--linear-id` | 省略時は `## Meta` の `linear_id:`。無い／`NOLINEAR` なら Linear には投稿しない |
| `--label` | 実行者名（例 `{ai}/{model}`）。あれば書いた見出しの直下に `AI: {label}（{日時}）` を書く。**モードは変えない**（候補にするかどうかは `--candidate`） |
| `--candidate` | 候補モード。`### option {k}` を追記する（オーケストレータのフェーズ指定モード用）。無ければ上書きモード |

### tier の意味

| tier | 目安 |
|---|---|
| XS | 1 ファイル・ロジック変更なし・リスクなし（外部リサーチ不要） |
| S | 1〜3 ファイル・単一パターン・リスク低（外部リサーチ不要） |
| M | 4〜10 ファイル・複数パターン・リスク中（外部リサーチは必要なら） |
| L | 11〜20 ファイル・アーキテクチャ変更・リスク高（外部リサーチ必須） |
| XL | 21 ファイル以上／複数リポジトリ／段階移行。複数システム・移行を伴い、リスクは高 + 不可逆（本番・データ・認証基盤。外部リサーチ必須） |

Hard Trigger（DB スキーマ変更・認証認可・決済・公開 API の変更・新規コア依存の追加）に当たれば L 以上（最低でも L）。
コードベースを読んで tier が指定より上だと分かったら、Brief にその根拠を書く（`## Meta` の `tier:` は書き換えない。判断は呼び出し元が行う）。

## 書き込み規約

- 書くのは `## startproject` の中だけ。**`## Meta` の `status:` は絶対に書かない**。`branch:` / `base:` にも触らない。`## startproject` の外には何も追記しない
- `##` 見出しを増やさない（かんばんが `##` 見出しで列を判定する。`###` 以下は自由）
- 見出しに実行者名や日時を入れない（`### option {k}` のまま）。実行者は見出しの**すぐ下の行**（空行を挟まない）に `AI: {label}（{YYYY-MM-DD HH:MM}）` と書く。`--label` が無ければこの行は書かない（自分の名前を推定して書かない）
- 節の中に「どの経路で・どのツールから実行されたか」の説明は書かない（実行者は `AI:` の行だけで示す）
- 日時は `date '+%Y-%m-%d %H:%M'` の形式。呼び出し元がプロンプトで日時を渡していればその値を使い、無ければ `date` で取る（推定でつくらない）

| モード | 書き方 |
|---|---|
| 候補モード（`--candidate` あり） | `## startproject` の**末尾**に `### option {k}` を追記し、直下に `AI: {label}（{YYYY-MM-DD HH:MM}）`（`--label` があるときだけ）、その下に `#### Brief` / `#### Design` / `#### Plan`。k は既存の `### option {k}` の最大 + 1（初回は 1）。既存の `### Brief` / `### Design` / `### Plan` と他の `### option` には触らない（採用・昇格と `adopted:` の行は呼び出し元が書く） |
| 上書きモード（`--candidate` なし） | `### Brief` / `### Design` / `### Plan` を書く（既にあれば上書き）。`--label` があれば `## startproject` の見出し直下に `AI: {label}（{YYYY-MM-DD HH:MM}）` を 1 行書く。既存の `### option {k}` は残す |

候補モードの形:

```markdown
### option {k}
AI: {label}（{YYYY-MM-DD HH:MM}）

#### Brief
…

#### Design
…

#### Plan
…
```

### TASK_FILE の新規作成

`--task-file` のパスにファイルが無いときだけ、次のテンプレートで作成してから自分の節を書く（`status: planning` を書くのはこの作成時だけ）。

```markdown
# Task: {LINEAR_ID} — {task description}

## Meta
- linear_id: {LINEAR_ID または NOLINEAR}
- tier: {tier}
- created: {YYYY-MM-DD HH:MM}
- status: planning
- branch:
- base:

## startproject
## team-implement
## team-review
## deploy
```

### 再実行時の上書き（上書きモードのみ）

以下のいずれかで再実行された場合は、既存の `### Brief` / `### Design` / `### Plan` を追記ではなく書き直す。

| 再実行の経路 | 見分け方 |
|---|---|
| エスカレーション後 | `## team-implement` の最新回に `#### ESCALATION` がある |
| 追加修正の再設計 | task description に `（再設計: 追加依頼 {n}: …）` が含まれる |

再設計で再実行された場合:

- 書き直す前に既存の `## startproject`、`### Plan` 末尾の `#### 追加依頼 {n}`、`## team-implement` / `## team-review` / `## deploy` を読み、**既存 PR で実装済みの部分**と**追加依頼の内容**を把握する
- Plan では実装済みの項目にその旨を書き、追加依頼を含む再設計分が実装対象だと分かるようにする
- `#### 追加依頼 {n}` は自分では書かない（上書きで消えてよい。呼び出し元が `### Plan` 末尾に再掲する）
- `## Meta` の `branch:` / `base:` と `## team-implement` 以降の節には触らない

## 対話と外部ツール

- ユーザーに質問できる環境なら質問してよい。できない（非対話実行・応答が返らない）なら止まらず妥当な推定で続行し、置いた前提を Brief の `**前提（推定）**` 項目に残す
- サブエージェント・Web 検索・設計相談・Linear 連携は「使えるなら使う、無ければ自分で行い、その旨を Design に書く」
- **リサーチ（L / XL、条件付き M）は gemini が先**: `~/.claude/scripts/external-ask.sh --to agy -` に質問を投げて実装知見を取る（gemini は `agy`、Antigravity CLI。`$HOME/.claude/rules/tool-routing.md`「External Research」）。一発だけでセッションを作らない。往復は 1〜4 分。**インターネットの一次情報が要るときだけ**、自分で `firecrawl` MCP（pi なら web fetch）で出典を取って足す
- **設計相談**は `~/.agents/skills/external-review/SKILL.md` の手順で、Herdr に別ファミリのモデルを 1 つ立てて `ask` で聞く（連鎖は使わない。呼び出し方は `tool-routing.md`「external-review（独立レビュー）」）。manager が居る対話の文脈なら manager に `ask` してもよい
- 使ったモデルは `AI:` に書く（一次情報も取ったなら `AI: agy/<model> + claude/opus (firecrawl)` のように併記）。設計相談が失敗したら `設計相談不可: {理由}` と書き、別モデルに切り替えない
- Linear: 連携ツールがあれば LINEAR_ID に計画完了コメントを投稿し、無ければ投稿しない。Linear のステータスは変えない

## PHASE 1: UNDERSTAND

1. コードベースを読む（構造・既存パターン・関連コード・テスト構造・git 履歴。`git log --oneline -20` など読み取り系のみ）
2. 要件を確認する（目的・スコープ・技術要件・成功基準・最終形）。質問できなければ推定して続行する
3. プロジェクト概要書（Brief）を作る
   - `**Current State**` / `**Goal**` / `**Scope**` / `**Constraints**` / `**Success Criteria**`
   - 確認（または推定）で決まった要件は、理由も添えて Scope / Constraints に書く
   - 推定した前提があれば `**Assumptions (inferred)**` 項目にまとめる

読み方・作業ディレクトリの規律:

- **ファイルは `grep -n` で位置を特定し、必要な範囲だけ読む。** `cat` / `sed` でファイル全体を文脈に流し込まない（`cat` をコマンド引数に使うのは許容）
- **コマンドは指定の作業ディレクトリから実行する。** 間違ったディレクトリで失敗しても `cd <dir> &&` を前置きして再実行せず、`git -C {repo}` か `cd {repo}` を 1 回行ってから続ける
- **文脈予算:** フェーズ実行は実行環境の既定窓に収める（窓を広げる指定をしない）。読む量が窓を超えそうなとき（目安 20 ファイル超 / 10 万トークン超）はモジュール単位に分割して読む

## PHASE 2: RESEARCH & DESIGN

Design に書く内容: **採用した方針とその理由** / **検討して却下した案** / **主要な変更ファイル**。外部ファイルは作らない。全 tier で書く。

| tier | 進め方 |
|---|---|
| XS | リサーチはしない。PHASE 1 の理解から方針を 1 行で書く（S より短く） |
| S | リサーチはしない。PHASE 1 の理解から方針を 1〜2 行で書く |
| M | 設計相談（`external-review` の別ファミリ 1 セッション）が使えれば行い、結果を統合して書く。gemini（`external-ask.sh --to agy`）に実装知見を聞いてもよい。使えなければ自分で設計し「設計相談不可: {理由}」と書く |
| L | **gemini に先に聞く**（`external-ask.sh --to agy`）。インターネットの一次情報が要るときだけ、自分で `firecrawl` MCP（pi なら web fetch）で出典を取って足す。gemini が落ちたら自分の知識で設計し「外部リサーチ不可: {理由}」と書く |
| XL | L と同じ（gemini に先に聞き、要るなら一次情報を足す）。加えて Design に段階移行の位相（フェーズ境界）とロールバック手順を書く |

リサーチ結果と自分の理解が食い違ったら、**出典のある一次情報を優先**し、相違点と採用した方を Design に残す。

## PHASE 3: PLAN

1. 実装タスクリストを番号付きで作る（順序・依存・変更ファイル・テスト方針が分かる粒度）
2. **[MUST]** 「書き込み規約」に従って TASK_FILE に Brief / Design / Plan を書き込む
3. Linear 連携ツールがあれば、LINEAR_ID に計画完了コメント（Brief の要約・Plan の項目数・Gate 1 の結果）を投稿する。3 行以上になるなら文面は `~/.claude/scripts/draft.sh --kind=comment` に下書きさせる（投稿は自分）
4. 承認フロー（Gate 1）を自己判断する

### Gate 1（承認判断）

**自動承認（`gate1: auto-approved`）:** タスクの解釈が一意で、実装方針に選択肢がなく自明。

**Gate 1 発動:** 次のいずれかに当たる。

- タスクの解釈が複数考えられる
- 実装方針に大きなトレードオフがある（例: 既存コードの大幅変更 vs 新規作成）
- スコープが曖昧で確認が必要
- tier=L 以上 かつリスクが高い

| 環境 | 動作 |
|---|---|
| 質問できる（上書きモード） | 計画を英語で提示し、判断が必要な理由と選択肢を明示して承認を待つ。承認なら `gate1: approved`、修正が入れば計画を直して `gate1: revised` |
| 候補モード（`--candidate` あり）または非対話環境 | 待たない。Design に `**判断が必要な点**` として選択肢と推奨を書き、`gate1: needs-review` とする |

## 最終メッセージ

最後に必ず次の形で終える（TASK_FILE に書けなかった環境では、呼び出し元がこの内容を代筆する）。

```markdown
### RESULT
- phase: startproject
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## startproject` > `### option {k}` or `### Brief / ### Design / ### Plan`
- linear: posted | not posted (reason)
- gate1: auto-approved | approved | revised | needs-review

### SECTION
{the section verbatim from its heading (### …); include it even when written: no}
```
