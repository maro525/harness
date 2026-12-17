# pi 設定レイヤー

pi（`~/.pi/agent`）に配布する harness 固有のファイル。dotfiles 側は `pi/` を知らない。

## 構成

```
pi/
├── README.md
├── prompts/
│   └── orchestrate.md   # /orchestrate — ~/.agents/skills/orchestrate/SKILL.md を読む薄いラッパー
└── extensions/
    ├── loop-guard/      # index.ts（pi のフック）+ loop.ts（数えるだけ、テスト付き）
    └── permissions/     # index.ts（pi のフック）+ match.ts（判定）+ learn.ts（学習）+ ops.ts（ゲート）、テスト付き
```

pi のスキル本体（startproject / team-implement / team-review / deploy / orchestrate）は
`agents/skills/` にあり、`sync-agents.sh` が `~/.agents/skills/` へ配布する。ここに置くのは
pi だけが読むプロンプトテンプレートで、`/orchestrate` を Claude / OpenCode と同じ名前で使えるようにする。

## 配布

```bash
./sync-pi.sh              # 対話モード（差分を見て a/p/h/s を選ぶ）
./sync-pi.sh -n           # 非対話。repo → HOME
./sync-pi.sh -n --to-repo # 非対話。HOME → repo
```

`~/.pi/agent` には pi 本体の設定（`AGENTS.md` / `settings.json` / `extensions/`）があるので、
スクリプトは **自分が持つファイルを名前で列挙**し、ディレクトリ全体は走査しない。

## ループガード（extensions/loop-guard）

pi にはターン数や「同じ呼び出しの繰り返し」の上限が無い。2026-11-27、Herdr の子（pi・
gemini-3-flash-preview）が同じ `grep` を 5,500 回以上・6 時間 14 分くり返し、6,289 ターンを
使った。終わらせたのは Gemini 側のエラー（MALFORMED_FUNCTION_CALL）で、こちらではなかった。
他のセッションでは同じ呼び出しの連続は最大 2 回だったので、低い敷居で普段の作業は止まらない。

| 条件 | 動き |
|---|---|
| 同じツールを同じ引数で、直近 10 回中 5 回 | そのターンを中断し、以降のツール呼び出しを block |
| 同じ並び（周期 4 以下）を 4 回くり返す | そのターンを中断し、以降のツール呼び出しを block |
| 1 プロセスで 300 ターン | そのターンを中断 |

中断で止めるのは意図的で、プロセスは殺さない。boss はスクロールバックをそのまま読め、
Herdr の watcher は子が `idle` になったのを見て `.stalled` を boss に届ける。当たった内容は
`$XDG_CACHE_HOME/harness/loop-guard.log` に残る（`~/.cache/harness/loop-guard.log`）。ログの各行には
`[pid=… sid=…]` を付け、複数セッションが同じファイルに書いても区別できる。

止まった後もプロセスは生きているので、外から復帰できる。`~/.cache/harness/loop-guard.reset`
（`$XDG_CACHE_HOME` があればそちら）に `*`（全セッション）か当該セッションの ID を書くと、
次のターン・ツール呼び出しの先頭で読み、カウンタと trip 状態を初期化してファイルを消す。
同じことは `/loop-guard reset` でもできる。

| 環境変数 | 既定 | 意味 |
|---|---|---|
| `PI_LOOP_GUARD_WINDOW` | 10 | 何回分のツール呼び出しを見るか |
| `PI_LOOP_GUARD_REPEATS` | 5 | その中に同じ呼び出しが何回で止めるか |
| `PI_LOOP_GUARD_CYCLE_MAX_PERIOD` | 4 | 並び検出の最大周期 |
| `PI_LOOP_GUARD_CYCLE_REPEATS` | 4 | 同じ並びが何回で止めるか |
| `PI_LOOP_GUARD_MAX_TURNS` | 300 | 1 プロセスのターン上限 |
| `PI_LOOP_GUARD_DISABLE` | 未設定 | `1` で無効 |
| `PI_LOOP_GUARD_DRY_RUN` | 未設定 | `1` なら記録と通知だけ（block も中断もしない。敷居の調整用） |
| `PI_LOOP_GUARD_SHUTDOWN` | 未設定 | `1` なら中断だけでなく pi を終了する |

`/loop-guard` でカウンタ・上限・リセットファイルの場所を出し、`/loop-guard reset` でカウンタの
初期化。数える部分は `loop.ts` に切り出してあり、pi 無しでテストできる。配線（trip の重複抑止・
ログの識別子・リセットファイル・周期検出）は偽の pi API を当てる `wiring.spec.ts` が見る。

```bash
node --test pi/extensions/loop-guard/loop.spec.ts    # 数える部分（21 本）
node --test pi/extensions/loop-guard/wiring.spec.ts  # 拡張の配線（8 本）
```

Herdr 側にも保険がある（watcher の寿命が切れたときに子を止める。`HERDR_WATCH_STOP`）。
2 段構えの理由と止め方は `docs/session-lifecycle.md`。

## 前提

`/orchestrate` はスキルとフェーズ実行スクリプトに依存する。初回はこの順で入れる。

