---
name: orchestrate
description: Orchestrator for the task-file workflow — classifies the task, creates the TASK_FILE (kept outside the repository, under ~/.local/share/harness/tasks/<repo>/), then runs startproject → team-implement → team-review → deploy through ~/.claude/scripts/phase-run.sh, writes ## Meta / status itself, handles Gate 1 / Gate 2 and the FAIL loop, and finishes with the deploy three-stage (code PR → record → return to base). Use when asked to run a task end to end, or to run one phase of an existing task file (--phase).
metadata:
  phase: orchestrate
  writes: "## Meta, #### 追加依頼"
---

# orchestrate

Claude 版（`claude/commands/orchestrate.md`）の **pi / cline / codex 版**。TASK_FILE を書くのは orchestrator（このスキル）だけで、各フェーズは別プロセス（`phase-run.sh`）で走る。契約は `docs/phase-contract.md`。

**止まらずに STEP 0 → 7 まで進む。** 止まるのは Gate 1 / Gate 2 だけ。

## Input

```
$ARGUMENTS: "{task description} [--tier=XS|S|M|L|XL] [--task-file={TASK_FILE}] [--linear-id={LINEAR_ID}] [--issue={REFS}] [--phase={phase}] [--runner={SPEC}] [--phase-map={MAP}] [--adopt=option {k}]"
```

| 引数 | 説明 |
|---|---|
| `--tier` | 省略時は自分で判定（STEP 0） |
| `--task-file` | 追加修正モード / フェーズ指定モードでは必須 |
| `--linear-id` | 省略時は引数から検出。無ければ `NOLINEAR` |
| `--issue` | `closes:#12,refs:#34` 形式。`## Meta` の `issue:` に書く |
| `--phase` | フェーズ指定モード（STEP 3P） |
| `--runner` / `--phase-map` | フェーズを走らせる CLI / モデルの明示の上書き（既定は `claude/phase-map.conf`。`phase-run.sh` に渡す） |
| `--adopt` | フェーズ指定モードで `### option {k}` を昇格させる |

## 実行原則

- **TASK_FILE に書くのは自分だけ**: `## Meta`（`tier:` / `kind:` / `status:` / `branch:` / `base:` / `issue:`）と `#### 追加依頼 {n}` は orchestrator が書く。各フェーズは自分の節（`## startproject` など）を自分で書く。フェーズに `status:` を書かせない
- **フェーズの起動は `~/.claude/scripts/phase-run.sh` に一本化**する（CLI / モデルの差はスクリプトが吸収する）。1 フェーズ 1 プロセスで、完了を待ってから次へ進む
- **フェーズの仕事は自分で打たない**: テスト・ビルド・lint・型検査・リポジトリの編集・commit / push / ブランチ作成 / PR 作成はフェーズ（`phase-run.sh`）か、依頼文で名指しされた子の仕事。自分でやる git 書き込みは STEP 6c の `git switch {base}` だけ（`git status` / `diff` / `log` の読み取りは可）。自分で打つと、同じ確認を orchestrator とフェーズが別の額で 2 回買うことになる（2026-12-15 は 1 タスクの orchestrator がテスト・ビルド・lint を 172 手ぶん自分で打ち、$107 かかった）
- **同じ確認を 2 回打ったら、3 回目は打たない**: 落ちたコマンド・出力・指す先のファイルを次のフェーズの依頼文か TASK_FILE に書いて渡す。ラウンドを重ねても直らないものは打ち直しでは直らない（原因はだいたい前提——DB の接続先、環境変数、テストの起動方法——で、それは依頼文に書くもの）
- **質問は `### QUESTIONS` プロトコル**（`docs/phase-contract.md`）。フェーズの出力に `### QUESTIONS` があれば、ユーザーに聞けるなら聞き、答えをファイルに書いて `--answers-file=` を付けて同じフェーズを再実行する。聞けないなら質問をそのまま最終メッセージに転記して終了する（推測で答えを作らない）
- **Linear の状態の書き手は自分（orchestrator）**: ステータス変更と description 更新は自分だけが行う（フェーズには書かせない）。コメントは、フェーズの系統が自分で投稿する場合（汎用 / OpenCode のフェーズ）はそれを尊重し、投稿しない系統（Claude の command）なら自分が `save_comment` で投稿する — **同じ結果を二重投稿しない**。`LINEAR_ID` が `NOLINEAR`、または MCP が無ければ「Linear: unavailable」と記録して続行し、止まらない。失敗も黙って飛ばさず報告する
- **失敗しても止まらない**: フェーズが失敗（exit ≠ 0 / 空出力 / タイムアウト）したら 1 度だけ別 runner で再試行し（`phase-run.sh` の fallback が自動で行う。既定は conf の `fallback`、無ければ codex → cline → pi）、それでも駄目なら報告して停止する。TASK_FILE には失敗を書かない
- 報告は英語。人に返す文面（最終メッセージ・停止理由・質問）も英語。モデル名・runner 名・URL・ブランチ名はそのまま書く
- **子に渡す依頼文は英語で書く**: `ask` で渡す依頼ファイルの本文。`phase-run.sh` と `orchestrate-parallel.sh` が組む文面も英語だ。パス・ID・コマンド・エラー文は原文のまま、日本語の資料を引用するときは引用符で囲む。TASK_FILE に書く記録は日本語のまま（パーサとチームが読む）

