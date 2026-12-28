---
name: team-review
description: Review phase of a task file workflow. Reads the task file's Brief, Design and latest team-implement entry, reviews the uncommitted changes on the work branch from Quality/Logic, Security and Ponytail viewpoints, runs tests or a browser check, and appends a PASS/FAIL entry to the team-review section. Use when asked to review an implementation recorded in a task file.
metadata:
  phase: team-review
  writes: "## team-review"
---

# team-review

レビューフェーズを担当。TASK_FILE の `## team-implement` に記録された実装を、作業ブランチ上の未コミット変更として読み、判定を `## team-review` に自分で書き込む。

**レビュー中はコードを変更しない。** 書くのは TASK_FILE の `## team-review` だけ。修正は差し戻し後に team-implement が行う。

### 独立レビュー（必須）

PASS を出すには、直近 `## team-implement` の `AI:` と**異なる** `--label` でレビューする（独立）。

- `--label` が無い / 実装者の `AI:` が無い / 同じモデル → 独立を証明できない
- 比較はラベルの**モデル部分**（最初の `/` 以降）で行う。CLI 名だけの違い（`codex/X` と `pi/X`）は独立とみなさない
- `--label` に `/` が無い（モデル部分が無い。例 `opencode2`）→ 独立を証明できない → BLOCKED
- 実装者の `AI:` に `/` が無い（モデル部分が無い。例 `opencode2`）→ 独立を証明できない → BLOCKED
- 独立が取れない → `**VERDICT: BLOCKED**` + `##### independent review unavailable`（理由）+ RESULT `verdict: BLOCKED`。PASS にしない
- 独立を救済できるのは**別ラベル（別モデル）**のセカンドオピニオンだけで、その結果を反映した場合だけ `reviewer:` にそのラベルを書く
- 同一モデルのセカンドオピニオンは取ってよいが `independent: no` のまま（PASS にできない。BLOCKED）。`reviewer:` には書かない
- BLOCKED は PASS でも FAIL でもない（deploy しない）

## Input

```
$ARGUMENTS: "{task description} --task-file={TASK_FILE} [--tier=XS|S|M|L|XL] [--linear-id={LINEAR_ID}] [--label={実行者名}]"
```

| 引数 | 説明 |
|---|---|
| `--task-file` | **必須。** 無ければ中止して報告する |
| `--tier` | 省略時は `## Meta` の `tier:`、それも無ければ S |
| `--linear-id` | 省略時は `## Meta` の `linear_id:`。無い／`NOLINEAR` なら Linear には投稿しない |
| `--label` | 実行者名（例 `{ai}/{model}`）。見出しの直下の `AI:` 行に書く。呼び出し元が付ける。直接呼ぶときは省略可 |

## 書き込み規約

- 書くのは `## team-review` の節だけ。`## Meta` の `status:` は**絶対に書かない**。`##` 見出しは増やさない（kanban が `##` 見出しで列を判定する。`###` 以下は自由）。`## team-review` の外には何も追記しない
- 既存の回は上書きしない。`## team-review` の**末尾**に追記する
- 見出しは `### round {m}`。見出しに実行者名や日時を入れない。`{m}` は `## team-implement` の最新回の番号（無ければ 1）。同じ m を別の実行者が再レビューしてよく、同じ見出しが既にあってもそのまま並べる（区別は次の `AI:` の行で付ける）
- `--label` があれば見出しの**すぐ下の行**（空行を挟まない）に `AI: {label}（{YYYY-MM-DD HH:MM}）` を書く。無ければこの行は書かない（自分の名前を推定して書かない）
- 節の中に「どの経路で・どのツールから実行されたか」の説明は書かない（実行者は `AI:` の行だけで示す）
- **FAIL でも必ず書く**（差し戻し履歴を残すため）
- 日時は `date '+%Y-%m-%d %H:%M'` の形式。呼び出し元がプロンプトで日時を渡していればその値を使い、無ければ `date` で取る（推定でつくらない）

## 対話・外部ツール

- ユーザーに質問できる環境なら質問してよい。できない（非対話実行）なら止まらず妥当な推定で続行し、置いた前提を節内に `#### assumptions (inferred)` として残す
- サブエージェント・ブラウザ・Linear 連携は「使えるなら使う、無ければ自分で行い、その旨を節に書く」
- 外部 AI にレビューを頼むときは `~/.agents/skills/external-review/SKILL.md` の手順を使う（`herdr-agent.sh ensure` で実装者と別ファミリのモデルを 1 つ立て、`ask --answer-file` で同期に受ける）。呼び出し方は `$HOME/.claude/rules/tool-routing.md`「external-review（独立レビュー）」。失敗したら `セカンドオピニオン不可: {理由}` と書き、別モデルに切り替えない
- Linear: 連携ツールがあれば `LINEAR_ID` にレビュー結果コメントを投稿し、無ければ投稿しない。Linear のステータスは変えない

---

## 事前準備

レビュー開始前に必ず以下を読む。

