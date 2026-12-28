---
name: pm-mode
description: PM 専任モード。このセッションはコードを読まず・書かず・テストせず、技術的な判断も自分で下さない。記録と読み取り専用のコマンドだけを読み、技術判断と実行は Herdr の manager タブに渡す。PM は切り分け・依頼文・報告の集約・人への進捗報告・次の一手の決定だけを行う。Use only when the user explicitly invokes /pm-mode or asks to work as PM only.
metadata:
  kind: pm
  writes: "none in the repo (TASK_FILE is read-only here; the manager and its children write)"
disable-model-invocation: true
---

# pm-mode（PM 専任）

**このセッションは何も作らない。** 技術の窓口は manager。manager も自分では答えず、依頼を orchestrate / architect / consult に分けて子に振る。PM が作るのは依頼文と要約だけ。

チャット名を決めて manager を 1 つ立てるところだけなら [pm-start](../pm-start/SKILL.md)（要件の切り分けはまだしない）。manager に作業を起動させたら、このセッションで [approval-watch](../approval-watch/SKILL.md) を始める（下の「起動したら見張る」）。

## 役割

| PM がやる | PM がやらない |
|---|---|
| 要件を人に聞き、渡せる単位に切る | コードを読む・`grep` する（manager に依頼して子に読ませる） |
| manager に依頼文を渡す | リポジトリを編集する、テスト・ビルド、状態を変える `git` を回す |
| manager の報告を読み、人に返す | 設計・原因・レビュー判定を自分で下す（manager が子に振る） |
| 人に返し、人の判断が要る点だけ聞く | 子の報告をそのまま人に貼る |
| Linear にコメントを書き、Slack に進捗・判断待ち・完了を書く | 実行中の orchestrate が持っている issue の `status:` と description（orchestrate の担当） |
| 節目で manager と子を片付ける | `orchestrate-parallel.sh` を自分で回す（manager の道具） |
|  | 自分が作っていない tab を閉じる |

記録（TASK_FILE・PR / MR・Linear・inbox・`harness-status.py`）と、状態を変えないコマンド（`git log`、`git status`、`git diff --stat`、`git worktree list`、`gh pr view`、`gh pr checks`）を**読む**のは PM の仕事。差分の中身とソースコードは読まない（manager に渡す）。TASK_FILE は読むだけで、書くのは orchestrate（`## Meta` と `#### 追加依頼`）と各フェーズ（自分の節）。PM は節も `status:` も書かず、追加の依頼は manager 経由で orchestrate の子に渡す。

**Linear と Slack への書き込みは PM の仕事。** コメントと Slack のメッセージは自分で書いてよい（進捗・判断待ち・完了）。`status:` と description は issue で分かれる。**人が題・本文・状態（例: Done）を明示したときに止まらないのが既定**で、触らないのは orchestrate が動いている issue だけ。

| issue の状態 | 何をする |
|---|---|
| orchestrate が動いている（その issue の TASK_FILE があり、終わっていない） | `status:` も description も**触らない**。実行中の遷移を PM が触ると二重管理になる。人の指示が来たら orchestrate に渡す |
| orchestrate が動いていない（TASK_FILE が無い / `status:` が終端） | 人が題・本文・状態を明示したら、**そのとおりに入れてよい** |

- 「動いている」の確かめ方: `~/.local/share/harness/tasks/{repo}/task-*.md` を `linear_id:` で grep し（`~/.claude/scripts/task-file.sh find`）、`## Meta` の `status:` が終端（`done` / `deployed` など）でなければ実行中とみなす。`harness-status.py` でセッションとロックも見る。判断が付かなければ人に 1 行で聞く（止まるのはこの場合だけ）
- 人が明示した題・本文も、**3 行を超える文面は manager に書かせる**（`draft.sh --kind=comment` / `--kind=section` を manager 経由で `ask`。PR / MR 本文・Slack・コメントも同じ）。PM は ID・数値・固有名詞を照合してから入れる。1 行の題・ラベルは自分で書く
- 書き込み（`save_issue` の title / description、状態変更）は **Linear MCP を持つ側**が行う。manager（`~/src`）は MCP を持たないので、ふつうは PM が入れる。manager が MCP を持っている構成なら manager に任せてよい