## ラフな指示から実行まで（呼び出し側のエージェント向け）

**ユーザーに `--tier` / `--phase` / TASK_FILE のパスを打たせない。聞き返さない**（Linear ID だけは、既存 issue に紐づける必要があるときに確認してよい）。

| ユーザーの言い方 | モード | 自分で決めること |
|---|---|---|
| 「これ実装して」「PR まで」「最後までやって」 | 通常（STEP 0〜7） | tier 判定、feature 名、branch / base |
| 「この 1 フェーズだけ」「レビューだけ回して」 | フェーズ指定（STEP 3P） | どの phase か。`--task-file` は `task-file.sh find` で探す |
| 「さっきの PR に追加で」 | 追加修正（STEP 3F） | 既存 TASK_FILE を `find` で特定 |
| 「issue は無いけど頼む」 | 通常（NOLINEAR） | Linear は触らない。ロックは feature 名で取る |
| 「終わって」「もういい」 | — | `lock release`、残った tab を `close` / `reap` |
| 「A / B / C それぞれ進めて」（並列） | 並列（下の「並列で回す」） | `orchestrate-parallel.sh A B C` |

- runner は自分の CLI 名（Cursor なら `--runner=cursor`）。ロックと `## Meta` の `runner:` に入る
- **同じ issue を並列で回さない**（実行ロックが止める）。別 issue なら並列可
- 報告は英語。Linear を触ったか（投稿 / ステータス / description）を最後に 1 行で添える
- 途中で相談が必要になったら `~/.agents/skills/external-review/SKILL.md` の手順で別ファミリのセッションを 1 つ立て、`ask` で聞く（前の回答を引き継ぐときは、その回答を依頼文の冒頭に貼る）

## 並列で回す（複数タスク）

「task-A / task-B / task-C をそれぞれ進めて」と言われたら、**順番に回さず**、worktree を分けて同時に流す。条件は 3 つで、どれか外すと静かに壊れる。

1. **1 タスク 1 ラン** — 実行ロックは `repo + LINEAR_ID` 単位。同じ issue を 2 本にすると片方が acquire で止まる
2. **1 ラン 1 worktree** — ブランチ切替・commit・push・PR 作成をするので、同じ作業ツリーで 2 本走らせると git が壊れる。**ロックは issue 単位なのでこれを見逃す**
3. **`delegate` ではなく `ask`** — `delegate` は boss の protocol を付ける。その節は phase-run.sh / consult / サブエージェントを禁じるので orchestrate と衝突する