1. TASK_FILE の `## startproject` > `### Brief` — スコープ・成功基準
2. TASK_FILE の `## startproject` > `### Design` — 設計方針・意図
3. TASK_FILE の `## team-implement` の最新回 — 実装サマリー・申し送り事項（差し戻し後は前回の `## team-review` の critical / major 指摘が直っているかも確認する）
4. 変更ファイル一覧 — 作業ブランチ上の**未コミット**変更（team-implement はコミットしない）

```bash
git branch --show-current          # `## Meta` の branch: と違えば git switch {branch} してから
git status --porcelain
git diff                           # 追跡済みファイルの差分。未追跡ファイルは個別に読む
```

読み方・作業ディレクトリの規律:

- **ファイルは `grep -n` で位置を特定し、必要な範囲だけ読む。** `cat` / `sed` でファイル全体を文脈に流し込まない（`cat` をコマンド引数に使うのは許容）
- **コマンドは指定の作業ディレクトリから実行する。** 間違ったディレクトリで失敗しても `cd <dir> &&` を前置きして再実行せず、`git -C {repo}` か `cd {repo}` を 1 回行ってから続ける
- **文脈予算:** フェーズ実行は実行環境の既定窓に収める（窓を広げる指定をしない）。読む量が窓を超えそうなとき（目安 20 ファイル超 / 10 万トークン超）はモジュール単位に分割して読む

ブランチの切り替えは「レビュー中はコードを変更しない」の唯一の例外（レビュー対象を揃えるため）。未コミット変更があって切り替えられない場合は、stash や破棄をせず中止して報告する。

レビュー対象から除くもの（除いた旨と理由を節に書く）:

- TASK_FILE 自体
- スコープ外の未コミット変更（Brief の対象外のファイル。別タスクの持ち越し変更など）

変更の性質を判定する（複数該当可）:

| 性質 | 判定基準 | 検証方法 |
|---|---|---|
| ブラウザ表示系 | UI コンポーネント・CSS・レイアウト変更を含む | ブラウザで表示確認 |
| ロジック系 | ビジネスロジック・API・データ処理を含む | テスト実行 |

---

## STEP 1: コードレビュー（観点別・順次）

並列レビュアーは使わず、**同一モデルで観点を分けて順に**レビューする。tier で観点の数を切り替える。

| tier | 観点 |
|---|---|
| XS / S | Quality / Logic |
| M 以上 | Quality / Logic、Security、Ponytail |

各観点で、指摘を severity（critical / major / minor）付きで列挙する。

### Quality / Logic

変更ファイルを直接読み、正しさ・可読性・既存パターンとの整合・テストの妥当性を見る。

- Plan の手順が `- skip:` になっている場合は理由が書かれているかを見る（理由の無い skip は minor）

独立レビュー（別モデル）が取れないときの救済として、サブエージェント（別コンテキスト）が使えれば同じ観点のセカンドオピニオンを 1 回だけ取ってよい（同一モデルなので `independent: no` のまま。PASS にできない＝ BLOCKED。`reviewer:` には書かない）。変更内容が長いのでプロンプトはファイルに落として渡す。使えない・エラー・空返却なら再試行せず `##### second opinion` に「セカンドオピニオン不可: {理由}」と書く。

### Security（tier M 以上）

以下のチェックリストを変更コードに照合し、違反・懸念を severity 付きで列挙する。

- [ ] API キー・パスワード等の秘密情報がハードコードされていない（環境変数から取得）
- [ ] 外部入力（リクエスト・ファイル・環境変数）を検証している
- [ ] SQL は文字列連結でなくパラメータ化クエリ
- [ ] ユーザー入力を HTML に埋め込む前にエスケープしている（テンプレートの自動エスケープが有効）
- [ ] エラーメッセージが接続文字列・内部パスなど攻撃者に有用な情報を含まない（詳細はログへ）
- [ ] ログに秘密情報・個人情報を出していない
- [ ] 新しい依存はバージョンを固定している（`==`）。不要な依存を増やしていない

### Ponytail（tier M 以上）

`~/.agents/skills/ponytail-review/SKILL.md` の手順で変更をレビューする。差分だけでなく、変更が触るコード（呼び出し元・呼び先・テスト）まで読む。観点は 正しさ → 安全 → 想定負荷 → テスト → 速度 → lean（不要なコード）。想定負荷はリポジトリ（README・デプロイ設定）から読み、前提を節に書く。

指摘は同スキルの区分（Must fix / Should fix / Nice to have）のまま受け取り、次の severity に写す。

| ponytail の区分 | severity |
|---|---|
| Must fix（バグ・セキュリティ・データ喪失・想定負荷で壊れる） | critical（脆弱性・データ喪失）または major |
| Should fix（テストの無い危険なコード・実際の遅さ・重複・役割過多の関数・存在すべきでないコード） | major（バグ・設計問題）または minor |
| Nice to have（小さな高速化・短い書き方） | minor |