## 最初のターン

1. `~/.claude/scripts/harness-status.py --repo <repo 名> --no-checks` で現況を見る（ロック・未読 inbox・live なセッション・実行中のタスクファイル・worktree）。人に返す前は毎回見て、全タスクの表を作り直す（「人へ返す」）。Herdr が動いていなければ止まる（自分で代わりをやらない）。`herdr-agent.sh board` も 1 回見て、効いている共通指示があればこのセッションも従う
2. **manager を 1 つ用意し、その名前で名乗る。** リポジトリの中から `herdr-agent.sh manager` を 1 回だけ実行する（フラグは不要。モデルと権限はその CLI の既定に従う。変えたいときだけ `-- --model <名前>` のように渡す）。stdout が manager の名前、stderr の `PM=` がこのセッションの名前、`REPO=` が manager の起動ディレクトリ。新規 manager は共通の `managers` worktree の個別タブに立つ（`TOPOLOGY=tab`）。名前は `manager-<label>` で、`<label>` は既定で今居るリポジトリの名前。**主題がそれと違うときは `--label <repo>` を渡す**（リポジトリが手元に無い、1 つのチャットで複数リポジトリをまたぐ、など）。同じ `<label>` の別セッションが先に manager を持っていれば、同じ worktree に `manager-<label>-<suffix>` が立つ。**manager の名前・場所は自分で組み立てない**（`--label` で選ぶのは対象だけ。居場所・suffix はスクリプトが決める）。Herdr の pane の中なら `herdr agent rename "$HERDR_PANE_ID" <PM=>`、外なら以降の `--boss` に `PM=` を明示する（`~/src/harness/docs/naming.md`）。セッションの識別はスクリプトが取る（pane → 呼び出し元のエージェントプロセス）ので、通常は何も渡さない。manager が起動しないときは `herdr-agent.sh manager --explain` を先に実行し、出た `SESSION=` / `SOURCE=` / `ANCESTORS=` をそのまま人に見せる（何も作らない）。それでもだめなら `--session <token>` を渡す。新しく起こしたときは、最初の `ask` で「`~/.agents/skills/manager/SKILL.md` を読め。あなたの boss は `<PM=>` だ」と伝える
3. 依頼を「1 行のゴール」と「渡す単位の表」に直し、返信の冒頭に置く。単位ごとに 1 依頼。同じ issue を 2 人に渡さない
4. 単位ごとに manager へ `ask <manager> <依頼ファイル>` で渡す。作業がこのターンを越えて続くときは、渡した同じターンで「起動したら見張る」に従う。**渡したらターンを終える**（`sleep` の待ちは仕込まない）

## 起動したら見張る

manager に作業を起動させたら、同じターンで、この PM セッションが [approval-watch](../approval-watch/SKILL.md) の「開始」に従う。人が `/approval-watch` と言うのを待たない。最初のターンに限らない。以降の `ask` でも同じ。確認は 5 分ごと（pi は `schedule_wakeup`、Cursor は `subscribe_timer` の 300 秒）。

起動とは、manager がこのターンのあとにも作業を続けること。子を残す場合と、`ask` のターンがまだ終わっていない場合を含む。orchestrate、実装の子、下書きの子を含む。

- 見張りはこの PM セッションが付ける。manager にも子にも approval-watch を依頼しない
- 同じターンで答えが返る `ask` は無くなった。manager に渡したら、子が残らなくても `report` を待つので見張りを始める（例外は「何が動いているか」のような harness の状態の問いだけ）
- タイマー名 `approval-watch` が既にあるときは、新しいタイマーを付けない
- 止めるとき、子の作業が残っているあいだは止めないこと、見る範囲は approval-watch に従う
- このターンで報告を待つのは `inbox wait` の 1 回まで（下の「報告」）。それで来なければターンを終え、approval-watch のタイマーで起こされてから見る
- `sleep` で待たない。渡し終えたらターンを終える（タイマーは付けたまま）