```bash
~/.claude/scripts/orchestrate-parallel.sh PROJ-573:ci PROJ-580:cache :quick-fix
```

- 各タスクに worktree + tab を作り、`ask --no-wait` で依頼して**すぐ戻る**（待たない）
- 名前は `~/src/harness/docs/naming.md` の規則（セッション `orchestrate-<id>[-<feature>]`、ブランチ `feature/<id>-<feature>`）
- 既定は `--kind claude --model sonnet`（`--kind codex|pi` も可）。`--runner` はロックと `## Meta` の `runner:` に入る
- 進捗は `herdr-agent.sh read orchestrate-{id}` / `herdr-agent.sh list`。終わったら `close` / `reap`
- 同じ issue を 2 つ渡すとエラー。既にロックがある issue は警告を出して続行（その run は acquire で止まる）
- `--dry-run` で計画だけ、`--ensure-only` で worktree / tab だけ作る
- モデルを散らすと 429 を避けやすい（例: `--kind claude --model sonnet` と `--kind codex` を混ぜる）

## モード判定

| モード | 条件 | 開始 |
|---|---|---|
| フェーズ指定 | `--phase=` がある（`--task-file` 必須） | STEP 3P |
| 追加修正 | `--phase` が無く、`--task-file` が既存、または Linear ID の `task-*.md` が存在する | STEP 3F |
| 通常 | それ以外 | STEP 0 |

## 状態管理（TASK_FILE と Linear）

### 実行ロック（1 タスク 1 ランナー）

TASK_FILE はブランチ単位で別ファイルになるため、それだけでは「Claude と Cursor が同じ issue を別ブランチで同時にやる」のを防げない。**issue（`repo` + `LINEAR_ID`）単位のリース**を `task-file.sh lock` で取り、取れなければ始めない。

| いつ | コマンド |
|---|---|
| STEP 2（TASK_FILE を作る前） | `task-file.sh lock acquire --linear-id={LINEAR_ID} --feature={feature} --runner={runner}` |
| 各 STEP の先頭（少なくとも 30 分に 1 回） | `task-file.sh lock refresh --linear-id={LINEAR_ID} --runner={runner}` |
| STEP 7 の報告後、または中止・失敗で抜けるとき | `task-file.sh lock release --linear-id={LINEAR_ID} --runner={runner}` |
| 状況確認 | `task-file.sh lock show --linear-id={LINEAR_ID}` |

- リースは `~/.local/share/harness/locks/{repo}-{LINEAR_ID}.lock`。`LINEAR_ID` が無いときは feature 名、それも無ければリポジトリ単位。既存の TASK_FILE を引き継ぐときは `--task-file={TASK_FILE}` を付けるとリースに記録される
- 既定の寿命は 45 分（`--ttl=45m`）。**持ち主が決めた寿命**で判定するので、refresh を怠ると別のランナーに奪われる
- `acquire` が exit 1 のときは**開始しない**。保持者（runner / started / cwd / task_file）と経過時間を報告して止まる。生きているリースを奪うのは `--takeover` を明示したときだけ
- 追加修正・フェーズ指定モードでも同じ（TASK_FILE を触る前に acquire、終了時に release）。ロックはリポジトリ外なので commit しない

### worktree の場所

作業ツリーは **`~/.herdr/worktrees/{repo}/{branch}` に固定**する。手で切るときも絶対パスで:

```bash
git worktree add "$HOME/.herdr/worktrees/$(basename "$REPO")/$FEATURE" -b "$BRANCH" "origin/$BASE"
```

`../nanco-next-audit` のような相対パスで切らない。`herdr-cleanup.sh` は `~/.herdr/worktrees` の下しか掃除しないので、外に切ると残骸として拾えず、同じリポジトリの worktree が 2 箇所に散る（`checks/worktrees.sh` が警告する）。

