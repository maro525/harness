---
name: babysit
description: >-
  承認ダイアログと番号選択を15分ごとに確認する。manager が判断できるものは Herdr 経由で試し、できなければ人に一度だけ聞き、その回答を manager が実行する。manager が実行できなければこのセッションが実行する。PM が人にした質問に返事が無いとき、または人の判断待ちが無いときは確認を止める。manager の子の作業が残っているあいだは止めない。Use when the user says babysit, 承認ウォッチ, 15分ごとに確認, or asks to watch Herdr approval dialogs.
metadata:
  kind: pm
  writes: "none in the repo (asks the manager; may send one answered choice to a waiting pane)"
disable-model-invocation: true
---

# babysit

承認や選択のものがあるかどうか15分ごとに確認する。manager で判断できるものは、manager が Herdr 経由で試みる。できなければ人に質問し、その回答に従って manager が実行する。manager が実行できなければ、このセッションが実行する。

15分ごとの確認は、次のどれかで止めてよい。

1. PM が人にした質問に、次の確認まで返事が無い。manager や子が人に聞いたものは、ここには入らない。
2. 人の判断待ちが無い。承認ダイアログも番号選択も、PM が人にした未回答の質問も無い。
3. ダイアログを処理し終えて、残りの判断待ちが無い。

manager が子にさせている作業が残っているときは、1 でも 2 でも 3 でもタイマーを止めない。人には書かず、次の確認でその作業を見続ける。質問は繰り返さない。

残りとは、この会話の manager か、その子が `working` か `blocked` であること。manager は `ask` の 1 ターンが終われば `idle` / `done` に戻る。manager が `idle` / `done` で子が全員 `done`、承認ダイアログも番号選択も無いときは残りではない。

見るのは、**この会話の manager とその子だけ**。この会話に名前が無い pane には触らない。

## 開始

1. 下の「1回の確認」をいま実行する。
2. ホストのタイマーを1本だけ付ける。同じ名前のタイマーが既にあれば付け直さない。
   - Cursor: `cursor-subscriptions` の `subscribe_timer`、`name` は `babysit`、`delaySeconds` は `900`
   - pi: `schedule_wakeup`、`delaySeconds` は `900`、`noop` は `true`
   - どちらも無いホスト: 自動の確認はしない。開始時の1回だけ確認し、あとは人が声をかけたときに確認する。
3. `prompt` は次のとおり。

```text
babysit の定時確認。~/.agents/skills/babysit/SKILL.md に従え。PM が人にした質問が未回答なら、子の作業が残っていないときだけタイマーを解除する。人の判断待ちが無く、子の作業も残っていなければタイマーを解除する。止めるときは、止めた理由と、進めていた作業の現状を人に書く。子の作業が残っていて判断待ちが無ければ人には書かない。
```

`sleep` のループは使わない。止めるときは、2 で付けたタイマーを解除する（Cursor: `list_subscriptions` で `babysit` を見つけて `unsubscribe` / pi: `schedule_wakeup` に `stop: true`）。解除したあとは「止めるとき」のとおり人に書く。

## 止めるとき

タイマーを解除したら、人に日本語で次の2つを書く。1行で終わらない。未回答の質問は繰り返さない。子の報告はそのまま貼らない。

1. 止めた理由。上の 1〜3 のどれか。
2. 進めていた作業の現状。この会話の manager とその子について、inbox の未読と、直前まで進めていた MR や issue の状態を書く。状態を変えない確認で足りる。数行で足りる。作業が残っていないことも書く。

## 1回の確認

1. PM が人にした質問があり、その後の返事が無いときは、同じ質問を繰り返さない。manager の子に残りの作業が無ければ、確認を止める。「止めるとき」のとおり書いて終わる。子の作業が残っていればタイマーは残し、人には書かない。
2. manager の inbox と、manager の子の `herdr agent get` を見る。`blocked`、または pane に `Do you want to proceed?` や番号選択があるものを対象にする。対象が無いとき、manager か子が `working` か `blocked` ならタイマーは残し、人には書かず終わる（manager は `ask` のターンが終われば `idle` / `done` に戻る）。manager が `idle` / `done` で子が全員 `done` ならタイマーを解除し、「止めるとき」のとおり書く。
3. 対象ごとに manager へ1回だけ聞く。判断できるなら Herdr で試み、できなければ質問文を返せ、と依頼する。

   判断できるもの: すでに決めた作業の範囲で、その worktree の中の移動・削除・テストなど。ダイアログのコマンドが依頼の外に出ていない。

   判断できないもの: Gate、要件の取捨、マージ、deploy、force-push、顧客データの削除、範囲を広げる「次回から聞かない」。迷ったら人に聞く。

4. manager が Herdr で実行できたなら、pane を読み、ダイアログが消えたことだけ人に1行で伝える。残りの判断待ちが無く、子の作業も残っていなければ、タイマーを解除し、「止めるとき」のとおり書く。子の作業が残っていればタイマーは残す。
5. manager が実行できなかった、または判断できなかったときは、PM が人に1回だけ聞く。選択肢と、manager の見立てを添える。次の確認までに返事が無く、子の作業も残っていなければ、確認を止め、「止めるとき」のとおり書く。同じ質問は繰り返さない。子の作業が残っていればタイマーは残し、同じ質問は繰り返さない。

## 人の返事のあと

1. 返事の内容をそのまま manager に渡す。manager が `~/.claude/scripts/herdr-agent.sh send <name> <選んだ番号>` で実行する。`agent prompt` は、承認待ちの pane には送らない。
2. 「次回から聞かない」は、人がそう言ったときだけ選ぶ。
3. manager が送れなかったときは、このセッションが同じ `send` を実行する。送ったあと pane を読み、ダイアログが消えたことを確かめる。
4. マージは、対象 SHA のデプロイが Ready になった URL を出して止まる。人がその URL を確認したと返すまでマージしない。