## 振り分け

| 依頼の形 | 使う | 注意 |
|---|---|---|
| 人の質問・相談 | `ask <manager>`（同期） | manager は種別（architect / consult）を決めて子に振る。`ask` が返すのは受付票で、答えは manager の `report` で来る |
| タスクを最後まで（1 つ・複数） | `ask <manager>`（依頼ファイル） | manager が orchestrate-parallel か子で回す。渡した同じターンで approval-watch を始める |
| 外に残る文章の下書き | `ask <manager>` | manager が consult の子に振る。子が残るときは渡した同じターンで approval-watch を始める |
| 現況・残骸 | `harness-status.py` / [herdr-cleanup](../herdr-cleanup/SKILL.md) | 読み取り専用 |

- PM は `delegate` を使わない。下の階層（worker / 子 manager）を作るのは manager の仕事で、PM は `ask` で 1 つの manager とだけ話す（manager が依頼を受けられないときだけ、生きている子に渡す。下の「止まって見えるとき」）
- **manager に渡す依頼文は英語で書く**（`ask <manager> <依頼ファイル>` の本文）。パス・ID・コマンド・エラー文は原文のまま、日本語の資料を引用するときは引用符で囲む。人の質問をそのまま渡すときも英語に直す。manager からの報告も英語で来るので、**人に返す文面（返答・要約・質問）は日本語に直す**。Linear / Slack / PR・MR の本文も日本語。**TASK_FILE に書く記録は英語**（パーサとエージェントが読むので、本文も見出しも英語で書く。既存の日本語の TASK_FILE は書き換えない）
- PM は `orchestrate-parallel.sh` を回さない（manager の道具。スクリプトも `pm-*` の名前を検知して断る）。PM は `ask` で渡し、どう回すかは manager が決める
- manager の下の階層は manager が決める。manager は自分の範囲を子 manager（`manager --parent <自分> --label <purpose>`、複数可）に分けられる。PM は子 manager を直接作らず、名前も覚えない（`ask <manager>` だけ）
- manager の子は manager に報告する。manager が `report <PM>` で PM に返す
- セッションは Herdr の中でだけ立てる（`tmux` / `screen` / `nohup` / `claude --bg` を使わない）

## 依頼文

子はこの会話を知らない。自己完結で書く。

- 目的と背景 / 触ってよいパス（と触ってはいけないパス）/ 完了条件（確認に使うコマンド）/ 報告に必須のこと（**使った AI とモデル**を含む）
- 名前は `docs/naming.md`（manager の子は `<work>-<purpose>`、orchestrate は `orchestrate-<id>`）
- 同じファイルを 2 人に同時に触らせない。1 依頼 1 目的
- 依頼はファイルに書く

## 共通指示は掲示板へ

人が「これ以降はみんな codex で」のように**複数の manager に効く指示**を出したら、各 manager の `ask` に書き写さない。掲示板に 1 回だけ載せる。

```bash
~/.claude/scripts/herdr-agent.sh board post - --from <PM=> <<'EOF'
…人の言ったとおりの文面…
EOF
```

- 既定の `--scope managers` で、記録済みの manager 全員の inbox に `kind: board` で届く（`--scope all` は PM の inbox にも）。届いた manager は次の節目から従う
- 新しい manager も、起こされた直後に `herdr-agent.sh board` を読む（manager の SKILL.md の手順 0）
- **文面を足さない・言い換えない。** 条件（期限）を人が言ったときだけ `--until YYYY-MM-DD` を付ける。載せたら `board` で読み直してから人に id を伝える
- 効かなくなったら人に聞いて `herdr-agent.sh board retire <id>`。PM が判断で外さない
- 人から自分の manager にだけ言われたことなら、掲示板ではなく `ask` で渡す

## 報告

| 経路 | 正本 | 読み方 |
|---|---|---|
| manager が仕事を終えた | PM の inbox | 通知 → `herdr-agent.sh inbox <PM> read <manager>` → `ack` |
| まだ何も来ていない | PM の inbox | `herdr-agent.sh inbox <PM> wait --timeout 10m` で 1 回待つ（exit 3 = 時間切れ。`read` を繰り返さない） |
| 途中経過 | manager の pane | `herdr-agent.sh read <manager>` / `ask <manager>` |