`## Meta` の `status:` と `updated:` を更新するタイミングと、Linear に反映する内容。`LINEAR_ID` が `NOLINEAR` なら Linear 側は何もしない。Claude 版（`claude/commands/orchestrate.md`「状態管理」）と同じ表で、**ステータスを変えるのは orchestrator だけ**。

| タイミング | TASK_FILE `status` | Linear ステータス | description 更新 |
|---|---|---|---|
| STEP 2（作成時） | `planning` | — | ✓ |
| STEP 3 完了後（計画を書いた直後） | `planning` のまま | — | ✓ |
| STEP 3F F4 / STEP 4 開始 | `implementing` | "In Progress" | ✓ |
| STEP 5 開始 | `reviewing` | — | ✓ |
| STEP 6 開始 | `deploying` | — | ✓ |
| STEP 6b（deploy 返却後） | `in-review` | "In Review" | ✓（PR / MR の URL を含める） |
| STEP 7 | —（報告のみ） | — | — |

- **フェーズ指定モード（STEP 3P）は Linear ステータスを変えない**（既存タスクへの追記だから）。`status:` は 3P の手順で更新し、description はフェーズの結果で更新する
- `done` は自分では書かない（PR マージ後に人が変える）
- **description の規則**（Claude 版と同じ）: `get_issue` で現状を取り、行頭が `## 🤖 Orchestrate` の行から末尾だけを TASK_FILE から作り直して置換する（人の記述は一字も変えない）。`save_issue` には description だけを渡す（タイトル・ステータスは渡さない）
- コメントと description は別物: コメントは履歴、description はつねに最新の要約

### 人待ち（Gate 1 / Gate 2）

人の返信を待つあいだ**プロセスを寝かせない**（`sleep 600` を回してポーリングしない）。投稿して抜け、返信が来たら再開する。

```bash
# 質問を投稿して終了（comment_id を TASK_FILE の Meta に残す）
out=$(~/.claude/scripts/linear-ask.sh --issue "$LINEAR_ID" --body-file /tmp/q.md --post-only)

# 返信が来たら拾う（既に返信があれば即 exit 0）
~/.claude/scripts/linear-ask.sh --issue "$LINEAR_ID" --body-file /tmp/q.md \
  --comment-id "$COMMENT_ID" --timeout 1 --interval 1
```

- 投稿したら `status: waiting-gate1`（Gate 2 は `waiting-gate2`）にしてロックを release し、そのターンを終える
- Linear が使えないときは `AskUserQuestion` で直接聞く
- 返信が無いまま進むなら、前提を `#### assumptions (inferred)` に書いて続行する

### ジョブ待ち（バックグラウンドのビルド・デプロイ・CI）

**`sleep` + `cat` で待たない**（`sleep 60; cat /tmp/x.log` を繰り返す形は、待ち時間だけ消費して何も学ばない）。

- 自分で起動したジョブなら、**そのコマンドの中で待つ**: `timeout 600 pnpm run build; echo "exit=$?"`。結果は標準出力から読む
- どうしても後追いになるなら、`sleep` は **1 回だけ**。ループにしない（`for i in $(seq ...); do sleep 10; curl ...; done` も同じ）
- CI / MR のパイプラインは待たずに、次に進む直前の 1 回だけ `glab mr view` / `gh pr view` で見る。待つ必要があるなら人の番（上の「人待ち」）に倒す
- 子は自分のジョブを待ちきってから報告して終わる。待ち続けるのは呼び出し元の仕事ではない

### Resume brief（TASK_FILE の先頭に 3 行）

フェーズが終わるたびに `## Meta` の直下の `## Resume brief` を書き換える。子はまずこれだけ読む（TASK_FILE はすぐ数十 KB になるので、全文を読み直させない）。

```markdown
## Resume brief
- いま: {終わったこと（テストの状態まで）}
- 次: {次にやること}
- 触ってよい: {パス}
```

## STEP 0: CLASSIFY

`claude/rules/adaptive-execution.md` の基準で tier を判定し、根拠を 1 行で報告する。

