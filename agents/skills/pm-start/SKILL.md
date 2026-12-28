---
name: pm-start
description: >-
  PM のチャットを開き、名前を付け、manager を1つ立てる。Use when the user says チャットの名前を決める, manager を立てる, 初期化, pm-start, or asks to open a named PM chat.
metadata:
  kind: pm
  writes: "none in the repo (starts one Herdr manager tab and renames the PM pane)"
disable-model-invocation: true
---

# pm-start

人が付けた名前のチャットにし、その話題の manager を1つ立てる。実装はしない。続きの仕事は [pm-mode](../pm-mode/SKILL.md) に従う。

## 名前

人が言った名前を、そのままチャット名にする。チャット名を変える道具があるホスト（Cursor の `rename-chat` など）では、この会話だけを変える。道具が無ければ名前は人に返すだけでよい。

Herdr の `--label` は、その名前を英小文字・数字・ハイフンだけにする。空なら1回だけ聞く。19 文字を超えるラベルは人が短くしたものを使う（`--label` は切られず、32 文字を超えるとエラーになる）。`manager-` や `pm-` は自分で組み立てない。

## manager

Herdr が動いていなければ止まる。代わりのセッションは作らない。

```bash
~/.claude/scripts/herdr-agent.sh manager --label <label>
```

1回だけ実行する。stdout が manager の名前、stderr の `PM=` がこのセッションの名前、`REPO=` は manager の起動ディレクトリ（新規起動では共有の `managers` worktree）、`STATE=` は `started` か `reused`。

- Herdr の pane の中なら、`herdr agent rename "$HERDR_PANE_ID" <PM=>` で pane を `PM=` にする
- pane の外なら、あとの `ask` に `--boss <PM=>` を付ける
- 起動しなければ `herdr-agent.sh manager --explain` を実行し、`SESSION=` / `SOURCE=` / `ANCESTORS=` をそのまま人に見せる。それでもだめなら `--session <token>` を渡す

`STATE=started` のときだけ、最初の `ask` で「`~/.agents/skills/manager/SKILL.md` を読め。あなたの boss は `<PM=>` だ」と伝える。`reused` なら起こし直さない。

人へは、チャット名、`PM=`、manager の名前、`started` か `reused` か、を1行で返す。