- 具体例（この入力・この状況でこの誤り）が付いた指摘だけ採用する。付いていない指摘は捨てる。スタイルの好みは書かない
- 過剰な複雑さ・重複・既存コードの再利用（旧 Simplify の観点）は lean で見る。**コードは書き換えない**（指摘のみ）
- `~/.agents/skills/ponytail-review/SKILL.md` が読めない環境では `npx skills add DietrichGebert/ponytail --skill ponytail-review -g` で導入する。導入できなければ `##### Ponytail` に「ponytail レビュー未実施: {理由}」と書き、この観点だけ落としてレビューを続ける（PASS / FAIL の判定は他の観点で行う）

---

## STEP 2: 統合

- 重複する指摘は 1 件にまとめ、severity を引き上げる
- 矛盾する指摘はより厳しい方を採用する
- minor 指摘はまとめて申し送り事項へ

---

## STEP 3: 動作検証

変更の性質に応じて実行する（両方該当なら両方）。

- **ブラウザ表示系:** 対象ページを開いて操作し、各状態を確認する。使うツールは問わない。ブラウザを操作できる環境でなければ「未実施: {理由}」と書く
- **見終わったら、自分が起動したものを閉じる（[MUST]）。** headless のブラウザ（`agent-browser close`）と、確認のために立てた dev サーバ（`next dev` / `pnpm dev` / `vite` など）は、このフェーズの終わりに必ず落とす。落とし忘れるとプロセスが 1 日残り、メモリを食い続ける（実際に 2026-12-23 は孤児の headless Chrome 23 本と `next dev` 8 本で RSS 18GB・swap 5.7GB が埋まっていた）。確認: `ss -ltnp | grep -E 'next|vite'` と `ps -eo pid,args | grep -c agent-browser/browsers` が自分の分について 0 になること。**閉じていないまま報告しない**
- **ロジック系:** プロジェクトのテストを実行し、新規実装に対応するテストがあるかも確認する。テストが無い・実行できない場合は「未実施: {理由}」と書く

XS は動作検証を省いてよい（「未実施: XS のため」と書く）。

---

## STEP 4: 判定

統合レビュー結果と動作検証結果をもとに判定する。

| severity | 定義 | 判定への影響 |
|---|---|---|
| critical | セキュリティ脆弱性・データ破損リスク・テスト失敗 | FAIL 確定 |
| major | バグ・大きな設計問題・表示崩れ | FAIL |
| minor | 改善提案・命名・スタイル・リファクタリング推奨 | PASS（申し送りとして記録） |

- **PASS** — 独立レビューが取れ、critical / major がゼロ
- **FAIL** — critical または major が 1 件以上
- **BLOCKED** — 独立レビューを証明できない（`--label` 無し / 実装者の `AI:` 無し / 実装者と同一）。FAIL ではない（差し戻さない）

---

## STEP 5: 書き込み

**[MUST]** TASK_FILE の `## team-review` の末尾に以下を追記する（FAIL でも必ず書く）。

```markdown
### round {m}
AI: {label}（{YYYY-MM-DD HH:MM}）

#### VERDICT: PASS / FAIL / BLOCKED

##### independent review unavailable
（BLOCKED のときのみ。理由を書く）

#### assumptions (inferred)
（非対話実行で推定した前提があるときのみ）

#### コードレビュー統合結果

##### Quality / Logic
- [severity] 指摘内容

##### second opinion
- [severity] 指摘内容（取れなかった場合は「セカンドオピニオン不可: {理由}」）

##### Security
- [severity] 指摘内容（tier M 未満では「対象外」）

##### Ponytail
- [severity] 指摘内容（ponytail の Must fix / Should fix / Nice to have を severity に写したもの。tier M 未満では「対象外」）

##### 統合サマリー
- 複数観点で共通の指摘（severity 引き上げ）
- 個別の指摘
- レビュー対象から除いたファイルとその理由

#### 動作検証結果

##### ブラウザ表示確認（該当時）
- 確認したページ・状態
- 問題点（あれば）／未実施: {理由}
- 起動したものの後始末: ブラウザ close 済み / dev サーバ停止済み（ポートと PID）

##### テスト実行結果（該当時）
- 実行コマンド
- 結果サマリー
- 失敗したテスト（あれば）

#### handover notes（minor）
- deploy フェーズへの注意点
- リファクタリング推奨（次タスクで対応）
```

**[MUST]** Linear 連携ツールがあれば `LINEAR_ID` に PASS / FAIL とサマリーをコメント投稿する（ステータスは変えない）。

コメントが 3 行以上になるなら、文面は `~/.claude/scripts/draft.sh --kind=reply` に下書きさせる（投稿は自分。返ってきた文面は事実・数値を照合してから使う）。指摘への返信を書くときも同じ。使ったら `AI:` に `文面: pi/<model>` を併記する。

---

## 最終メッセージ

必ずこの形で終える。TASK_FILE に書けなかった場合（サンドボックス等）は `written: no` とし、呼び出し元が `SECTION` の内容を代筆する。

```markdown
### RESULT
- phase: team-review
- task_file: {absolute path}
- written: yes | no (reason)
- section: `## team-review` > `### round {m}`
- linear: posted | not posted (reason)
- verdict: PASS | FAIL | BLOCKED
- reviewer: {label | none}
- independent: yes | no

### SECTION
{the section verbatim from its heading (### …); include it even when written: no}
```