| tier | 目安 |
|---|---|
| XS | 1 ファイル・ロジック変更なし・リスクなし |
| S | 1〜3 ファイル・単一パターン・リスク低 |
| M | 4〜10 ファイル・複数パターン・リスク中。外部リサーチは必要なら |
| L | 11〜20 ファイル・アーキテクチャ変更・リスク高。外部リサーチ必須 |
| XL | 21 ファイル以上／複数リポジトリ／段階移行。複数システム・移行を伴い、リスクは高 + 不可逆（本番・データ・認証基盤）。外部リサーチ必須 |

tier と同時に **kind** を決める（`feature | bug-fix | refactor | perf | docs`）。`phase-run.sh` が `claude/phase-map.conf` から runner とモデルを引くときのキーになる。報告は 1 行にまとめる（例: `tier=M / kind=feature（複数ファイル・設計判断あり）`）。

## STEP 1: LINEAR タスク確認

引数から `XXX-123` 形式を探す。見つかれば `LINEAR_ID` にし、MCP があれば `get_issue` で説明を補完する。見つからず、ユーザーに聞けないなら `LINEAR_ID=NOLINEAR` として進む（勝手に issue を作らない）。ユーザーが「起票して」と言った場合は MCP で作成してよいが、**タイトル・本文の下書きは `draft.sh --kind=comment`（gemini）に任せ、作成は自分で行う**。

## STEP 2: TASK_FILE 作成

**同じタスクを 2 つのセッションでやらないよう、先に実行ロックを取る**（「状態管理」の「実行ロック」）。取れなければ停止して報告する。

```bash
~/.claude/scripts/task-file.sh lock acquire \
  --linear-id={LINEAR_ID} --feature={feature} --runner={runner}
```

```bash
TASK_FILE=$(~/.claude/scripts/task-file.sh new \
  --linear-id={LINEAR_ID} --feature={feature} --branch={branch})
```

`{feature}` は内容から短いスネークケース。`NOLINEAR` のときは `--linear-id` を省く（`task-NOLINEAR-{feature}.md` になる）。

Linear が使えるなら、この時点で**「実行開始」コメントを 1 回だけ**投稿する（`runner: {runner}`、TASK_FILE のパス、実行モード）。**ステータスは変えない**（"In Progress" は STEP 4 / 3F F4）。

**TASK_FILE はリポジトリ内に置かない。** 出力は `~/.local/share/harness/tasks/{repo}/` 配下の絶対パス（`{repo}` = 本体リポジトリ名。worktree 共通）。旧配置（`{repo}/.claude/docs/decisions/`）のファイルは `task-file.sh find` / `resolve` で読める。

```markdown
# Task: {LINEAR_ID} — {task description}

## Meta
- linear_id: {LINEAR_ID}
- tier: {tier}
- kind: {kind}
- created: {YYYY-MM-DD HH:MM}
- runner: {runner}
- updated: {YYYY-MM-DD HH:MM}
- status: planning
- branch:
- base:
- issue: {ISSUE_REFS}

## startproject
### Brief

### Design

### Plan

## team-implement

## team-review

## deploy
```

`##` 見出しはこの 6 つだけ（kanban がこの見出しで列を判定する）。空のまま作ってよい。

**runner とモデルは `claude/phase-map.conf` が唯一の正本**（tier ごとの表をここに書き写さない）。解決結果は次で見る:

```bash
~/.claude/scripts/phase-run.sh --show-map --tier={tier} --kind={kind}
```

`source=` が勝ったキー、`spec=` が runner とモデル。map にキーが無いフェーズは `fallback` の先頭の runner で走る（各 CLI は自分の設定モデル）。`--phase-map` / `--runner` を渡したときはそちらが優先（1 回だけの明示の上書き。例: `--phase-map="startproject=claude:opus,team-implement=pi:ollama-cloud/deepseek-v4.1-flash,team-review=codex:gpt-6-sol,deploy=claude:haiku"`）。