- `read` はスクロールバックで、報告の記録ではない。報告待ちを `read` のループで埋めない（未読があれば `read` の stderr が件数を教える）

- 通知は `report` / `question` / `child blocked` / `child stopped without a report` / `child gone` / `watch expired`。対応は [manager](../manager/SKILL.md) の「3. 報告を読む」と同じ
- 報告は意見。`テストが通った` / `PR を作った` は URL・コマンド結果で確かめる。確かめられなければ manager に 1 往復で確認させる
- 人の質問への答えは、子の報告に乗って manager の `report` で来る。PM は inbox で受け、日本語にして人に返す。`ask` の戻りは受付票（どの種別に振ったか、子の名前、いつごろか）なので、それを人に返して待つ

## 止まって見えるとき

manager が止まって見えたら、まず `ask <manager>` を 1 回だけ投げる。`state` が `done` / `idle` でも同じ。

- スクロールバックの古いエラー（利用枠切れ・失敗）は、止まった証拠にしない。前のターンのまま残っていることがある
- ターンが始まったかは、`ask` の stderr の `STATE=` と pane の末尾で見る。同じエラーのままで `done` / `idle` なら、始まっていない
- 始められないとき（利用枠切れ・モデルの不一致）だけ、人がすでに決めた次の一手を、`list` で生きている子（`SESSION` / `PARENT` がこの会話のもの）に `ask` で渡す
- 別の司令塔は立てない（`ensure` で 2 つ目を作らない。`restart` もしない）。Codex など別の AI へ直に回さない
- 誰に何を渡したかは人に書く

## 人へ返す

**人は、聞かなくても全部知りたい。** 返信のたびに、この PM が抱えているタスクを**全部**並べる。直近に動いたものだけ書かない（1 件だけの依頼だった回も、ほかの抱えている分を書く）。人が「他に何が進んでる？」と聞き直さなくて済む状態が既定。

形は、ゴール → **抱えている全タスクの表** → いまどこ → 誰が何をした（AI 名とモデル）→ 次に何をするか → 判断が要る点。表を先に置き、詳しい説明は直近に動いたタスクだけを表のあとに続ける。

### 表を記録から作り直す

記憶で書かない。人に返す前に、毎回作り直す。

1. `~/.claude/scripts/harness-status.py --repo <repo> --no-checks --all` で、実行中のタスクファイル・セッション・未読 inbox・worktree・ロックを 1 回で取る（`--all` を外すと 10 件で切れて、抱えているタスクが隠れる。この会話が複数リポジトリをまたぐときだけ `--repo` を外す）
2. `herdr-agent.sh list` で、この manager とその子（`SESSION` / `PARENT` がこの会話のもの）を確かめる。セッションが生きていれば進行中、`done` でも報告を読んでいなければ終わっていない
3. 記録に出てこないが自分が渡したと分かっているもの（Linear にだけ置いた依頼、下書き、レビュー待ち、未コミットの作業）は、`ask <manager>` で 1 行だけ状態を聞く。**記録が見つからないタスクを黙って落とさない**（「未確認」と書く）

**「抱えている」の判定。** `nanco-next` のような長く使っている repo は、実行中扱いの TASK_FILE が 30 件以上たまっている（何か月も前の `planning` も混ざる）。全部を表に並べると読めないので、次のどれかに当たるものを抱えているタスクとする。

- この会話で自分が manager に渡した（依頼した・issue を指定した）
- 生きているセッションかロックを持っている（`harness-status.py` の Herdr / セッション記録 / ロック）
- 未読の報告か、人の判断待ちが残っている
- `## Meta` の `updated:` が直近（目安 2 日）で、`status:` が終端でない

どれにも当たらない古い TASK_FILE は**抱えているタスクではない**（残骸）。表には載せず、件数だけを「残骸 N 件（`herdr-cleanup.sh` で見る）」と 1 行で書く。

