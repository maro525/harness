# このマシンの規約（Codex 用の入口）

ここは Claude Code 側の規則の入口。細部はその都度、下のパスを読む。

## 子に渡したら inbox で読む（スクロールバックを polling しない）

- 渡すとき: `~/.claude/scripts/herdr-agent.sh delegate <子> <依頼ファイル|-> --boss <自分>`
- 報告を読むとき: `herdr-agent.sh inbox <自分> read`（読んだら `inbox <自分> ack`）
- 次の報告を待つとき: `herdr-agent.sh inbox <自分> wait --timeout 10m`（未読が来るまで 1 回で待つ。exit 3 = 時間切れ）
- `herdr-agent.sh read <子>` はスクロールバックを覗くだけで、報告の記録ではない。進捗確認のつもりで `read` を繰り返さない（未読があれば read のたびに stderr が件数を教える）。

## 外に残る文章は下書きを任せる

対象: コミットメッセージ、PR/MR 本文、Linear の題・本文、レビューへの返信、コメント。

```
~/.claude/scripts/draft.sh --kind=commit|pr|comment|reply|section [--material FILE] [--out FILE]
```

帰ってきた文面は事実（ID・数値・固有名詞・コマンド名）を自分で照合してから使う。1 行の題・ラベルは自分で書いてよい。`draft.sh` が exit 1 なら下書きは諦めて自分で書き、そう報告する。

## その先を読む

- ツールの選び方（MCP / CLI / 委譲 / 下書きの使い分け）: `~/.claude/rules/tool-routing.md`
- 実装・レビュー・計画の進め方: `~/.agents/skills/<name>/SKILL.md`（orchestrate / team-implement / team-review / deploy / manager / pm-mode / harness-daily など）
- コーディング原則・テスト・セキュリティ: `~/.claude/rules/coding-principles.md` `testing.md` `security.md`