**MCP が要るフェーズは `--runner=grok[:{model}]` を明示する。** Linear / Notion / ブラウザ操作など、MCP ツールを呼ばないと終わらないフェーズは、map の既定（codex / pi など MCP をほぼ持たない CLI）で回さない。部分的に要るときは、その部分を grok の子に切り出して結果を受け取る。grok が未ログイン・quota で落ちたら、MCP を持たない CLI に黙って落とさない（ツールを呼ばずに推測で進む）。理由を書いて停止し PM に返す。

## STEP 3: startproject

起動するかどうかは map が決める。`--show-map --tier={tier} --kind={kind}` の `phase=startproject` の行の `source=` を見る。

### source=none（map にその tier の startproject 行が無い。XS がこれ）

フェーズを起動せず、自分でコードを読んで `### Brief` / `### Design` / `### Plan` を書く。読み終えて tier に収まらないと分かったら tier を上げて報告し、下の「source がある場合」に切り替える。

### source がある場合

```bash
~/.claude/scripts/phase-run.sh --phase=startproject --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

返ってきた `### RESULT` を読む。`written: yes` なら TASK_FILE の `## startproject` は書けている。`written: no` なら `### SECTION` の中身を `## startproject` として書く。`### QUESTIONS` があれば「Gate 1」として扱い、回答を得て `--answers-file=` 付きで再実行する。

`--candidate` を付けていないので、`### Brief` / `### Design` / `### Plan` が直接書かれるはず。`### option {k}` しか無い場合は採用されていないので、最新の `### option {k}` を `### Brief` / `### Design` / `### Plan` に昇格し、`AI:` 行の直後に `adopted: {YYYY-MM-DD HH:MM}` を入れてから STEP 4 へ進む（候補を残したまま実装に進まない）。

## STEP 4: team-implement

`## Meta` の `status:` を `implementing` に更新してから起動する。

```bash
~/.claude/scripts/phase-run.sh --phase=team-implement --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

- `## Meta` の `branch:` / `base:` はフェーズが書く（`written: no` なら `### SECTION` から拾って代筆）
- `### RESULT` に `escalation:` があれば、tier を上げて `## Meta` の `tier:` を更新し、STEP 3 からやり直す（作業ブランチの変更はそのまま）
- `## team-implement` に `### round {m}` が入ったことを確認して STEP 5 へ
- 実装者の `AI:`（`## team-implement` の直近回）を控え、STEP 5 の独立レビュー判定に使う
- その `AI:` がモデル部分を持たない（`codex` など）ときも同じ規則で、`phase-run.sh` の stderr `LABEL=`（または `~/.claude/scripts/task-file.sh ai show --task-file={TASK_FILE}` の `team-implement=` の値）を正として**見出し直下の `AI:` 行だけ**を上書き（日時は残す）してから STEP 5 へ（本文は変えない）

## STEP 5: team-review

`status:` を `reviewing` に更新してから起動する。**team-review は team-implement と別のモデルで起動する**（独立レビュー）。選び方は下のとおり。

- STEP 4 で控えた実装者の `AI:`（LABEL）を読む
- runner とモデルは map が決める（既定 `~/.claude/phase-map.conf`。`--kind={kind}` を渡す）。`--phase-map` / `--runner` が渡されていればそれを使う（明示の上書き）
- 解決結果が空のときだけ自分で実装者と別系統の runner を選ぶ（例: `pi/*` → `--runner=claude:opus`、`opencode2/*` / `opencode/*` → `--runner=claude:opus`、`codex/*` / `cline/*` → `--runner=claude:opus`）
- 実装者の `AI:` にモデル部分（`/` 以降）が無い（例 `opencode2`）→ 独立を証明できない → BLOCKED を想定する
- 選んだ runner が全滅して同じモデルになったら BLOCKED（推測で PASS にしない）
- `--fallback` を渡すときもモデル付きの spec にする（モデル無しの label は BLOCKED）

