# 掲示板（board）

**manager 全員に効く共通指示の置き場所。** inbox が「その boss に届いた報告を 1 回読む」ものなのに対し、掲示板は「`retire` するまで効き続ける指示」を持つ。

人が 1 つのチャットで「これ以降は codex を使って」と言ったとき、それを各 manager の依頼文に写して回ると、写し漏れと言い換えが起きる。掲示板に 1 回置けば、動いている manager にも、あとから起こす manager にも同じ文面が届く。

```
${XDG_DATA_HOME:-~/.local/share}/harness/board/
├── 0001-20261221-140500.md     # 効いている指示（番号順）
├── 0002-20261221-151200.md
└── retired/                    # retire 済みの控え（消さない）
    └── 0003-20261221-160000.md
```

```
id: 0001
from: pm-nanco-next
at: 2026-12-21T14:05:00+09:00
scope: managers
until: 2026-12-31              # 人が期限を言ったときだけ

Use codex for new work until the claude tokens come back.
```

## 2 つの届き方

| | 何 | いつ見る |
|---|---|---|
| 正本 | `board/NNNN-*.md` | `herdr-agent.sh board`（起こされた直後・節目のたび） |
| 配達 | 各 manager の inbox の `kind: board` | 通知 → `inbox <自分> read` → `ack`。読み終わった控えは `clear` してよい |

**`ack` しても指示は終わらない。** inbox の控えは配達の記録で、効いているかどうかは board のファイルが決める。`board` に出なくなった指示は効いていない。

## コマンド

```bash
# 効いている指示を 1 行ずつ（無ければ "none"）
~/.claude/scripts/herdr-agent.sh board

# 全文（引数なし = 効いている全部。id を付けると retire 済みも読める）
~/.claude/scripts/herdr-agent.sh board read
~/.claude/scripts/herdr-agent.sh board read 0003

# 載せる（ファイルでも stdin でもよい）。既定は manager 全員の inbox にも届く
~/.claude/scripts/herdr-agent.sh board post - --from pm-nanco-next <<'EOF'
Use codex for new work until the claude tokens come back.
EOF

# 条件付き（期限）。過ぎた行は `board` に出ない
~/.claude/scripts/herdr-agent.sh board post /tmp/notice.md --from pm-nanco-next --until 2026-12-31

# 効き目を外す（ファイルは retired/ に残る）
~/.claude/scripts/herdr-agent.sh board retire 0001
~/.claude/scripts/herdr-agent.sh board retired     # 外した控え
```

`--scope` は配達先を決める。

| 値 | 届く先 |
|---|---|
| `managers`（既定） | 記録に `manager_repo` のあるセッション（PM 直下も子 manager も） |
| `all` | 上に加えて、inbox をすでに持つ boss（manager の報告を受ける PM） |

worker には届かない。worker は掲示板を読まないし、CLI / モデルを選ぶのは manager とフェーズだから。**子に効かせたい行は、manager が依頼文に写す。**

## 誰が書くか

- **人**（ターミナルから直接）か、**人の指示を受けた PM**。PM は `pm-mode` の「共通指示は掲示板へ」に従う
- manager が自分で書いてよいのは、人が manager に直接渡した文面だけ（`agents/skills/manager/SKILL.md` の守ること 13）。自分で決めた方針を載せない
- 載せる文面は**人の言ったとおり**にする。条件を足さない・言い換えない

## 自然言語のボードであること

掲示板の本文は**自然言語**で、機械は読まない。誰も強制しない。読んだ manager が**自分の判断で従う**、というものだ。

- 機械が解釈するのはヘッダ（番号・宛先・期限）だけ。本文に決まった書式は無いし、増やす予定も無い
- `--until` を過ぎた行は `board` に出ないが、ファイルはそのまま残る。本当に外すなら `board retire`
- **書くときに効くのは「条件と、代わりにどうするか」を 1 行で書くこと。** 「claude が使えない」だけだと、読んだ側は例の `--kind claude` をそのまま写すかもしれない。代わりの CLI と、フェーズをどうするかを書く
- 迷ったら具体名で書く。読み手は manager とその子で、この文書の文脈を知らない子もいる

効かせ方の例（人がこれを書いて、`phase-map.conf` は別途直す）:

```
id: 0004
from: human
at: 2026-12-21T14:05:00+09:00
scope: managers

Claude のトークンが切れている。使えるようになるまで、新しい子は --kind codex で起こす。
フェーズは phase-map.conf を claude を含まない行に直した。直るまでは orchestrate を回さない。
戻ったらこの行は retire する。
```

## 掲示板がやらないこと

- **設定を書き換えない。** 「codex を基本にする」のような既定は `~/.claude/phase-map.conf`（フェーズ）と manager の `--kind`（子の CLI）が持つ。掲示板はその変更を**伝える**ところまでで、`phase-run.sh` のモデルは勝手に変わらない
- **誰か 1 人に用があるときに使わない。** それは `ask` / `delegate` の仕事
- **報告の代わりにしない。** 子の報告は inbox（`docs/session-lifecycle.md`）

## 実装

`claude/scripts/herdr-agent.sh` の `board` サブコマンド。`report` / `inbox` と同じく Herdr サーバが無くても読める（通知だけが落ちる）。投稿は `mkdir` のロックで 1 本ずつ番号を取る。テストは `tests/board.sh`。
