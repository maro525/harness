# Agent-general phase skills

`/orchestrate` の 4 フェーズ（startproject / team-implement / team-review / deploy）を、**Claude 以外の CLI エージェント**（pi / cline / opencode / codex）でも回せるようにした [Agent Skills](https://agentskills.io/specification) 形式の定義。Claude 版（`../claude/commands/*.md`）は OUTPUT を返して orchestrate が TASK_FILE に書くが、こちらは**各フェーズが TASK_FILE の自分の節を自分で書く**。

`orchestrate/` が orchestrator 本体（pi / cline / codex でも単独でタスクを回せる）。フェーズの起動は `~/.claude/scripts/phase-run.sh` に任せ、CLI / モデルの差はそこで吸収する。

主な使い道は `/orchestrate` の**フェーズ指定モード**（`../claude/commands/orchestrate.md` STEP 3P）: 既存 TASK_FILE の 1 フェーズを別 AI で 1 回実行し、別案（`### option {k}`）や別視点のレビュー（`### round {m}`）として追記する。見出しは Claude 版の通常モードと同じで、使った AI は見出しの直下の `AI:` 行で示す。

## Layout

```
agents/
├── README.md
└── skills/
    ├── startproject/SKILL.md    # 計画: Brief / Design / Plan（--label ありなら ### option {k} + AI 行）
    ├── team-implement/SKILL.md  # 実装: feature ブランチ + TDD、### round {m} + AI 行、Meta の branch/base
    ├── team-review/SKILL.md     # レビュー: 観点別（Quality/Logic → Security → Ponytail）、判定 PASS/FAIL
    ├── manager/SKILL.md      # フェーズではない。PM の技術の窓口: 依頼を orchestrate / architect / consult に分類して名前付きの子に delegate し、報告をまとめて PM に report する。自分では答えない（~/.claude/scripts/herdr-agent.sh worker --work / delegate / report / inbox）
    ├── external-review/SKILL.md  # フェーズではない。別ファミリのモデルに独立レビュー・設計相談を頼む（Herdr に読み取り専用のセッションを 1 つ立て、herdr-agent.sh ask --answer-file で同期に受ける）
    ├── herdr-cleanup/SKILL.md  # フェーズではない。記録済みセッション・期限切れロック・孤児 worktree を整理する（既定はレポートのみ）
    ├── harness-daily/SKILL.md  # フェーズではない。1 日の振り返り（セッション・失敗・役割の逸脱・委譲比率・残骸）
    ├── harness-status/SKILL.md # フェーズではない。harness の現況を読み取り専用で一望する（片付けは herdr-cleanup）
    ├── pm-mode/SKILL.md        # フェーズではない。PM 専任: 自分では手を動かさず（コードも読まず）、判断と実行は delegate / external-review / orchestrate-parallel / ask で他の AI に渡す
    ├── pm-start/SKILL.md       # フェーズではない。PM の入口: 人が付けた名前をチャット名にし、manager を 1 つだけ立てて PM= と manager の名前を返す
    ├── approval-watch/SKILL.md # フェーズではない。pm-mode が manager に作業を渡した同じターンで始める 5 分ごとの見張り。承認ダイアログと番号選択を見て、manager が判断できるものは Herdr 経由で片付ける。人の返事が無ければ止める
    └── deploy/SKILL.md          # commit → push → PR/MR（gh / glab）、#### PR / MR + AI 行 + 紐づけ行。作業ブランチに留まる（TASK_FILE のコミットと分岐元への復帰は呼び出し元）
```

配布先は `~/.agents/skills/{name}/`（`./sync-agents.sh`）。Cline だけは `~/.cline/skills/{name}` → `~/.agents/skills/{name}` の symlink で読ませる。WSL 側の Cursor は Windows プロファイルのコピーを見ないので、`~/.cursor/skills/{name}` にも同じ symlink を張る。`.serena/`（Serena がその場で作る作業ディレクトリ）は配布物ではないので同期しない。

## 共通規約

フェーズの SKILL.md（external-review / manager / pm-mode / pm-start / approval-watch を除く）はすべて同じ規約で書かれている。

| 項目 | 規約 |
|---|---|
| frontmatter | `name`（ディレクトリ名と同一）/ `description` / `metadata.phase` / `metadata.writes` のみ。CLI 固有のキーは使わない |
| 引数 | `"{task description} --task-file={TASK_FILE} [--tier=XS\|S\|M\|L\|XL] [--linear-id={ID}] [--label={実行者名}]"`。`--tier` / `--linear-id` は省略時 `## Meta` から読む |
| 書く場所 | 自分の `##` 節だけで、その外には何も追記しない。`## Meta` の `status:` は書かない（team-implement だけ `branch:` / `base:` を書く）。`##` 見出しは増やさない（kanban が `##` で列判定） |
| 見出し | Claude 版の通常モードと同じ。startproject: `--label` あり → `### option {k}` + `#### Brief/Design/Plan`、なし → `### Brief/Design/Plan` を上書き。team-implement / team-review: `### round {m}`。deploy: `#### PR / MR`（追加は `#### 追加 push（…）`）。見出しに実行者名や日時を入れない |
| AI 行 | `--label` があれば見出しのすぐ下（空行なし）に `AI: {label}（{YYYY-MM-DD HH:MM}）`（deploy は日時の行が別にあるので `AI: {label}`）。無ければ書かない。同じ見出しが並んでも（同じ回を別の AI がレビュー）区別はこの行で付ける。節の中に実行経路の説明（「外部 CLI で実行」など）は書かない |
| 対話 | 質問できない環境では推定して続行し、`前提（推定）` として節に残す。Gate 1 は候補モード・非対話では待たず `gate1: 要確認` |
| 外部ツール | サブエージェント・Web 検索・Linear 連携は「あれば使う、無ければ自分で行い、その旨を書く」。フェーズは **`linear:` を返すだけ**で、Linear のステータス・description は触らない（書くのは orchestrate） |
| 読み方 | ファイルは `grep -n` で位置を特定し、必要な範囲だけ読む。`cat` / `sed` のファイル丸ごとダンプは禁止（`cat` をコマンド引数に使うのは許容） |
| cwd / 文脈 | コマンドは指定の作業ディレクトリから実行し、間違った cwd での失敗は `cd <dir> &&` の前置き再実行をしない（`git -C {repo}` か `cd {repo}` を 1 回）。フェーズ実行は実行環境の既定窓に収める（窓を広げる指定をしない）。読む量が窓を超えそうなとき（目安 20 ファイル超 / 10 万トークン超）はモジュール単位に分割 |
| 最終メッセージ | `### RESULT`（phase / task_file / written / section / linear / フェーズ固有行）+ `### SECTION`（書いた節の丸写し）。サンドボックスで書けなかったとき orchestrate がこれを代筆する |

Claude 固有要素（`context: fork`、`agent:`、`allowed-tools`、`model:`、AskUserQuestion、Agent ツール、hook、`$HOME/.claude/rules`）には依存しない。tier の意味・セキュリティ観点・git 保護ブランチなど必要な共通ルールは各 SKILL.md に内包してある。

## 各 CLI がスキルを探す場所

| CLI | 探索場所（一次情報） |
|---|---|
| pi | `~/.agents/skills/`、`.agents/skills/`（cwd から祖先、リポジトリルートまで）。**同名は最初に見つかった方が勝ち**（`~/.pi/agent/skills` が先） — [docs/skills.md](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md) |
| cline | プロジェクト `.cline/skills/`、`.clinerules/skills/`、`.claude/skills/`。グローバル `~/.cline/skills/` — [Skills](https://docs.cline.bot/customization/skills) |
| opencode | `.opencode/skills`、`~/.config/opencode/skills`、`.claude/skills`、`~/.claude/skills`、`.agents/skills`、`~/.agents/skills` — [Agent Skills](https://opencode.ai/docs/skills/) |
| codex | `$CWD/.agents/skills`、`$CWD/../.agents/skills`、`$REPO_ROOT/.agents/skills`、`$HOME/.agents/skills`、`/etc/codex/skills` — [Build skills](https://developers.openai.com/codex/skills) |
| cursor | `.agents/skills`、`.cursor/skills`（プロジェクト）、`~/.agents/skills`、`~/.cursor/skills`（ユーザー）。互換のため `.claude/skills` / `.codex/skills` も読む — [Agent Skills](https://cursor.com/docs/skills) |

Cursor は `~/.agents/skills` を直接読むので symlink は不要（CLI 2026.11 系 / Cursor 2.4+ で対応）。ただし **headless（`cursor-agent -p`）はスキルを読まないという報告**があるので、その場合はプロンプトで `Read ~/.agents/skills/{name}/SKILL.md and follow it` と絶対パスを渡す。`name` はフォルダ名と一致している必要がある。

orchestrate のフェーズ指定モードは探索に頼らず、プロンプトで `Read {abs path}/SKILL.md and follow it` と絶対パスを渡す（CLI ごとの探索差を吸収するため）。各 CLI の起動オプションは下の「外部 CLI のフェーズ実行」。

## どの道具をいつ使うか

境界は 2 つだけ。**「待って答えを受け取る（同期）＝ ask か external-review」「待たずに配る（非同期）＝ delegate」**。manager として動いているセッションでも、相談は同期側に寄せる。

| 目的 | 使う | 使わない |
|---|---|---|
| 設計・調査を manager に振る（manager の仕事） | `herdr-agent.sh worker <work>-<purpose> --work=architect｜consult` ＋ `delegate`（種別の契約は依頼文の末尾に付く） | manager 自身に答えさせる、`external-review` を常用する |
| 別ファミリの目で設計・レビューを見たい（同期で 1 回） | `external-review`（Herdr の別ファミリ 1 セッション ＋ `ask --answer-file`） | `herdr-agent.sh delegate` |
| 実装を同じブランチでやらせて結果を受け取る | `herdr-agent.sh worker` ＋ `delegate`（回答は inbox で受ける） | 相談（同期）として扱う |
| 実装を別ブランチ / worktree で並行、報告を inbox で受ける | `herdr-agent.sh ensure --topology worktree --branch feature/<name>` + `delegate`（`manager`） | 相談（同期）として扱う |
| 4 フェーズを回す | `phase-run.sh`（orchestrate 経由） | `delegate` / `ask` の直呼び |
| PM として回す（自分では手を動かさない） | `pm-mode` の振り分け（`ask` で manager に渡す。manager が子を選ぶ） | 自分でコードを読む・直す・テストを回す |
| PM の manager を用意する（1 セッション 1 つ。名前も場所もスクリプトが決める） | `herdr-agent.sh manager`（共有の `managers` worktree。別セッションが先に居れば `manager-<repo>-<suffix>`） | `ensure manager-<repo>` を自分で組み立てる（同じリポジトリの別セッションと共有してしまう） |
| チャット名を決めて manager を 1 つ立てるだけ | `pm-start`（`herdr-agent.sh manager --label <label>` を 1 回） | `pm-mode` の手順を最初から全部なぞる（要件の切り分けはまだしない） |
| manager に渡した作業を見張る（PM は渡した同じターンで始める） | `approval-watch`（5 分ごと。manager の inbox とその子の pane だけ） | 人の代わりに全部の pane を巡回する |
| 実作業の子を対象リポジトリで起こす | `herdr-agent.sh worker <name> --kind K --repo <repo>`（checkout が空いていれば tab、作業中の子が居れば worktree） | `ensure --topology tab` を自分で選ぶ（2 体が同じ checkout を触る） |
| セッションを立てて何かをさせる（すべて Herdr 経由） | **Herdr 経由**: `herdr-agent.sh ensure` / `external-review` / `orchestrate-parallel.sh` | **`tmux` / `screen` / `nohup` / `claude --bg` で立てる**（記録が残らず、片付けの対象外になる） |
| 外部リサーチ（Web・別モデルの解釈） | 自分（firecrawl / `curl`）＋ **gemini**（`external-ask.sh --to agy`） | 外部モデルだけに任せる（自分で調べない） |
| 文章作成・推敲、動画や画像の分析を gemini に任せる | `herdr-agent.sh ensure --kind agy --preset writing`（動画は `--preset video`）→ agy の既定モデル（`agy models`） | 既定の pi（deepseek）で文章を書かせる |
| 文章の下書き（コミットメッセージ / Linear や **Notion** の文面 / PR・MR 本文 / TASK_FILE の節） | `draft.sh --kind=pr｜comment｜commit｜section｜reply`（gemini。stdout が本文） | 書き込みまでそのモデルに任せない（作成・投稿は MCP を持つ自分が行う）。往復 1〜4 分 |

- gemini は **`agy`（Antigravity CLI）** で走らせる。一発の質問・下書きは `external-ask.sh --to agy`、セッションが要る文章作業は `--kind agy --preset writing`。モデルは agy の既定（`agy models` で一覧。**id は入れ替わる**ので固定しない）。`--` の後ろに `--model` を書けばそちらが優先
- `pi` の既定は `ollama-cloud/deepseek-v4.1-flash:1017`（コード向け）。pi に gemini を載せる道（`--preset writing` で `google/gemini-3-flash-preview`）は残してあるが、**gemini の既定は agy**
- `--preset` は `--kind agy`（gemini）と `--kind pi` 専用。claude は 4 フェーズと manager が自分の既定を持つ

- `delegate` は**待たない・子の画面は見ない**。判断材料は inbox の報告（やったこと / 変えたファイル / 実行したコマンドと結果 / 未解決）。過程を見たいなら `ask` か `external-review` を使う
- 委任も相談も **tab は閉じるまで残る**。フローの最後に `herdr-agent.sh close {name}` / `reap`

## 外部 CLI のフェーズ実行

`/orchestrate` のフェーズ指定モード（`../claude/commands/orchestrate.md` STEP 3P）が、既存 TASK_FILE の 1 フェーズを外部 CLI に実行させるときの呼び出し表。対象 CLI は **pi / cline / opencode / codex**（Claude の別モデルは対象外。`context: fork` の command は frontmatter の `model` が優先され `--model` で変えられない）。読ませる定義は `~/.agents/skills/{phase}/SKILL.md`（この `skills/` の配布先。配布は `../sync-agents.sh`）。

**CLI の起動オプション・権限・最終メッセージの取り出し・共通則は、この節が唯一の定義。** 実行は `claude/scripts/phase-run.sh`（`sync-claude.sh` が `~/.claude/scripts/phase-run.sh` に配布）に一本化しており、下の表はスクリプトが組み立てるコマンドと同じ。`../claude/rules/tool-routing.md` には書かない（毎回読み込まれるファイルだが、この内容を使うのはフェーズ指定モードだけ）。手で 1 フェーズを回すときも同じ表のコマンドに `"$(cat {prompt_file})"` を渡し、`--label={ai}/{model}` を付ける（TASK_FILE の書き方が orchestrate 経由と同じになる。「共通規約」の見出し・AI 行）。TASK_FILE はリポジトリ外（`~/.local/share/harness/tasks/{repo}/`）にあり、git では扱わない（コミット・push しない）。deploy を手で回したときは CLI が作業ブランチに留まるので、最後に自分で `git switch {base}` して分岐元に戻る（orchestrate 経由では STEP 3P P7 が行う）。設計メモが PR / MR に載ることはない。

### orchestrate からの参照

この README は `~/.claude` に同期されない（`sync-claude.sh` の対象は `claude/` 配下だけ）ので、orchestrate.md STEP 3P は harness リポジトリのチェックアウトを次の順で探し、`{HARNESS}/agents/README.md` のこの節を読む（P2 で解決し、P3 / P4 で使う）:

1. 環境変数 `HARNESS` が設定されていて `$HARNESS/agents/README.md` がある → それ
2. `$HOME/src/harness/agents/README.md` がある → それ
3. どちらも無ければ中止し、ユーザーに harness リポジトリのパスを尋ねる（推測で続けない。`sync-agents.sh` の案内と同じ扱い）

リポジトリを `~/src/harness` 以外に置いたら `HARNESS` を設定する。この README を `~/.claude` や `~/.agents` にコピーして配布することはしない（コピーは古くなるし、この節を使うのは orchestrate だけ）。

### 呼び出し表

**全フェーズ同じ起動オプションで動かす（読み取り専用にしない）。** startproject / team-review も team-implement / deploy と同じく、確認なしで編集・コマンド実行を許す指定で起動する（Gate 1 / Gate 2 でユーザー了承済み。理由は下の「権限」）。`{prompt}` は orchestrate が作ったプロンプトファイルの中身（`"$(cat {prompt_file})"`）、`{repo}` は対象リポジトリの絶対パス、`{last}` は `{log_file}` と同じ場所の `.last.md`。

| ai | 起動（全フェーズ共通） | モデル指定（`--ai={ai}:{model}`） |
|---|---|---|
| `pi` | `pi -p --no-session "{prompt}"` | `--model {model}`（`provider/id` 形式可） |
| `cline` | `cline --json --auto-approve true -t 1800 "{prompt}"` | `-m {model}`（provider は cline の設定値。変えるなら `-P {provider}` を併記） |
| `opencode` | `opencode run --agent build --dangerously-skip-permissions "{prompt}"` | `-m {provider/model}` |
| `opencode2` | `opencode2 run --standalone --agent build --auto "{prompt}"` | `-m {provider/model}#{variant}` |
| `claude` | `claude -p --model {model} --permission-mode auto "--allowedTools={tools}" "{prompt}"` | `--model {model}` |
| `codex` | `codex exec -s workspace-write -c 'sandbox_workspace_write.writable_roots=[<roots>]' -o {last} "{prompt}"`。`<roots>` は `git -C {repo} rev-parse --path-format=absolute --git-dir --git-common-dir` の重複除去（通常の checkout は `"{repo}/.git"` の 1 つ、worktree は `--git-dir` と `--git-common-dir` の絶対パス 2 つ）。deploy は push のため `-c 'sandbox_workspace_write.network_access=true'` を加える | `-m {model}` |

- モデル名は**変換せずそのまま**渡す（各 CLI で通る名前をユーザーが指定する）
- **claude の `--allowedTools` は `=` 形式で渡す**（`--allowedTools=Read,Write,...`）。空白区切りだと後ろのプロンプトがツール名として吞み込まれ、`Input must be provided either through stdin or as a prompt argument` で落ちる
- **claude は `--permission-mode auto` を付ける**（承認ダイアログで止まらないため。非対話で書き込みを拒否させない）。`--dangerously-skip-permissions` は使わない
- **codex に `-s danger-full-access` は使わない。** `workspace-write` は writable root 配下の `.git` を読み取り専用にするため、`git checkout -b` / `git commit` が失敗する。`writable_roots` に git の書き込み先を足せば足り、そのパスは `git -C {repo} rev-parse --path-format=absolute --git-dir --git-common-dir` で取る（重複を除き、実在するディレクトリだけを渡す。rev-parse が失敗したら `{repo}/.git` に退避）。通常の checkout は両方が `{repo}/.git` なので 1 つ、worktree は `--git-dir`（`<main>/.git/worktrees/<name>`、HEAD・index・per-worktree の ref）と `--git-common-dir`（`<main>/.git`、objects・refs・packed-refs）の 2 つで、commit には両方が要る。worktree の `.git` はファイルなので、`{repo}/.git` をそのまま渡すと bubblewrap が `Not a directory` (os error 20) で落ちる。deploy の push は `network_access=true` で通る（キー名は codex の config reference `sandbox_workspace_write.writable_roots` / `.network_access`）。codex を更新したら `codex exec --help` と config reference でキー名が生きているか確認する
- codex の最終メッセージは `-o {last}`（`--output-last-message`）でファイルに取る。stdout は `--json` を付けなくてもイベントログが混ざるので、そこから拾わない
- `which -a codex` で複数見つかる環境（WSL で Windows 側の `npm` の codex が先に来る等）では、PATH の先頭がどちらかを `codex --version` で確認してから使う
- cline の `--json` は 1 行 1 JSON のストリーム（`text` はエスケープ済み）。最終メッセージは `"type":"run_result"` 行の `text`（下記「最終メッセージの取り出し」）
- どのフェーズも CLI が TASK_FILE に直接書く（`written: yes`）。サンドボックス等で書けなかったとき（`written: no`）だけ orchestrate が `### SECTION` から代筆する（STEP 3P P4）。startproject / team-review では起動前後で作業ツリー・HEAD・ref・stash を比べ、TASK_FILE 以外に変化があれば報告する（P5）
- codex 0.80.0 は ChatGPT アカウントで使えるモデルが無く全モデル失敗する（2026-09-28 実測）。`npm i -g @openai/codex@latest` で更新してから使う（下の「実機の状態」）
- opencode は quota 切れ（429）だと無出力に見える。ログ（`~/.local/share/opencode/log/`）の 429 を先に確認する。Claude 版のリサーチは「gemini (`external-ask.sh --to agy`) が先、インターネット情報が要るときだけ firecrawl」、設計相談・セカンドオピニオンは `external-review` で別ファミリのモデルを 1 つ名指しして聞く（`../claude/rules/tool-routing.md` の「External Research」/「external-review（独立レビュー）」）。**フェーズ指定モード（`--ai=opencode`）は CLI 直呼びなので連鎖は効かず、429 なら `--ai=pi:{model}` で回す**
- **v1 と v2 でフラグが違う**: v2（`opencode2`）は `--auto`（v1 は `--dangerously-skip-permissions`）、`--log-level` は小文字、モデルは `provider/model#variant`。この環境の v1 は `run` が `session_message.seq` で全滅するので、入っていれば **v2 を使う**（`--ai=opencode2`）
- **pi の許可リストにワークフローのスクリプトを入れる**: pi は `~/.pi/agent/extensions/permissions/` の `ALLOW_PATTERNS` に無いコマンドを TTY 無しで拒否する。`"~/.claude/scripts/**"`（および `/home/dev/.claude/scripts/**`）と `git switch` を入れておかないと、`phase-run.sh` の起動やブランチ復帰で止まる（未登録の場合の回避策は `for _ in 1; do <script> ...; done`、というより追加する）

### 権限

**全フェーズ同じ権限で動く。読み取り専用にしない**（Gate 2 のユーザー判断、2026-09-29）。理由: 読み取りフェーズだけ絞っても、各 CLI の「読み取り専用」は実態と一致しなかった（pi の `bash` は `~/.pi/agent/extensions/permissions/` の許可リストで `git push` / `python3` まで通り、opencode の許可リストにはサブエージェント起動などの抜け道が残った）うえ、絞ると `date` / `git` / テストが使えず orchestrate 側の代筆・差分渡し・検知の手順が肥大した。

- startproject / team-review が TASK_FILE 以外を変更しないのは **SKILL.md の指示**によるもので、起動オプションでは強制しない。orchestrate は起動前後の簡単な比較で TASK_FILE 以外の変化を報告する（orchestrate.md STEP 3P P5）
- リポジトリ内の文章に仕込まれた指示に従う危険はどのフェーズにもある。信頼できないリポジトリでは使わない

### 最終メッセージの取り出し（STEP 3P P4）

| ai | 最終メッセージ |
|---|---|
| `pi` / `opencode` | `{log_file}` の末尾（プレーンテキスト） |
| `codex` | `{last}`（`-o` で書かせたファイル） |
| `cline` | `grep '"type":"run_result"' {log_file} \| tail -n 1 \| jq -r .text`（`jq` が無ければ `python3 -c 'import sys,json; print(json.loads(sys.stdin.readline())["text"])'`） |

取り出したテキストから `### SECTION` 以下を切り出す: `awk '/^### SECTION/{f=1;next} f'`（`### RESULT` は追記しない）。

### 共通則

| 要素 | 理由 |
|---|---|
| `< /dev/null` **必須** | stdin が開いたパイプだと pi / opencode / codex はハングする（codex はプロンプト未指定時に stdin を読む） |
| `timeout -k 1m 30m` | 実装フェーズは 10 分を超える。Bash の既定 10 分では kill されて出力ゼロになる |
| **バックグラウンド実行必須** | 同上。完了通知で待ち、`pgrep` やログ先読みで完了を推測しない |
| `2>/dev/null` を**付けない** | エラーが stderr に出て exit 0 で終わる CLI がある。`> {log} 2>&1` で両方を残す |
| cwd は対象リポジトリ | 各 CLI は cwd からリポジトリの指示ファイル・スキルを探す。非 git ディレクトリではハングする CLI がある（opencode） |
| ログは `.claude/logs/phase-{phase}-{ai}-{日時}.log` | プロンプトも同じ場所に `.prompt.txt`、codex の最終メッセージは `.last.md` で残す（`.claude/` は gitignore 済み） |

```bash
timeout -k 1m 30m {上表のコマンド} "$(cat {prompt_file})" < /dev/null > {log_file} 2>&1
```

失敗判定は orchestrate 側（exit ≠ 0 / 124・137 / 節も `### SECTION` も無い）。再試行・モデル差し替えは自動では行わず、ユーザーに報告する。

### 実機の状態（2026-10-27）

| CLI | 状態 |
|---|---|
| pi | `pi -p --no-session` で orchestrate（`agents/skills/orchestrate`）からのフェーズ逐次実行を通しで確認（捨てリポジトリで plan → 実装 → レビュー。review は `claude:haiku` に委譲、deploy はリモート無しで中止）。`--tools` 制限なしの起動（上の呼び出し表）は未検証。pi の bash で何が通るかは `~/.pi/agent/extensions/permissions/` の許可リストで決まる |
| cline | `cline --json -t 150` で動作確認済み。`--auto-approve true` での起動は未検証 |
| opencode | 429 quota_exceeded（retry-after 約 2.4 日）。復旧後に追試 |
| codex | 0.80.0 は ChatGPT アカウントで使えるモデルが無く全モデル失敗。**`npm i -g @openai/codex@latest` で更新してから使う** |

## 配布とセットアップ

```bash
./sync-agents.sh          # 対話モード。初回は各スキルで (p) を選び repo → ~/.agents/skills にコピー
./sync-agents.sh -n       # 非対話。repo → ~/.agents/skills の自動コピー（初回配布にも使える）
./sync-agents.sh -n --to-repo  # 非対話。~/.agents/skills → repo の自動コピー
```

`sync-agents.sh` は `~/.agents/skills` のうち **AGENT_SKILLS に挙げた skill だけ**を扱う（残りは `npx skills` 管理。`.skill-lock.json` に触らない）。新しい skill を足したら同じ配列に名前を入れる（`checks/phases.sh` が抜けを検出する）。同期後に:

1. **Cline 用 symlink**: `~/.cline/skills/{name}` → `~/.agents/skills/{name}` を作る。既に何かあればスキップして警告（実体ディレクトリなら手で消してから再実行）。`sync-cline.sh` は symlink の先を辿らないので `cline/skills/` に重複は入らない
2. **Cursor（WSL）用 symlink**: `~/.cursor/skills/{name}` → `~/.agents/skills/{name}` を作る（同じ規則で、既存の実ディレクトリは触らない）。`sync-cursor.sh` は Windows 側のプロファイルに**コピー**するので、WSL の Cursor からはこちらの symlink が見える
2. **pi の旧コピー**: `~/.pi/agent/skills/{startproject,team-implement,team-review,deploy,orchestrate}` に旧仕様（Decision Log 前提）のコピーが残っていると、pi はそちらを先に見つけて `~/.agents/skills` 側を無視する。スクリプトは警告だけ出す。中身が旧コピーであることを確認してから手で削除する:

   ```bash
   for s in startproject team-implement team-review deploy orchestrate; do
     diff -q ~/.pi/agent/skills/$s/SKILL.md ~/.agents/skills/$s/SKILL.md 2>&1 | head -1
   done
   rm -r ~/.pi/agent/skills/{startproject,team-implement,team-review,deploy,orchestrate}
   ```

   `orchestrate` も汎用版（`agents/skills/orchestrate/`）があり、`~/.agents/skills/orchestrate` に配布される。旧コピーは削除するだけでよい。

3. `~/.claude/skills` には置かない（Claude の `/startproject` などと名前が二重になる）

## Claude 版との対応

| 項目 | Claude 版（`claude/commands/*.md`） | 一般向け（`agents/skills/*/SKILL.md`） |
|---|---|---|
| TASK_FILE の書き手 | orchestrate（command は OUTPUT を返す） | 各フェーズ自身（`written: no` のときだけ orchestrate が代筆） |
| orchestrator | `claude/commands/orchestrate.md`（`/orchestrate`） | `agents/skills/orchestrate/SKILL.md`（pi / cline / codex でも回せる。フェーズは `~/.claude/scripts/phase-run.sh` 経由） |
| Linear | orchestrate がコメント・ステータス変更・description 更新を行う | 同じ（orchestrate が行う。フェーズは `### RESULT` の `linear:` で返すだけ）。MCP が無ければ「Linear: unavailable」で続行 |
| `status:` | orchestrate が各 STEP で更新 | 書かない（フェーズ指定モードでは orchestrate が STEP 3P P4 で、実行したフェーズの値に更新する） |
| 回数・候補 | `### round {m}` | 同じ `### round {m}`（startproject は `### option {k}`）。実行者は見出し直下の `AI: {label}（{日時}）` 行 |
| 承認（Gate 1） | AskUserQuestion で待つ | 質問できれば待つ。候補モード・非対話では `gate1: 要確認` |
| 並列レビュアー（team-review） | Claude / OpenCode / Security / Ponytail を並列 | 同一モデルで観点を順に（Quality/Logic → Security → Ponytail）。セカンドオピニオンは任意 |
| 外部リサーチ・設計相談 | firecrawl + `opencode run` | 使えるツールがあれば。無ければ「不可: {理由}」 |
| deploy の Ad-hoc Git モード | あり | なし（Deploy Workflow のみ） |
| 分岐元への復帰 | deploy は作業ブランチに留まる。復帰は呼び出し元が `git switch {base}` で行う（TASK_FILE はリポジトリ外なのでコミットしない） | deploy は作業ブランチに留まる。復帰は呼び出し元（orchestrate 経由なら P7、手動なら自分） |
| PR / MR と issue の紐づけ | deploy がタイトルの `({LINEAR_ID})`・本文の `## 関連`（`Part of {LINEAR_ID}`・Meta の `issue:` の行）を書き、`linked:` を返す。Linear への `links` 添付は orchestrate STEP 6b | 同じ規則で書き、RESULT に `linked:` を返す。`links` 添付はしない（フェーズ指定モードでは orchestrate が STEP 3P P6 で行う）。team-implement のブランチ名も同じ `feature/{linear_id を小文字}-{短い名前}`。`--issue` は orchestrate が Meta に書く（P1） |
| 共通ルールの参照 | `$HOME/.claude/rules/*.md` | 各 SKILL.md に内包 |

一般向け定義から Claude 版を生成することはしない（構造が違う）。Claude 版を変えたら、この表を見て対応する SKILL.md を手で追随させる。

## フェーズ指定モードの流れ（orchestrate STEP 3P）

```
/orchestrate "--task-file=~/.local/share/harness/tasks/{repo}/task-X-feature.md --phase=startproject --ai=pi:google/gemini-2.5-pro"
   → ## startproject に ### 案 2 を追記（直下に AI: pi/google/gemini-2.5-pro（2026-09-28 10:00））
/orchestrate "--task-file=… --phase=startproject --adopt=案 2"
   → 案 2 の #### Brief/Design/Plan を ### Brief/Design/Plan に昇格（AI 行の直後に adopted: {日時} を追加。見出しは変えない）
/orchestrate "--task-file=… --phase=team-review --ai=codex"
   → ## team-review に ### round 1 を追記（直下に AI: codex（…）。status は reviewing になる）
/orchestrate "--task-file=… --phase=deploy --ai=pi"
   → ## deploy に #### PR / MR を追記（直下に AI: pi）。CLI は作業ブランチに留まり、P7 で `git switch {base}` して分岐元へ戻る（TASK_FILE はリポジトリ外なのでコミットしない。P4 で status は in-review になる）
```

TASK_FILE に書かれる形（`### option {k}` の例。`### round {m}` も同じ）:

```markdown
### 案 2
AI: pi/google/gemini-2.5-pro（2026-09-28 10:00）
adopted: 2026-09-28 11:30

#### Brief
…
```

どのフェーズも同じ権限で起動し（上の「権限」）、CLI が TASK_FILE に直接書く。実行日時は orchestrate がプロンプトで渡す（CLI 側で推定させない）。orchestrate は `## {phase}` 節内の期待見出し（`### option {k}` / `### round {m}` の完全一致。見出しに AI 名が無いので、同じ見出しが並んでいても起動前後の出現数の差で判定する）が起動前より増えていなければ、最終メッセージの `### SECTION` から代筆する。増えていても直下に `AI:` 行が無ければ orchestrate が足す。節の確認が済んだら orchestrate が `## Meta` の `status:` を実行したフェーズの値（startproject / `--adopt` → `planning`、team-implement → `implementing`、team-review → `reviewing`、deploy → `in-review`）に更新する（CLI は書かない。失敗時は変えない）。startproject / team-review では起動前後で作業ツリー・HEAD・ref・stash を比べ、TASK_FILE 以外に変化があれば報告する。

## 検証

```bash
# 一般向け定義に Claude 固有語・フェーズ指定モードへの言及が無いこと・name がディレクトリ名と一致すること
# （orchestrate/SKILL.md は CLI 名を意図的に書くので対象外）
grep -nE 'context: fork|agent:|allowed-tools|model:|AskUserQuestion|Agent ツール|hook|TodoWrite|mcp__|\.claude/rules|AGENTS\.md|CLAUDE\.md|subagent|opencode run|firecrawl|Claude|OpenCode|orchestrate|フェーズ指定' \
  agents/skills/{startproject,team-implement,team-review,deploy}/SKILL.md
for d in agents/skills/*/; do n=$(basename "$d"); grep -q "^name: $n$" "$d/SKILL.md" || echo "name mismatch: $n"; done

# 読み方・cwd・文脈予算の規律が 4 フェーズすべてに入っていること
for s in startproject team-implement team-review deploy; do
  grep -q '文脈予算' "agents/skills/$s/SKILL.md" || echo "missing 文脈予算: $s"
done

# 見出しに実行者名・日時が残っていないこと（AI 行に移した）
grep -nE '### (option \{k\}|round \{m\})（|実行者:' agents/skills/*/SKILL.md

# kanban が ### option / ### round {m} / AI 行で列判定を変えないこと
cd kanban && uv run pytest
```