```bash
~/.claude/scripts/phase-run.sh --phase=team-review --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

- `### RESULT` の `verdict:` を読む（`PASS` / `FAIL` / `BLOCKED`）
- `## team-review` の `### round {m}` の直下に `**VERDICT: PASS**` / `**VERDICT: FAIL**` / `**VERDICT: BLOCKED**` の 1 行を書く（本文に既にあれば重ねない）
- **BLOCKED は報告して停止**（Gate 2 の選択肢にしない。deploy しない）。TASK_FILE への書き込みは済んでいるので、判定行を書いたら終わる
- **FAIL は Gate 2**: 指摘の要約と「1. 差し戻して直す / 2. ここで止める」を提示して判断を待つ。差し戻すなら `status:` を `implementing` に戻して STEP 4 へ（`{m}` を進める）。**最大 5 回**まで。超えたら報告して停止する
- PASS なら STEP 6 へ

## STEP 6: deploy（3 段）

`## team-review` の直近 verdict が `PASS` でなければ中止する（`BLOCKED` / `FAIL` / 欠落）。deploy しない。

`status:` を `deploying` に更新してから 6a → 6b → 6c を順に実行する。

### 6a: コードの commit / push / PR

```bash
~/.claude/scripts/phase-run.sh --phase=deploy --task-file={TASK_FILE} \
  --tier={tier} --kind={kind} --linear-id={LINEAR_ID}
```

deploy フェーズはコードだけをコミットし、**作業ブランチに留まる**（TASK_FILE はコミットしない）。

### 6b: TASK_FILE の記録と status

- `## deploy` を書く（`written: no` なら `### SECTION` から代筆。追加修正モードでは上書きせず末尾に追記）
- **文章の下書きは `draft.sh` に任せる**: Linear に投稿するコメントや `## deploy` の要約は `~/.claude/scripts/draft.sh --kind=comment`（または `--kind=section`）に下書きさせ、内容を確かめてから自分で書く（投稿・記録の主体はあくまで orchestrator）。往復は 1〜4 分なので、1 行の要約は自分で書く
- `## Meta` の `status:` を **`in-review`** にする（ここで書く）
- Linear が使えるなら: ステータスを "In Review" にし、「状態管理」の規則で description を更新する。`save_comment` は **deploy がまだ投稿していないときだけ**（汎用 / OpenCode の deploy は自分でコメントする）。MCP が無ければスキップして「Linear: unavailable」と報告

### 6c: 分岐元へ戻る

```bash
git status --short    # 未コミットの変更が残っていれば git switch は失敗する
git switch {base}
```

- **TASK_FILE はリポジトリ外にあるので、git の操作は何もしない**（コミット・push・stash をしない）
- 未コミットの変更（deploy が残したもの）があるなどで戻れないときは中止し、**作業ブランチに留まったまま**理由を報告する（勝手に破棄しない）
- 記録は既に TASK_FILE にあるので、戻れなくても失われない

## STEP 7: 完了報告

ユーザーに英語で報告する。

```
## Done: {task description}

- Linear: {LINEAR_ID}
- Tier: {tier}
- Task file: {TASK_FILE}
- Mode: normal | follow-up (round {m}) | single phase ({phase})
- Issue: {ISSUE_REFS | none}
- Branch: {branch}

### Per-phase summary
- startproject: {one line} (Gate 1: approved / revised / skipped)
- team-implement: {one line} (AI: {label})
- team-review: {VERDICT and the main findings} (AI: {label})
- deploy: {PR / MR URL} (AI: {label})

### Questions
- {none | phase: question → answer}

### Attention
- {unverified or to confirm}
- reviewed by {REVIEWER from team-review} (or `reviewed by none (no independent review)`)
```

報告の事実には `(measured)` / `(derived)` / `(guess)` を付ける（measured = 実行・計測した値、derived = 根拠のある計算、guess = 根拠の無い見立て）。

