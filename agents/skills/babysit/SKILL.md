---
name: babysit
description: >-
  承認ダイアログと番号選択を15分ごとに確認する。manager が判断できるものは Herdr 経由で試し、できなければ人に一度だけ聞き、その回答を manager が実行する。manager が実行できなければこのセッションが実行する。人の返事が無いときは確認を止める。Use when the user says babysit, 承認ウォッチ, 15分ごとに確認, or asks to watch Herdr approval dialogs.
metadata:
  kind: pm
  writes: "none in the repo (asks the manager; may send one answered choice to a waiting pane)"
disable-model-invocation: true
---

# babysit

承認や選択のものがあるかどうか15分ごとに確認する。manager で判断できるものは、manager が Herdr 経由で試みる。できなければ人に質問し、その回答に従って manager が実行する。manager が実行できなければ、このセッションが実行する。

15分ごとの確認は、人の反応がなければ止めてよい。

見るのは、**この会話の manager とその子だけ**。この会話に名前が無い pane には触らない。

## 開始

1. 下の「1回の確認」をいま実行する。
2. ホストのタイマーを1本だけ付ける。同じ名前のタイマーが既にあれば付け直さない。
   - Cursor: `cursor-subscriptions` の `subscribe_timer`、`name` は `babysit`、`delaySeconds` は `900`
   - pi: `schedule_wakeup`、`delaySeconds` は `900`、`noop` は `true`
   - どちらも無いホスト: 自動の確認はしない。開始時の1回だけ確認し、あとは人が声をかけたときに確認する。
3. `prompt` は次のとおり。

```text
babysit の定時確認。~/.agents/skills/babysit/SKILL.md に従え。人への質問が未回答なら確認を止め、タイマーを解除する。変化が無ければ人には書かない。
```

`sleep` のループは使わない。止めるときは、2 で付けたタイマーを解除する（Cursor: `list_subscriptions` で `babysit` を見つけて `unsubscribe` / pi: `schedule_wakeup` に `stop: true`）。

## 1回の確認

1. この会話で人に質問を出しており、その後の返事が無いときは、確認を止める。同じ質問を繰り返さない。止めた理由を1行で書いて終わる。
2. manager の inbox と、manager の子の `herdr agent get` を見る。`blocked`、または pane に `Do you want to proceed?` や番号選択があるものを対象にする。無ければ人には書かず終わる。
3. 対象ごとに manager へ1回だけ聞く。判断できるなら Herdr で試み、できなければ質問文を返せ、と依頼する。

   判断できるもの: すでに決めた作業の範囲で、その worktree の中の移動・削除・テストなど。ダイアログのコマンドが依頼の外に出ていない。

   判断できないもの: Gate、要件の取捨、マージ、deploy、force-push、顧客データの削除、範囲を広げる「次回から聞かない」。迷ったら人に聞く。

4. manager が Herdr で実行できたなら、pane を読み、ダイアログが消えたことだけ人に1行で伝える。
5. manager が実行できなかった、または判断できなかったときは、人に1回だけ聞く。選択肢と、manager の見立てを添える。次の確認までに返事が無ければ、確認を止める。

## 人の返事のあと

1. 返事の内容をそのまま manager に渡す。manager が `~/.claude/scripts/herdr-agent.sh send <name> <選んだ番号>` で実行する。`agent prompt` は、承認待ちの pane には送らない。
2. 「次回から聞かない」は、人がそう言ったときだけ選ぶ。
3. manager が送れなかったときは、このセッションが同じ `send` を実行する。送ったあと pane を読み、ダイアログが消えたことを確かめる。
4. マージは、対象 SHA のデプロイが Ready になった URL を出して止まる。人がその URL を確認したと返すまでマージしない。