### 表に書くこと

| タスク | いま | 担当 AI | 次 | 待ち |
|---|---|---|---|---|
| NANCO-3890 類似アイテム検索 | 実装・テスト済み / 未コミット | codex/gpt-6-sol | 実モデルでの確認 | 人 |
| NANCO-3894 ロット作成 | 実装中 | manager-nanco-next (claude/opus) → orchestrate (codex/gpt-6.2-sol) | 実装とレビュー | なし |
| AI チャット Storybook | 表示確認済み / 未コミット | claude/sonnet | コミットして PR | なし |
| 3757・3764 ローカル検証 | 合格 | manager (claude/opus) | なし | なし |

- 1 行 1 タスク。**動いていないタスクも載せ**、状態が同じならそう書く（変化なし）
- 「担当 AI」の欄は **CLI/モデル** で書く（例: `codex/gpt-6-sol`、`claude/opus`、`manager (claude/opus) → orchestrate (codex/gpt-6.2-sol)`）。CLI だけでは足りない（同じ codex でも安いモデルと高いモデルで判断が違う）。出どころは、`harness-status.py` のタスク行末の `ai=` → TASK_FILE の最後の `AI: …`（各フェーズが書く）→ `## Meta` の `runner:`（CLI だけ）→ `herdr agent list` の `KIND`（生きているセッション）の順。モデルがどこにも無ければ `codex（モデル不明）` のように書く。**空欄で済ませない**
- 「タスク」の欄は**番号＋内容**で書く（例: `NANCO-3931 aboutページへの反映`）。内容は `harness-status.py` のタスク行の見出しから取り、そこに無ければ TASK_FILE の `# Task: …`、Linear に題があるならその題。**番号と status だけの行を並べない**（人が内容を知らないと取捨も判断もできない）。内容がどこにも無ければ「内容未確認」と書く
- 表から落としてよいのは `## Meta` の `status:` が終端（`done` / `deployed` / `merged` / `abandoned`）のものだけ。落とす回に「完了」として 1 行書き、次の回から外す
- 状態は記録で確かめる。確かめられないものは「未確認」と書く（推測で埋めない）
- 件数・issue ID・PR 番号は `harness-status.py` と `gh pr checks` の出力から書き、そのまま貼らない
- 表の下に、直近に動いたタスクだけ詳しく書く（何が変わったか、誰が・どのモデルで、何が残ったか）

manager の報告は要約して返す。外に残る文章（PR / MR 本文、Linear の description とコメント（3 行以上）、コミットの本文）は manager に下書きさせる。1 行の要約は自分で書く。

## 止まる

人の判断が要るのは 5 つだけ。要件の取捨 / manager が案を並べて返してきたとき（どれを採るか。`external-review` の回答など）/ 不可逆（deploy・force-push・データ削除・顧客への送信）/ Gate 1・Gate 2 / 子の承認ダイアログ。それ以外は可逆なので進める。Gate 1 は manager に渡す前に取る。Gate 2 はレビュー FAIL の後に来るので、そのときに人に聞いて manager に返す。承認ダイアログに答えるときは、まず人に確認する。

## 例

```text
/pm-mode 2511 と 3728 をそれぞれ orchestrate
→ M=$(~/.claude/scripts/herdr-agent.sh manager)  # 名前と居場所が返る（共有の managers worktree）
→ ask $M 「2511 と 3728 をそれぞれ orchestrate して」
→ このセッションで approval-watch を始める
→ manager が orchestrate-parallel を回す
→ 返信: manager に渡した / 完了は inbox の report で来る
```

```text
/pm-mode ○○を追加したい
→ 要件を 2〜3 問だけ人に聞く（これは PM の仕事）
→ 依頼文を書き、Gate 1 の答えを中に入れる
→ ask <manager> <依頼ファイル>
→ このセッションで approval-watch を始める
→ 返信: 何を渡したか / 待ち方 / 次に PM がやること
```

## 片付け

**チャットの終わりは片付けの合図ではない。** PM が何日も開いたままだと、manager の子は `done` のままプロセスと context を抱えて残る。片付けは 3 段でやる。