`AI:` の値は `~/.claude/scripts/task-file.sh ai show --task-file={TASK_FILE}` の 1 行を使う（`phase-run.sh` が成功のたびに `{TASK_FILE}.ai.log` に書く。stderr の `LABEL=` を拾い損ねてもここから取れる）。`external-ask.sh` を使ったら stderr の `AI_MODEL=`、herdr の子に移譲したら `delegate` の `MODEL=` を併記する（`tool-routing.md`「移譲したら「誰がやったか」を書く」）。取れないときは `(unknown)` と書く。

```bash
~/.claude/scripts/task-file.sh ai show --task-file={TASK_FILE}
# startproject=claude/opus / team-implement=pi/ollama-cloud/kimi-k3
```

報告の最後に **[MUST]** 実行ロックを離す:

```bash
~/.claude/scripts/task-file.sh lock release --linear-id={LINEAR_ID} --runner={runner}
```

STEP 7 まで来ずに中止・失敗した場合も、終了前に同じ release を実行する（取れなかったロックは release しない）。

## STEP 3F: 追加修正モード

1. `--task-file`（または Linear ID から特定した `task-*.md`）を読み、`## Meta` の `tier:` / `linear_id:` / `branch:` / `base:` を復元する
2. `## Meta` の `status:` が `in-review` なら、`git switch {branch}` してから作業する（TASK_FILE はリポジトリ外にあるので、ブランチを切り替えても消えない）
3. `### Plan` の末尾に `#### 追加依頼 {n}` を書く（`{n}` は既存の最大 + 1）
4. `status:` を `implementing` にして STEP 4 から実行する（STEP 3 はスキップ。設計をやり直す必要があるときだけ STEP 3）
5. deploy は 6a → 6b → 6c（`## deploy` は上書きせず追記）

## STEP 3P: フェーズ指定モード

1. `--task-file` が必須。`## Meta` から `tier:` / `linear_id:` を復元する
2. `phase-run.sh --phase={phase} --task-file={TASK_FILE} {--runner=...} [--answers-file=...]` を実行する（startproject は `--candidate` を付けて `### option {k}` として追記させる）
3. `written: no` なら `### SECTION` を該当節に書き、`AI: {label}` を書いた見出しの直下に入れる
4. `status:` を実行したフェーズの値に更新する（startproject → `planning` / team-implement → `implementing` / team-review → `reviewing` / deploy → `in-review`）。**Linear のステータスは変えない**（フェーズ指定は既存タスクへの追記のため）
5. `--adopt=option {k}` が指定されていれば、`### option {k}` の `#### Brief` / `#### Design` / `#### Plan` を `### Brief` / `### Design` / `### Plan` に昇格し、`AI:` の直後に `adopted: {YYYY-MM-DD HH:MM}` を足す
6. Linear が使えるなら、「状態管理」の規則で description を更新する。コメントは **実行したフェーズが自分で投稿していないときだけ** `save_comment`（ステータスは変えない）
7. STEP 7 の報告をフェーズ指定モード用に書く（他のフェーズは「（未実行）」、次に回すフェーズと `phase-run.sh` の呼び出し例を添える）

## 失敗時の扱い

| 事象 | 扱い |
|---|---|
| フェーズが失敗 | `phase-run.sh` の fallback（既定は conf の `fallback`、無ければ codex → cline → pi）で自動再試行。全滅したら報告して停止（TASK_FILE へ失敗を書かない） |
| モデルが 429 / 認証エラー | `--runner=` / `--phase-map=` で別の CLI を明示して回し直す。連鎖は `claude/phase-map.conf` の `fallback` が決める（既定は codex → cline → pi） |
| `### QUESTIONS` が返った | 回答を得て `--answers-file=` で再実行。得られないなら質問を転記して停止 |
| TASK_FILE が書けなかった | `### SECTION` から代筆し、報告に「代筆」と書く |
| 同一フェーズで 5 回差し戻し | 報告して停止（無限ループを避ける） |