```bash
./sync-agents.sh -n   # ~/.agents/skills/{startproject,team-implement,team-review,deploy,orchestrate}
./sync-claude.sh -n   # ~/.claude/scripts/{phase-run,linear-ask}.sh
./sync-pi.sh -n       # ~/.pi/agent/prompts/orchestrate.md と extensions/{loop-guard,permissions}/
```

permissions 拡張もこのリポジトリが持ち、`sync-pi.sh` が配布する（`pi/extensions/permissions/`）。
判定は `match.ts`、その判定を bash に適用するのは `ops.ts` にある。ただし `match.ts` の
3 つのパターンリストは**データ**で、正本は dotfiles リポジトリの `permissions/policy.json`
（4 つの CLI の許可ルールを 1 か所にまとめている）。`permissions/gen.mjs` が HOME の
`match.ts` とこのリポジトリの `match.ts` の両方を書くので、`ALLOW_PATTERNS` を直接
足さない — policy に足して `node permissions/gen.mjs --write` を流す。

`for f in 1; do <cmd>; done` は `;` で切られるので、ループ本体は `do <cmd>` として届く。
`do` / `then` / `else` / `if` / `while` / `until` はコマンドではなく、コマンドはその後に続く
ものなので、`match.ts` は判定の前に先頭の 1 語を落とす。これで `then sudo ...` も deny に、
`do rm ...` も ask に届く。`NAME=value` の前置きはこれと違う（PATH や LD_PRELOAD を変えるので
ask のまま）。判定にはキーワードを落とした形を使うが、`unallowed` に残すのは元のセグメントな
ので、学習されるのはキーワードではなくコマンドのほうになる。

pi の `ask` はシェルのプロンプトではなく **pi の UI のダイアログ**（`pi.on("tool_call")` +
`ctx.ui.select`）。pi の bash 実行には TTY が無いので、`read -p` で聞く形にすると EOF で全部拒否に
なり、承認できない ask は能力の消失そのものになる。選択肢は 3 つで、`Allow once` は今回だけ、
`Always allow` は今回を通したうえで同じ形を機械ローカルの許可リストに覚えさせる（`learn.ts`）、
`Deny` は実行しない（Escape や想定外の戻り値も Deny として扱う）。覚えるのは先頭の 1 語
（第 2 語がフラグでない素の語なら副コマンドまで）で、`git clean -fdx` は `git clean **`、
`gh auth status` は `gh auth **` になる。ただし 2 つは覚えない。残りの行を別のコマンドに渡す語
（`bash`, `sh`, `env`, `node`, `python`, `timeout`, `watch` など）は、承認されたプログラムが引数の
位置に来るので最初の数語のパターンで表せない。`git` の第 2 語がフラグのとき
（`git -C <path> reset`）も副コマンドが第 2 語でなくなるので、1 語の規則で `git reset` を別の
綴りで通してしまう。覚えた規則は `$PI_PERMISSIONS_LOCAL_ALLOW`、無ければ
`~/.pi/agent/extensions/permissions/local.allow` に 1 行 1 glob で書く（`#` 始まりのコメントと
空行は無視。ファイルが無ければ追加規則なし）。`match.ts` は判定のたびに読み直すので次の
コマンドから効くが、deny と ask が常に優先する。コマンド置換・バッククォート・閉じない引用符で
分割できない行と、ask 規則そのものが理由の ask（`rm **` など）と、上の 2 つの覚えない形は
何も書かずにその 1 回だけ通して理由を warning で伝える。UI が無い
（`-p` / JSON モード）ときは理由付きで block する。消えたパターンも同じ理由で能力の消失なので、
`match.spec.ts` が判定と必須パターンを、`wiring.spec.ts` が拒否・実行・確認の 3 分岐を、
`learn.spec.ts` が学習とファイルの書式を固定している。

同じ `local.allow` に `**` を 1 行置くと、生成された許可リストに無いコマンドは確認なしで
実行される（deny と ask は先に判定されるので、効いたまま）。既定の ask をマシン単位で
外すときの書き方で、リポジトリにも他の CLI にも配られない。やめるときはその行を消す。
`**` はすべての行に一致するので、以後「Always allow」は何も書かない（全部すでに
覆われているため）。

```bash
node --test \
  pi/extensions/permissions/match.spec.ts \
  pi/extensions/permissions/wiring.spec.ts \
  pi/extensions/permissions/learn.spec.ts
./sync-pi.sh -n                                       # repo → ~/.pi/agent
```

反映には pi の再起動か `/reload` が要る。

## 使い方

```text
/orchestrate "<task> [--tier=XS|S|M|L|XL] [--task-file=<path>] [--phase=<phase>] [--issue=closes:#N]"
```

`/skill:orchestrate` でも同じ `SKILL.md` に入れる。引数は SKILL.md の Input と同じで、`--phase` が
無ければ通常モード（STEP 0 から）になる。

- フェーズの起動は `~/.claude/scripts/phase-run.sh` に一本化されている（`--runner` / `--phase-map` で
  CLI・モデルを混在できる）。既定の失敗連鎖は codex → cline → pi（各 CLI の既定モデル）
- 質問は `### QUESTIONS` に直列化される（pi に質問ツールが無いため）。回答は `--answers-file` で戻す
- レビューは順次（Claude 版の並列レビュアーは未移植）、Linear は MCP があるときだけ