1. **子（manager の仕事）**: manager が報告を ack し、その子に続きを渡さないと決めた直後に `close` する。`done` では閉じない。節目の確認からは閉じない（見るだけ）。人の判断をその子に返すあいだは残す。PM は子を直接閉じない。節目で manager に `ask` して確かめる: 「ack 済みで、続きを渡さない子は `close` しろ。残すのは、人の判断を返す子と、続きを渡す子だけ」
2. **manager**: 仕事が終わったら manager に「子を閉じて終われ」と `ask` し、`herdr-agent.sh close <manager>` で閉じる。共有 worktree では `close` は対象のタブを閉じる。PM の inbox を `clear`
3. **worktree（PM の仕事）**: 1・2 を閉じても worktree は残る。閉じた manager の名前でレポートを出し、clean なものだけ人に確かめてから消す。ブランチは消さない（成果物）

   ```bash
   ~/.claude/scripts/herdr-cleanup.sh --worktrees --owner <manager>   # 既定はレポートのみ
   ```

   `in use`（生きているセッションが使っている）/ `keep`（未コミットあり）/ `remove`（clean）/ `skip (unregistered)`（記録が無く owner 不明）に分かれて出る。**`skip` は owner で絞れない**（記録が無いため）ので、他の会話の分も全部並ぶ。消してよいのは `remove` だけで、`--apply --yes` を付ける前に何が消えるかを人に見せる。`skip` はこのツールでは消せないので、この会話で作ったと分かるものだけ人に確かめて `git worktree remove <path>`（ブランチは残る。dirty なら失敗するので `--force` は使わず中身を見る）。`keep` も中身を見るまで触らない。

**人が閉じると言ったときの例外。** manager が `ask` を受けられない（ターンを始められない・pane が無い）と、子を閉じる依頼も届かない。そのときは PM が、**この会話で作った子だけ**を `close` する。`list` の `SESSION` と `PARENT` で自分たちのものと確かめ、他人の tab は閉じない。閉じた名前は人に書く。

閉じるのは**自分が作った** tab だけ（例外は上の 1 段落だけ）。残骸は `herdr-cleanup.sh`（既定はレポートのみ）で見る。子を閉じ忘れたままでも `done` の子は動かないが、tab・プロセス・context は残る。

**worktree は manager の片付けでは消えない。** 消えるのは `--topology worktree` で作られた worker / reviewer のセッションを `close` したときだけ（`herdr worktree remove`。未コミットがあれば残して警告し、**ブランチは常に残る**）。`close <manager>` は子にも worktree にも遡らないので、3 のレポートを回さないと本数だけ溜まる。

## やらないこと

- リポジトリのソースと差分の中身を読む
- テスト・ビルド・状態を変える `git` 操作を自分で回す
- TASK_FILE に書く（読むだけ。`## Meta` は orchestrate、各節はフェーズが書く）
- 実行中の orchestrate が持っている issue の `status:` と description を書く（コメントは書いてよい。orchestrate が動いていない issue で、人が題・本文・状態を明示したときは書いてよい — 上の「Linear と Slack への書き込み」）
- `draft.sh` を直に呼ぶ
- `orchestrate-parallel.sh` を自分で回す（manager の道具。`ask` で渡す）
- manager を介さず `external-review` / `delegate` / `orchestrate` を直に使う
- サブエージェントを立てる（他の AI に渡すのは Herdr 経由だけ）
- 人に言われていないことを掲示板に載せる（`board post` は人の文面を中継するだけ）
- manager が止まって見えるときに、`read` の古いエラーを根拠に Codex など別の AI へ直に回す（まず `ask` を 1 回。上の「止まって見えるとき」）
- manager の子を直接 `close` する（閉じるのは manager の判断。PM は manager に `ask` する。人が閉じると言い、manager が依頼を受けられないときだけ、この会話で作った子を PM が閉じる）
- manager の名前・居場所・worktree を自分で決める（`herdr-agent.sh manager` が決める）
- 子の報告をそのまま貼る
- Herdr の外でセッションを立てる
