#!/usr/bin/env python3
"""harness-daily — その日のセッションと命令を突き合わせて振り返る。

読むもの（すべて読み取り専用）:
  ~/.claude/projects/*/*.jsonl        Claude Code の transcript（親も子も）
  ~/.pi/agent/sessions/*/*.jsonl      pi のセッション
  ~/.codex/sessions/**/*.jsonl        Codex のセッション
  ~/.cursor/chats/*/*/store.db        Cursor のチャット（SQLite）
  ~/.cache/harness/herdr-*/、locks     harness が残した記録（誰がいつ立てたか）

出すもの:
  ・セッション一覧（誰が: PM / manager / orchestrator、何をしたか: orchestrate / architect / consult）
  ・誰が誰を起こしたか（harness の記録から。PM が Cursor でも出る）
  ・失敗したコマンド
  ・役割の逸脱（PM / manager / orchestrator が実行したが、本来は子に渡すべきもの）
  ・指示フローの効率（委譲比率、ensure/delegate/external-ask の回数、繰り返し）
  ・トークンとコスト（モデル別の input / キャッシュ率 / output / $、コスト上位のセッション）
  ・残骸（記録・worktree・ロック）

使い方:
  harness-daily.py                 今日（JST）
  harness-daily.py --date 2026-11-18
  harness-daily.py --days 7        今日を含む 7 日
  harness-daily.py --repo nanco-next
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sqlite3
import subprocess
import sys
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

JST = timezone(timedelta(hours=9))
HOME = Path.home()
WORKTREE_MARK = '/.herdr/worktrees/'

# worktree は ~/.herdr/worktrees の下だけにあるとは限らない（~/src/<repo>-<task> に
# 作られたものもある）。パスの文字列ではなく git の印で判定する: linked worktree は
# .git が「ファイル」、通常の clone は「ディレクトリ」。
_WORKTREE_MEMO: dict[str, bool] = {}


def is_linked_worktree(path: str) -> bool:
    if not path:
        return False
    start = os.path.abspath(path)
    if start in _WORKTREE_MEMO:
        return _WORKTREE_MEMO[start]
    cur, verdict = start, False
    while True:
        git = os.path.join(cur, '.git')
        if os.path.isfile(git):
            verdict = True
            break
        if os.path.isdir(git):
            break
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    _WORKTREE_MEMO[start] = verdict
    return verdict

# 親が自分でやってはいけない（子に渡すべき）コマンドの目安
CHILD_WORK = [
    (re.compile(r'\b(pnpm|npm|yarn|bun)\s+(run\s+)?(test|build|lint|type-?check)\b'), 'テスト/ビルド/lint'),
    (re.compile(r'\b(pytest|go\s+test|cargo\s+test|swift\s+test|flutter\s+test|mvn\s+test|gradle\s+test)\b'), 'テスト'),
    (re.compile(r'\b(tsc|eslint|biome|ruff|prettier)\b'), 'lint/format'),
    (re.compile(r'\bgit\s+(commit|push|merge|rebase)\b'), 'git 書き込み'),
    (re.compile(r'\b(gh|glab)\s+(pr|mr)\s+create\b'), 'PR/MR 作成'),
    (re.compile(r'\b(docker|docker-compose|make)\b'), '重いビルド'),
]
EDIT_TOOLS = {'Edit', 'Write', 'MultiEdit', 'NotebookEdit', 'edit', 'write', 'apply_patch'}

# 文章の下書き（draft.sh）と、外に残る文書を書く操作。下書きを使ったかを測るため。
# 下書きはコマンド文字列では数えない（heredoc の中の用例と、実際の実行が同じ形に見える）。
# `draft.sh` が書いたファイル（`$TMPDIR/draft-<kind>-<YYYYmmdd-HHMMSS>.md`）を実行の証拠にする。
DRAFT_KINDS = ('pr', 'comment', 'commit', 'section', 'reply')
RESEARCH_OPS = [(re.compile(r'(?:consult|external-ask)\.sh[^\n]*--to\s+(?:agy|pi)'), 'gemini 研究')]
OUTWARD_OPS = [
    (re.compile(r'^\[mcp__\w+__save_comment\]'), 'Linear コメント'),
    (re.compile(r'^\[mcp__\w+__(save_issue|create_issue)\]'), 'Linear issue'),
    (re.compile(r'^\[mcp__\w+__(save_document|update_page)\]'), 'Notion'),
    (re.compile(r'\bglab\s+mr\s+(create|note|update)'), 'MR 本文/コメント'),
    (re.compile(r'\bgh\s+pr\s+(create|comment|edit)'), 'PR 本文/コメント'),
    (re.compile(r'\bgit\s+commit\b'), 'コミットメッセージ'),
]
DELEGATE_CMDS = [
    ('herdr-agent.sh ensure', 'ensure'),
    ('herdr-agent.sh delegate', 'delegate'),
    ('external-ask.sh', 'external-ask'),
    ('orchestrate-parallel.sh', 'parallel'),
    ('phase-run.sh', 'phase'),
]


# ─── トークンとコスト ────────────────────────────────────────────────────────
# 3 つの CLI で書き方が違うので、まず 1 つの形に正規化する:
#   fresh = キャッシュされずに課金された入力
#   read  = キャッシュから読んだ入力 / write = キャッシュに書いた入力
#   billed = fresh + read + write（画面に出る「再送込みの input」）
# Claude と pi の `input` は fresh だけ、Codex の `input_tokens` はキャッシュ分を
# 含む（引くと fresh）。Claude は 1 応答を複数行に分けて書くので、`message.id` で
# 重複を落とさないと 1.3 倍に膨らむ（2026-12-14 の実測: 18 行 / 13 応答）。
# $ は各ツールが記録した額を優先し（Claude の cost-state / pi の usage.cost）、
# 記録が無い Codex だけ ~/.pi/agent/models-store.json のリスト価格で計算する。


class Usage:
    """1 モデル分のトークン量。"""

    __slots__ = ('reqs', 'fresh', 'read', 'write', 'out', 'peak')

    def __init__(self):
        self.reqs = 0
        self.fresh = 0
        self.read = 0
        self.write = 0
        # thinking / reasoning は output に含まれるので、別には持たない
        self.out = 0
        # 1 リクエストの最大 input（価格の段と、窓に対してどれだけ使ったかの目安）
        self.peak = 0

    @property
    def billed(self) -> int:
        return self.fresh + self.read + self.write

    @property
    def cache_rate(self) -> float:
        return self.read * 100.0 / self.billed if self.billed else 0.0


class UsageBook:
    """1 セッション分。モデル別に積み、記録された $ を 1 つ持つ。"""

    def __init__(self):
        self.by_model: dict[str, Usage] = {}
        self.recorded_cost: float | None = None
        # Claude cost-state のモデル別 costUSD（Claude Code 自身の計算）
        self.recorded_by_model: dict[str, float] = {}
        self._seen: set[str] = set()

    def add(self, model: str, fresh=0, read=0, write=0, out=0,
            peak=None, msg_id: str | None = None) -> bool:
        """1 リクエストぶんを足す。同じ msg_id を 2 度目に渡されたら何もしない。"""
        if msg_id:
            if msg_id in self._seen:
                return False
            self._seen.add(msg_id)
        u = self.by_model.setdefault(model or '(不明)', Usage())
        u.reqs += 1
        u.fresh += fresh
        u.read += read
        u.write += write
        u.out += out
        size = fresh + read + write if peak is None else peak
        u.peak = max(u.peak, size)
        return True

    def main_model(self) -> str:
        if not self.by_model:
            return ''
        return max(self.by_model.items(), key=lambda kv: kv[1].billed)[0]

    def cost(self) -> float | None:
        """記録があればその額。無ければリスト価格で計算（1 つでも不明なら None）。"""
        if self.recorded_cost is not None:
            return self.recorded_cost
        total = 0.0
        for model, u in self.by_model.items():
            c = price_cost(model, u)
            if c is None:
                return None
            total += c
        return total

    def model_cost(self, model: str) -> float | None:
        u = self.by_model.get(model)
        if u is None:
            return None
        if model in self.recorded_by_model:
            return self.recorded_by_model[model]
        # 1 モデルだけのセッションなら、記録された合計がこのモデルの額になる
        if self.recorded_cost is not None and len(self.by_model) == 1:
            return self.recorded_cost
        return price_cost(model, u)


_PRICES: dict[str, dict] | None = None


def prices() -> dict[str, dict]:
    """pi のモデル定義（models-store.json）からリスト価格を読む。無ければ空。"""
    global _PRICES
    if _PRICES is not None:
        return _PRICES
    _PRICES = {}
    try:
        raw = json.loads((HOME / '.pi/agent/models-store.json').read_text(encoding='utf-8'))
    except Exception:
        return _PRICES

    def walk(node) -> None:
        if isinstance(node, dict):
            cost = node.get('cost')
            if node.get('id') and isinstance(cost, dict) and 'input' in cost:
                _PRICES.setdefault(str(node['id']), cost)
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for v in node:
                walk(v)

    walk(raw)
    return _PRICES


def price_cost(model: str, u: Usage) -> float | None:
    """リスト価格（$ / 1M トークン）。段（272k 超など）は 1 リクエストの大きさで選ぶ。"""
    p = prices().get(model)
    if not p:
        return None
    for tier in p.get('tiers') or []:
        if u.peak > tier.get('inputTokensAbove', 0):
            p = {**p, **{k: v for k, v in tier.items() if k != 'inputTokensAbove'}}
    return (
        u.fresh * p.get('input', 0)
        + u.read * p.get('cacheRead', 0)
        + u.write * p.get('cacheWrite', 0)
        + u.out * p.get('output', 0)
    ) / 1_000_000


def human(n: float) -> str:
    if n >= 1_000_000_000:
        return f'{n / 1_000_000_000:.2f}B'
    if n >= 1_000_000:
        return f'{n / 1_000_000:.2f}M'
    if n >= 1_000:
        return f'{n / 1_000:.0f}k'
    return f'{n:.0f}'


class Session:
    def __init__(self, source: str, sid: str, cwd: str, start: datetime):
        self.source = source
        self.sid = sid
        self.cwd = cwd or ''
        self.start = start
        self.cmds: list[dict] = []
        self.usage = UsageBook()
        # harness の記録から引いた名前と役割（名前が無ければコマンドから推定）
        self.name = ''
        self.role = ''
        self.role_inferred = False
        # harness の記録から名前を引けたか（引けていない子は手で起こした扱い）
        self.recorded = False
        # 記録にある仕事の種別（orchestrate | architect | consult）。無ければ空
        self.work = ''

    @property
    def label(self) -> str:
        if not self.cwd:
            return '(cwd 不明)'
        if WORKTREE_MARK in self.cwd:
            return str(Path(self.cwd).relative_to(self.cwd.split(WORKTREE_MARK)[0])).strip()
        if is_linked_worktree(self.cwd):
            # ~/src/<repo>-<task> のように herdr の外に切られた worktree
            return self.short_cwd
        return self.cwd

    @property
    def short_cwd(self) -> str:
        c = self.cwd.replace(str(HOME), '~')
        # pi のセッションは slug を復元しているだけなので、先頭を ~/ に寄せる
        if c.startswith('/home-dev-'):
            c = '~/' + c[len('/home-dev-'):]
        return c


def to_jst(ts) -> datetime | None:
    if ts is None:
        return None
    if isinstance(ts, (int, float)):
        v = ts / 1000 if ts > 10**11 else ts
        return datetime.fromtimestamp(v, JST)
    s = str(ts).replace('Z', '+00:00')
    try:
        d = datetime.fromisoformat(s)
    except ValueError:
        return None
    if d.tzinfo is None:
        d = d.replace(tzinfo=timezone.utc)
    return d.astimezone(JST)


def add_cmd(sess: Session, ts, name: str, command: str, exit_code=None, failed=False):
    sess.cmds.append(
        {
            'ts': to_jst(ts),
            'tool': name,
            'cmd': command,
            'exit': exit_code,
            'failed': failed,
        }
    )


# ─── Claude ──────────────────────────────────────────────────────────────────
def load_claude(since: datetime, until: datetime) -> list[Session]:
    out: list[Session] = []
    for path in glob.glob(str(HOME / '.claude/projects/*/*.jsonl')):
        if datetime.fromtimestamp(os.path.getmtime(path), JST) < since:
            continue
        sess = None
        pending: dict[str, dict] = {}
        cost_state = None
        try:
            fh = open(path, encoding='utf-8', errors='ignore')
        except OSError:
            continue
        for line in fh:
            try:
                o = json.loads(line)
            except Exception:
                continue
            if o.get('type') == 'cost-state':
                # タイムスタンプを持たない（セッション末尾に 1 回書かれる）ので、
                # 時刻の判定より先に取り出しておく。
                cost_state = o
                continue
            ts = to_jst(o.get('timestamp'))
            cwd = o.get('cwd') or ''
            sid = o.get('sessionId') or Path(path).stem
            if ts is None:
                # タイムスタンプの無い行（queue-operation など）はセッションの起点にしない
                continue
            if sess is None:
                if ts < since:
                    break
                if ts > until:
                    continue
                sess = Session('claude', sid, cwd, ts)
            if not (since <= ts <= until):
                continue
            if cwd and not sess.cwd:
                sess.cwd = cwd
            msg = o.get('message') or {}
            usage = msg.get('usage')
            if isinstance(usage, dict):
                sess.usage.add(
                    msg.get('model') or '(不明)',
                    fresh=usage.get('input_tokens') or 0,
                    read=usage.get('cache_read_input_tokens') or 0,
                    write=usage.get('cache_creation_input_tokens') or 0,
                    out=usage.get('output_tokens') or 0,
                    msg_id=msg.get('id') or o.get('uuid'),
                )
            content = msg.get('content')
            if not isinstance(content, list):
                continue
            for c in content:
                if not isinstance(c, dict):
                    continue
                if c.get('type') == 'tool_use':
                    name = c.get('name') or '?'
                    inp = c.get('input') or {}
                    cmd = inp.get('command') or inp.get('file_path') or inp.get('path') or ''
                    if name == 'Bash':
                        cmd = inp.get('command') or ''
                    elif name in EDIT_TOOLS:
                        cmd = f'[編集] {inp.get("file_path") or inp.get("path") or ""}'
                    elif name in ('Read', 'Grep', 'Glob'):
                        continue
                    else:
                        cmd = f'[{name}] {cmd}'
                    add_cmd(sess, ts, name, cmd)
                    if c.get('id'):
                        pending[c['id']] = sess.cmds[-1]
                elif c.get('type') == 'tool_result':
                    rec = pending.pop(c.get('tool_use_id'), None)
                    if rec is None:
                        continue
                    text = c.get('content')
                    if isinstance(text, list):
                        text = ' '.join(str(x.get('text', '')) for x in text if isinstance(x, dict))
                    text = str(text or '')
                    m = re.search(r'Exit code (\d+)', text)
                    if m:
                        rec['exit'] = int(m.group(1))
                        rec['failed'] = int(m.group(1)) != 0
                    elif c.get('is_error'):
                        rec['failed'] = True
        if sess and cost_state:
            cost = cost_state.get('totalCostUSD')
            if isinstance(cost, (int, float)):
                sess.usage.recorded_cost = float(cost)
            for name, mu in (cost_state.get('modelUsage') or {}).items():
                c = (mu or {}).get('costUSD')
                if isinstance(c, (int, float)):
                    sess.usage.recorded_by_model[name.split('[')[0]] = float(c)
        if sess and (sess.cmds or sess.usage.by_model):
            out.append(sess)
    return out


# ─── pi ──────────────────────────────────────────────────────────────────────
def load_pi(since: datetime, until: datetime) -> list[Session]:
    out: list[Session] = []
    for path in glob.glob(str(HOME / '.pi/agent/sessions/*/*.jsonl')):
        if datetime.fromtimestamp(os.path.getmtime(path), JST) < since:
            continue
        slug = Path(path).parent.name.strip('-').replace('--', '/')
        sess = None
        try:
            fh = open(path, encoding='utf-8', errors='ignore')
        except OSError:
            continue
        for line in fh:
            try:
                o = json.loads(line)
            except Exception:
                continue
            ts = to_jst(o.get('timestamp'))
            if ts and not (since <= ts <= until):
                continue
            if ts is None:
                continue
            if sess is None:
                if ts is None:
                    continue
                sess = Session('pi', Path(path).stem, '/' + slug, ts)
            msg = o.get('message') or {}
            usage = msg.get('usage')
            if isinstance(usage, dict):
                # pi は 1 応答ごとに自分の計算した $ も書く（input は fresh だけ）
                sess.usage.add(
                    msg.get('model') or '(不明)',
                    fresh=usage.get('input') or 0,
                    read=usage.get('cacheRead') or 0,
                    write=usage.get('cacheWrite') or 0,
                    out=usage.get('output') or 0,
                    msg_id=o.get('id'),
                )
                cost = (usage.get('cost') or {}).get('total')
                if isinstance(cost, (int, float)):
                    sess.usage.recorded_cost = (sess.usage.recorded_cost or 0.0) + float(cost)
            content = msg.get('content')
            if not isinstance(content, list):
                continue
            for c in content:
                if not isinstance(c, dict) or c.get('type') != 'toolCall':
                    continue
                name = c.get('name') or '?'
                args = c.get('arguments') or {}
                if name in ('bash', 'shell'):
                    add_cmd(sess, ts, name, args.get('command', ''))
                elif name in EDIT_TOOLS:
                    add_cmd(sess, ts, name, f'[編集] {args.get("path", "")}')
        if sess and (sess.cmds or sess.usage.by_model):
            out.append(sess)
    return out


# ─── Codex ───────────────────────────────────────────────────────────────────
def load_codex(since: datetime, until: datetime) -> list[Session]:
    out: list[Session] = []
    for path in glob.glob(str(HOME / '.codex/sessions/**/*.jsonl'), recursive=True):
        if datetime.fromtimestamp(os.path.getmtime(path), JST) < since:
            continue
        sess = None
        cwd = ''
        try:
            fh = open(path, encoding='utf-8', errors='ignore')
        except OSError:
            continue
        for line in fh:
            try:
                o = json.loads(line)
            except Exception:
                continue
            ts = to_jst(o.get('timestamp'))
            if ts and not (since <= ts <= until):
                continue
            t = o.get('type')
            if t == 'session_meta':
                p = o.get('payload') or {}
                cwd = p.get('cwd') or cwd
            if sess is None:
                if not ts:
                    continue
                sess = Session('codex', Path(path).stem, cwd, ts)
            payload = o.get('payload') or {}
            if t == 'token_usage_record':
                # Codex の input_tokens はキャッシュ分を含む。引くと fresh。
                u = payload.get('usage') or {}
                total_in = u.get('input_tokens') or 0
                cached = u.get('cached_input_tokens') or 0
                sess.usage.add(
                    payload.get('model') or '(不明)',
                    fresh=total_in - cached,
                    read=cached,
                    write=u.get('cache_write_input_tokens') or 0,
                    out=u.get('output_tokens') or 0,
                    peak=total_in,
                )
            item = payload.get('item') or {}
            if payload.get('type') in ('item_completed', 'item_started') and item.get('type') == 'CommandExecution':
                cmd = item.get('command')
                if isinstance(cmd, list):
                    cmd = ' '.join(str(x) for x in cmd[-1:]) if cmd else ''
                exit_code = item.get('exit_code')
                failed = exit_code not in (None, 0)
                add_cmd(sess, ts, 'shell', str(cmd or ''), exit_code, failed)
        if sess and (sess.cmds or sess.usage.by_model):
            out.append(sess)
    return out


# ─── Cursor ─────────────────────────────────────────────────────────────────
def load_cursor(since: datetime, until: datetime) -> list[Session]:
    out: list[Session] = []
    for db in glob.glob(str(HOME / '.cursor/chats/*/*/store.db')):
        chat = Path(db).parent
        try:
            meta = json.loads((chat / 'meta.json').read_text(encoding='utf-8'))
        except Exception:
            meta = {}
        start = to_jst(meta.get('createdAtMs'))
        end = to_jst(meta.get('updatedAtMs')) or start
        if not start:
            continue
        if end < since or start > until:
            continue
        sess = Session('cursor', chat.name, meta.get('cwd') or '', start)
        try:
            con = sqlite3.connect(f'file:{db}?mode=ro', uri=True)
            rows = list(con.execute('select payload from blobs'))
            con.close()
        except Exception:
            continue
        results = {}
        for (payload,) in rows:
            try:
                o = json.loads(payload)
            except Exception:
                continue
            if not isinstance(o, dict):
                continue
            content = o.get('content')
            if not isinstance(content, list):
                continue
            for part in content:
                if not isinstance(part, dict):
                    continue
                if part.get('type') == 'tool-call':
                    name = part.get('toolName') or '?'
                    args = part.get('args') or {}
                    if name.lower() in ('shell', 'bash', 'run_terminal_cmd', 'terminal'):
                        cmd = args.get('command') or args.get('cmd') or ''
                    elif name in EDIT_TOOLS:
                        cmd = f'[編集] {args.get("path") or args.get("file_path") or ""}'
                    elif name in ('Read', 'Grep', 'Glob', 'read_file', 'list_dir'):
                        continue
                    else:
                        cmd = f'[{name}] ' + json.dumps(args)[:120]
                    add_cmd(sess, end, name, str(cmd))
                    if part.get('toolCallId'):
                        results[part['toolCallId']] = sess.cmds[-1]
                elif part.get('type') == 'tool-result':
                    rec = results.get(part.get('toolCallId'))
                    if not rec:
                        continue
                    text = str(part.get('result') or '')
                    m = re.search(r'(?:exit code|Exit code)[:= ]+(\d+)', text)
                    if m:
                        rec['exit'] = int(m.group(1))
                        rec['failed'] = int(m.group(1)) != 0
                    elif re.search(r'\b(error|failed|FAIL)\b', text):
                        rec['failed'] = True
        if sess.cmds:
            out.append(sess)
    return out


# ─── 役割（誰が）と、子の分類（何をしたか） ───────────────────────────────────
# 親子は cwd で決まる（worktree の中かどうか）。だが manager は checkout にも
# worktree にも居るので、それでは「誰が何をしたか」にならない。harness の記録に
# 残っている名前から役割を引き、名前が無いセッションだけコマンドで推定する。
# 子（PM / manager / orchestrator 以外）は `worker` で一括りにせず、成果物で
# orchestrate（実装して PR まで）/ architect（設計）/ consult（調べて返す）に分ける。
ROLE_PM = 'PM'
ROLE_MANAGER = 'manager'
ROLE_ORCH = 'orchestrator'
ROLE_IMPLEMENT = 'orchestrate'
ROLE_DESIGN = 'architect'
ROLE_CONSULT = 'consult'
ROLE_NONE = '役割なし'
ROLE_ORDER = (
    ROLE_PM,
    ROLE_MANAGER,
    ROLE_ORCH,
    ROLE_IMPLEMENT,
    ROLE_DESIGN,
    ROLE_CONSULT,
    ROLE_NONE,
)
# 子の分類。記録が無くても成果物で決まる
CHILD_ROLES = (ROLE_IMPLEMENT, ROLE_DESIGN, ROLE_CONSULT)
# 記録の work（manager が決めた仕事の種別）→ 表に出す役割。orchestrate の子は進行役。
# 種別は manager が `herdr-agent.sh worker|ensure --work` で決め、記録に残る。
WORK_ROLE = {
    ROLE_IMPLEMENT: ROLE_ORCH,
    ROLE_DESIGN: ROLE_DESIGN,
    ROLE_CONSULT: ROLE_CONSULT,
}
# 自分で手を動かしてはいけない役割（逸脱を数える対象）
COORD_ROLES = (ROLE_PM, ROLE_MANAGER, ROLE_ORCH)
# 記録と cwd が一致するのは worktree のときだけ。checkout は一致しても別人のことがある。
ASK_RX = re.compile(r'herdr-agent\.sh\s+(?:manager|ask|inbox)\b')
DELEGATE_RX = re.compile(r'herdr-agent\.sh\s+(?:ensure|delegate)\b')
ORCH_RX = re.compile(r'(orchestrate-parallel\.sh|phase-run\.sh)')
# 子の分類の材料。外に出したもの（PR/MR・コミット）、コードの編集、設計文書、調べもの。
# `git merge-base` のような読み取りは数えない（動詞の直後は空白か末尾）
PR_WRITE_RX = re.compile(
    r'\b(gh|glab)\s+(pr|mr)\s+(create|merge)(?=\s|$)'
    r'|\bgit\s+(commit|push|merge|rebase)(?=\s|$)'
)
DESIGN_PATH_RX = re.compile(r'\.(md|mdx)$')
BUILD_RX = re.compile(
    r'(?:^|[;&|]|\n|--\s)\s*(?:pnpm|npm|yarn|bun)\b[^\n;&|]*?\b(?:test|build|lint|type-?check|exec|install)\b'
    r'|(?:^|[;&|]|\n)\s*(?:tsc|eslint|biome|ruff|prettier|pytest)\b'
    r'|(?:^|[;&|]|\n)\s*make\b'
    r'|(?:^|[;&|]|\n)\s*(?:go|cargo|swift|flutter|mvn|gradle)\s+(?:test|build)\b',
    re.M,
)
RESEARCH_RX = re.compile(r'\b(consult|external-ask)\.sh\b')
DESIGN_DIR = str(HOME / '.local/share/harness/tasks') + os.sep


def role_of_name(name: str) -> str:
    """名前から分かるのは「誰が」まで。子の分類（何をしたか）は名前では決めない。"""
    if name.startswith('pm-'):
        return ROLE_PM
    if name.startswith('manager-'):
        return ROLE_MANAGER
    if name.startswith('orchestrate-') or '-orch-' in name:
        return ROLE_ORCH
    if name.startswith('consult'):
        return ROLE_CONSULT
    return ''


NAME_IMPLEMENT_RX = re.compile(
    r'(impl|implement|feature|fix|patch|refactor|build|release|ship|mr\b)'
)
NAME_DESIGN_RX = re.compile(r'(design|architect|plan|spec|startproject|doc)')
NAME_CONSULT_RX = re.compile(
    r'(consult|analy|research|review|check|audit|secur|smoke|shot|explore|ask|inv)'
)


def kind_of_name(name: str) -> str:
    """transcript が無く記録だけのセッション（誰が誰を起こしたかの一覧）用の目安。"""
    coord = role_of_name(name)
    if coord:
        return coord
    if not name:
        return ''
    if NAME_IMPLEMENT_RX.search(name):
        return ROLE_IMPLEMENT
    if NAME_DESIGN_RX.search(name):
        return ROLE_DESIGN
    if NAME_CONSULT_RX.search(name):
        return ROLE_CONSULT
    return ''


def in_worktree(cwd: str) -> bool:
    return bool(cwd) and (WORKTREE_MARK in cwd or is_linked_worktree(cwd))


def work_kind(sess: Session) -> str:
    """子が残したものから「何をしたか」を決める。判断材料が無ければ '' を返す。"""
    edits = []
    for c in sess.cmds:
        if not c['cmd'].startswith('[編集]'):
            continue
        path = c['cmd'][len('[編集] '):].strip()
        if path and not path.startswith(('/tmp/', '/var/folders/')):
            edits.append(path)
    body = '\n'.join(str(c['cmd']) for c in sess.cmds)
    wrote_code = any(
        not DESIGN_PATH_RX.search(p) and not p.startswith(DESIGN_DIR) for p in edits
    )
    docs = [p for p in edits if DESIGN_PATH_RX.search(p) and not p.startswith(DESIGN_DIR)]
    if wrote_code:
        return ROLE_IMPLEMENT
    # 設計文書はコミットしていても architect。TASK_FILE だけの回はコミットを見て決める
    if docs:
        return ROLE_DESIGN
    if PR_WRITE_RX.search(body):
        return ROLE_IMPLEMENT
    if edits:
        return ROLE_DESIGN
    if RESEARCH_RX.search(body):
        return ROLE_CONSULT
    # コード編集を記録しない harness（Codex）は、worktree でビルドを回した時点で実装の子
    if in_worktree(sess.cwd) and BUILD_RX.search(body):
        return ROLE_IMPLEMENT
    if in_worktree(sess.cwd) and sess.cmds:
        return ROLE_CONSULT
    return ''


def role_from_commands(sess: Session) -> str:
    """記録の無いセッション（Cursor の PM など）を、やったことから分類する。"""
    # 記録に種別があれば、それが manager の決めた仕事。成果物で上書きしない
    if WORK_ROLE.get(sess.work):
        return WORK_ROLE[sess.work]
    body = '\n'.join(str(c['cmd']) for c in sess.cmds)
    if ASK_RX.search(body):
        return ROLE_PM
    if DELEGATE_RX.search(body):
        return ROLE_MANAGER
    kind, hint = work_kind(sess), kind_of_name(sess.name)
    # 実装まで進んだ子は、phase-run.sh を使っていても進行役ではなく実装の子。
    # だが進行役は checkout で動くので、worktree か名前が実装を指すときだけ。
    if kind == ROLE_IMPLEMENT and (hint == ROLE_IMPLEMENT or in_worktree(sess.cwd)):
        return ROLE_IMPLEMENT
    if ORCH_RX.search(body):
        return ROLE_ORCH
    return kind or hint or ROLE_NONE


def harness_records() -> list[dict]:
    """名前・cwd・作成時刻・種類（claude / pi / …）が残っている記録。

    閉じたセッションの記録は消えるので、その日のものでも見えないことはある。
    worktree のレジストリは checkout が消えるまで残る（cwd の一致で名前が決まる）。
    """
    out: list[dict] = []
    state = HOME / '.cache/harness'
    for d in ('herdr-agents', 'herdr-consult'):
        for path in glob.glob(str(state / d / '*.json')):
            try:
                o = json.loads(Path(path).read_text(encoding='utf-8'))
            except Exception:
                continue
            out.append(
                {
                    'name': str(o.get('agent') or Path(path).stem),
                    'cwd': str(o.get('repo') or ''),
                    'created': to_jst(o.get('created')),
                    'kind': str(o.get('kind') or ''),
                    'owner': str(o.get('owner') or ''),
                    'boss': str(o.get('boss') or ''),
                    'topology': str(o.get('topology') or ''),
                    'work': str(o.get('work') or ''),
                    'src': 'record',
                }
            )
    for path in glob.glob(str(state / 'herdr-worktrees' / '*.json')):
        try:
            o = json.loads(Path(path).read_text(encoding='utf-8'))
        except Exception:
            continue
        if not o.get('agent'):
            continue
        out.append(
            {
                'name': str(o['agent']),
                'cwd': str(o.get('path') or ''),
                'created': to_jst(o.get('created')),
                'kind': '',
                'owner': str(o.get('owner') or ''),
                'boss': '',
                'topology': 'worktree',
                'work': '',
                'src': 'worktree',
            }
        )
    return out


def assign_roles(sessions: list[Session], records: list[dict]) -> None:
    """worktree のパスが一致すれば、その checkout はそのセッションのものとして名前を引く。

    checkout（リポジトリ直下）は名前で結ばない。同じリポジトリで PM と manager が
    並行して動くので、cwd と時刻では取り違える（`docs/session-lifecycle.md`）。
    そこは、何をしたかで役割を決める。"""
    by_path: dict[str, list[dict]] = defaultdict(list)
    for r in records:
        if r['cwd']:
            by_path[os.path.realpath(r['cwd'])].append(r)

    for s in sessions:
        path = os.path.realpath(s.cwd) if s.cwd else ''
        if not path or not (WORKTREE_MARK in path or is_linked_worktree(path)):
            continue
        for r in by_path.get(path, []):
            if r['kind'] and r['kind'] != s.source:
                continue
            s.name = r['name']
            s.recorded = True
            s.work = r.get('work') or ''
            s.role = WORK_ROLE.get(s.work) or role_of_name(r['name'])
            if r['kind']:
                break

    for s in sessions:
        if not s.role:
            s.role = role_from_commands(s)
            s.role_inferred = True


def print_chain(records: list[dict], since: datetime, until: datetime, sessions: list[Session]) -> None:
    """その日に誰が誰を起こしたか。記録だけで組める（transcript の無い PM も出る）。

    種類は、同じ名前のセッションがあればその分類（コマンドから決めたもの）を使う。
    無ければ名前から読める目安。"""
    rows = [r for r in records if r['src'] == 'record' and r['created'] and since <= r['created'] <= until]
    if not rows:
        return
    kind_by_name: dict[str, str] = {}
    for s in sessions:
        if s.name:
            kind_by_name.setdefault(s.name, s.role)
    by_owner: dict[str, list[dict]] = defaultdict(list)
    for r in rows:
        by_owner[r['owner'] or '(記録なし)'].append(r)
    print('\n■ 誰が起こしたか（harness の記録、その日ぶん）')
    for owner in sorted(by_owner, key=lambda o: min(r['created'] for r in by_owner[o])):
        print(f"  {owner.replace('agent:', '')}")
        for r in sorted(by_owner[owner], key=lambda r: r['created']):
            boss = f" boss={r['boss'].replace('agent:', '')}" if r['boss'] else ''
            print(
                f"    {r['created']:%H:%M}  {r['name']:<26} "
                f"{(WORK_ROLE.get(r.get('work') or '') or kind_by_name.get(r['name']) or kind_of_name(r['name']) or '-'):<13}"
                f" {r['topology'] or '-':<9} {r['cwd'].replace(str(HOME), '~')}{boss}"
            )


# ─── 残骸 ────────────────────────────────────────────────────────────────────
def unmanaged_worktrees() -> list[str]:
    """~/.herdr/worktrees の外に切られた linked worktree（herdr-cleanup が拾えない）。"""
    root = str(HOME / '.herdr/worktrees')
    found = set()
    for pattern in ('src/*/.git', 'src/*/*/.git', 'test/*/.git'):
        for gitfile in glob.glob(str(HOME / pattern)):
            if not os.path.isfile(gitfile):
                continue
            path = os.path.dirname(gitfile)
            if path.startswith(root + os.sep):
                continue
            found.add(path)
    return sorted(found)


def leftovers() -> dict:
    state = HOME / '.cache/harness'
    locks = HOME / '.local/share/harness/locks'
    res = {'sessions': 0, 'worktrees': 0, 'locks': 0, 'unmanaged': [], 'locks_history': 0, 'locks_stale': 0}
    for d in ('herdr-agents', 'herdr-consult'):
        res['sessions'] += len(glob.glob(str(state / d / '*.json')))
    res['locks'] = len(glob.glob(str(locks / '*.lock')))
    # task-file.sh の lock は 9>$path.guard を flock の対象にする（0 バイト）。
    # release はリースだけ消すので、キーごとに 1 個溜まる。状態ではないが、
    # タスク数に比例して増えるので見えるようにしておく。
    guards = glob.glob(str(locks / '*.lock.guard'))
    res['locks_history'] = len(guards)
    res['locks_stale'] = sum(1 for g in guards if not os.path.exists(g[: -len('.guard')]))
    root = HOME / '.herdr/worktrees'
    for wt in glob.glob(str(root / '*' / '*')):
        res['worktrees'] += 1
    res['unmanaged'] = unmanaged_worktrees()
    return res


def herdr_children(since: datetime, until: datetime) -> list[str]:
    """その日に herdr で立てたセッション（PM が Cursor だとコマンドに残らないため）。"""
    out: list[str] = []
    state = HOME / '.cache/harness'
    for d in ('herdr-agents', 'herdr-consult'):
        for path in glob.glob(str(state / d / '*.json')):
            try:
                o = json.loads(Path(path).read_text(encoding='utf-8'))
            except Exception:
                continue
            ts = to_jst(o.get('created'))
            if ts is None or not (since <= ts <= until):
                continue
            out.append(str(o.get('agent') or Path(path).stem))
    return sorted(out)


def draft_files(since: datetime, until: datetime) -> Counter:
    """`draft.sh` がその日に書いた下書き（$TMPDIR/draft-<kind>-<ts>.md）。"""
    counts: Counter = Counter()
    seen = set()
    for base in {str(HOME / 'tmp'), '/tmp', os.environ.get('TMPDIR', '/tmp')}:
        if not base:
            continue
        for path in glob.glob(os.path.join(base, 'draft-*.md')):
            if path in seen:
                continue
            seen.add(path)
            parts = os.path.basename(path).split('-')
            kind = parts[1] if len(parts) > 2 else '?'
            if kind not in DRAFT_KINDS:
                continue
            ts = datetime.fromtimestamp(os.path.getmtime(path), JST)
            if since <= ts <= until:
                counts[kind] += 1
    return counts


def text_stats(sessions: list[Session]) -> Counter:
    """下書き（gemini）と、外に残る文書を書く操作の回数。"""
    counts: Counter = Counter()
    for s in sessions:
        for c in s.cmds:
            for rx, name in RESEARCH_OPS + OUTWARD_OPS:
                if rx.search(c['cmd']):
                    counts[name] += 1
                    break
    return counts


def usage_rows(sessions: list[Session]) -> dict:
    """モデル別の合計と、コスト上位のセッション。$ が分からないものは None のまま。"""
    models: dict[str, dict] = {}
    picked: list[dict] = []
    unknown = 0
    split = 0
    for s in sessions:
        book = s.usage
        if not book.by_model:
            continue
        main = book.main_model()
        # $ の記録に transcript と違うモデル（圧縮や切替の前の分）が入っているなら、
        # 額の大きい方をラベルにする。「sonnet が $76」と読ませない。
        label = main
        if book.recorded_by_model:
            top = max(book.recorded_by_model.items(), key=lambda kv: kv[1])[0]
            if top != main:
                label = top
                split += 1
        mine = book.by_model.get(label)
        reqs = mine.reqs if mine else sum(u.reqs for u in book.by_model.values())
        out = mine.out if mine else sum(u.out for u in book.by_model.values())
        cost = book.cost()
        if cost is None:
            unknown += 1
        picked.append(
            {'session': s, 'model': label, 'cost': cost, 'reqs': reqs,
             'cmds': len(s.cmds), 'out': out}
        )
        for model, u in book.by_model.items():
            row = models.setdefault(
                model,
                {'sessions': 0, 'reqs': 0, 'billed': 0, 'read': 0, 'out': 0,
                 'cost': 0.0, 'unknown': 0, 'cmds': 0},
            )
            row['sessions'] += 1
            row['reqs'] += u.reqs
            row['billed'] += u.billed
            row['read'] += u.read
            row['out'] += u.out
            # 手数はセッションの主モデルにだけ数える（同じセッションを二重に数えない）
            row['cmds'] += len(s.cmds) if model == main else 0
            c = book.model_cost(model)
            if c is None:
                row['unknown'] += 1
            else:
                row['cost'] += c
        # cost-state には transcript に 1 行も無いモデルの額が入ることがある（圧縮や
        # モデル切替の前）。落とすとモデル別の和が合計と合わなくなるので、行だけ作る。
        for model, c in book.recorded_by_model.items():
            if model in book.by_model:
                continue
            row = models.setdefault(
                model,
                {'sessions': 0, 'reqs': 0, 'billed': 0, 'read': 0, 'out': 0,
                 'cost': 0.0, 'unknown': 0, 'cmds': 0},
            )
            row['cost'] += c
            row['cost_only'] = True
    return {'models': models, 'sessions': picked, 'unknown': unknown, 'split': split}


def print_usage(rows: dict) -> None:
    """モデル別の消費と、どのセッションが使ったか。数字は記録のまま、推測はしない。"""
    models = rows['models']
    if not models:
        return
    print('\n■ トークンとコスト（transcript の usage。input はキャッシュ読みを含む。$ は記録された額、無ければリスト価格）')
    for model, r in sorted(models.items(), key=lambda kv: -kv[1]['billed'])[:8]:
        if not r['billed']:
            continue
        cache = r['read'] * 100.0 / r['billed'] if r['billed'] else 0.0
        money = f"${r['cost']:.2f}{'+' if r['unknown'] else ''}"
        if r['unknown'] == r['sessions'] and not r['cost']:
            money = '-'
        per = f"  ${r['cost'] / r['cmds']:.3f}/手" if r['cmds'] and not r['unknown'] else ''
        print(
            f'  {model[:24]:<24} {r["sessions"]:>3} セッション  {human(r["billed"]):>7} input'
            f'（cache {cache:.0f}%）  out {human(r["out"]):>6}  {money:>9}{per}'
        )
    if len(models) > 8:
        print(f'  … ほか {len(models) - 8} モデル')
    cost_only = [(m, r) for m, r in models.items() if not r['billed']]
    if cost_only:
        detail = ' / '.join(f'{m} ${r["cost"]:.2f}' for m, r in cost_only)
        print(f'  （$ だけ分かるモデル: {detail}）')
    split = rows.get('split')
    if split:
        print(f'  ※ {split} セッションは $ の記録に transcript と別のモデルを含む（圧縮や切替の前）')

    paid = [p for p in rows['sessions'] if p['cost'] is not None]
    paid.sort(key=lambda p: -p['cost'])
    if paid:
        print('  コスト上位のセッション:')
        for p in paid[:5]:
            s = p['session']
            print(
                f"    {s.start:%H:%M}  ${p['cost']:>6.2f}  {p['model'][:20]:<20} "
                f"req {p['reqs']:<3} 手 {p['cmds']:<3} out {human(p['out']):>6}  "
                f'{s.role:<12} {s.short_cwd}'
            )
    total = sum(p['cost'] for p in rows['sessions'] if p['cost'] is not None)
    tail = f'（$ 不明 {rows["unknown"]} セッションは tokens だけ）' if rows['unknown'] else ''
    notes = []
    if any(r['unknown'] for r in models.values()):
        notes.append('+ は一部のセッションだけ $ 不明')
    if abs(sum(r['cost'] for r in models.values()) - total) > 0.01:
        notes.append(f'モデル別の和は合計とずれる（{rows["split"]} セッションに transcript 外のモデルの額）')
    print(f'  合計 ${total:.2f}{tail}' + (f"  {' / '.join(notes)}" if notes else ''))
    thin = [
        (model, r) for model, r in models.items()
        if r['billed'] >= 100_000 and r['read'] * 100.0 / r['billed'] < 90
    ]
    if thin:
        detail = ' / '.join(
            f"{model} {r['read'] * 100.0 / r['billed']:.0f}%" for model, r in thin
        )
        print(f'  キャッシュ率が 90% 未満: {detail}（窓を詰めるか、コンテキストを削る）')


def window(date_arg: str | None, days: int) -> tuple[datetime, datetime, str]:
    """対象期間（JST）。days は date の日までを含む日数（--days 7 は直近 7 日）。"""
    if date_arg:
        day = datetime.strptime(date_arg, '%Y-%m-%d').replace(tzinfo=JST)
    else:
        day = datetime.now(JST).replace(hour=0, minute=0, second=0, microsecond=0)
    since = day - timedelta(days=days - 1)
    until = day + timedelta(days=1)
    label = f'{since:%Y-%m-%d}' if days == 1 else f'{since:%Y-%m-%d} 〜 {day:%Y-%m-%d}'
    return since, until, label


def main() -> int:
    ap = argparse.ArgumentParser(description='その日のセッション・コマンド・残骸をまとめる')
    ap.add_argument('--date', help='対象日（JST, YYYY-MM-DD）。既定は今日')
    ap.add_argument('--days', type=int, default=1, help='対象日までを含む日数（既定 1）')
    ap.add_argument('--repo', help='cwd にこの文字列を含むものだけ')
    args = ap.parse_args()

    since, until, label = window(args.date, args.days)

    sessions: list[Session] = []
    for loader in (load_claude, load_pi, load_codex, load_cursor):
        try:
            sessions.extend(loader(since, until))
        except Exception as exc:  # 壊れたログで全体を止めない
            print(f'warn: {loader.__name__} failed: {exc}', file=sys.stderr)

    if args.repo:
        sessions = [s for s in sessions if args.repo in s.cwd]
    sessions.sort(key=lambda s: s.start)

    print(f'=== harness-daily {label} ===')
    if not sessions:
        print('\nその日のセッションは見つかりませんでした（--date を変えるか --repo を外す）。')

    records = harness_records()
    assign_roles(sessions, records)
    by_role = {r: [s for s in sessions if s.role == r] for r in ROLE_ORDER}
    coord = [s for s in sessions if s.role in COORD_ROLES]
    children = [s for s in sessions if s.role in CHILD_ROLES]
    recorded_children = [s for s in children if s.recorded]
    all_cmds = [c for s in sessions for c in s.cmds]
    failed = [c for c in all_cmds if c['failed']]

    def owner_label(s: Session) -> str:
        return f"{s.role}{'?' if s.role_inferred else ''}"

    counts = ' / '.join(f'{r} {len(by_role[r])}' for r in ROLE_ORDER if by_role[r])
    print(f'\n■ セッション（{len(sessions)}） {counts or "なし"}')
    if any(s.role_inferred for s in sessions):
        print('  ※ 分類の末尾の ? = 実行したコマンドから推定したセッション')
    shown = sessions if len(sessions) <= 30 else sessions[:30]
    for s in shown:
        fails = sum(1 for c in s.cmds if c['failed'])
        name = f'{s.name} ' if s.name else ''
        print(
            f"  {owner_label(s):<13} {s.start:%m-%d %H:%M}  {s.source:<7}  {len(s.cmds):>4} cmds"
            f"  fail {fails:<3} {name}{s.short_cwd}"
        )
    if len(sessions) > len(shown):
        print(f'  … ほか {len(sessions) - len(shown)} セッション（--repo で絞るか、下の集計を見る）')

    print_chain(records, since, until, sessions)

    print(f'\n■ 失敗したコマンド（{len(failed)}）')
    owner_of = {id(c): s for s in sessions for c in s.cmds}
    for c in sorted(failed, key=lambda x: x['ts'] or since)[:30]:
        s = owner_of[id(c)]
        exit_part = f"exit {c['exit']}" if c['exit'] is not None else 'error'
        print(f"  {c['ts']:%H:%M}  {owner_label(s)} {s.source:<7} {exit_part:<8} {c['cmd'][:100]}")
    if len(failed) > 30:
        print(f'  … ほか {len(failed) - 30} 件')

    print('\n■ 役割の逸脱（PM / manager / orchestrator が自分でやった = 子に渡すべきもの）')
    violations = []
    for s in coord:
        for c in s.cmds:
            if c['cmd'].startswith('[編集]'):
                path = c['cmd'][len('[編集] '):].strip()
                # /tmp の依頼文・PR 本文、TASK_FILE などは PM の仕事なので除外
                if not path or path.startswith(('/tmp/', '/var/folders/')):
                    continue
                if '/.local/share/harness/' in path or '/.cache/harness/' in path:
                    continue
                violations.append((s, c, 'リポジトリの編集'))
                continue
            for rx, why in CHILD_WORK:
                if rx.search(c['cmd']):
                    violations.append((s, c, why))
                    break
    if not violations:
        print('  なし')
    else:
        grouped: dict[tuple[str, str, str], Counter] = defaultdict(Counter)
        first = {}
        for s, c, why in violations:
            key = (owner_label(s), s.source, s.short_cwd)
            grouped[key][why] += 1
            if key not in first:
                first[key] = c['ts']
        print(f'  {len(violations)} 件 / {len(grouped)} セッション')
        for (role, source, cwd), kinds_by_why in sorted(
            grouped.items(), key=lambda kv: -sum(kv[1].values())
        )[:15]:
            detail = ' / '.join(f'{w} {n}' for w, n in kinds_by_why.most_common())
            print(f"  {first[(role, source, cwd)]:%H:%M}  {role:<13} {source:<7} {detail:<32} {cwd}")

    print('\n■ 指示フローの効率')
    per_role = {r: sum(len(s.cmds) for s in by_role[r]) for r in ROLE_ORDER}
    total = sum(per_role.values())
    # 記録も worktree も無い子（手で起こしたセッション）は、委譲ではなく自分の分に数える
    loose_sessions = [s for s in children if not s.recorded and not in_worktree(s.cwd)]
    loose = sum(len(s.cmds) for s in loose_sessions)
    own = per_role[ROLE_PM] + per_role[ROLE_NONE] + loose
    ratio = ((total - own) / total * 100) if total else 0
    print(
        '  コマンド: '
        + ' / '.join(f'{r} {per_role[r]}' for r in ROLE_ORDER if per_role[r])
        + f'（委譲比率 {ratio:.0f}%）'
    )
    print('  委譲比率 = harness が記録した子（manager / orchestrator / 子の 3 分類）が実行した割合')
    if loose:
        print(f'  （記録も worktree も無く直接動いた子 {len(loose_sessions)} セッション {loose} コマンドは自分の分に数える）')
    kinds = Counter()
    for s in sessions:
        for c in s.cmds:
            for needle, name in DELEGATE_CMDS:
                if needle in c['cmd']:
                    kinds[name] += 1
                    break
    if kinds:
        print('  委譲の呼び出し: ' + ' / '.join(f'{k} ×{v}' for k, v in sorted(kinds.items())))
    else:
        print('  委譲の呼び出し: なし（自分で全部やっている可能性）')
    made = herdr_children(since, until)
    if made:
        print(f'  herdr で立てたセッション: {len(made)} 本（' + ', '.join(made[:4]) + ('…' if len(made) > 4 else '') + '）')
    elif not kinds and children:
        print('  子は居るが delegate / phase の記録が無い（PM が Cursor だとコマンドに残らない）')
    repeats = Counter(re.sub(r'\s+', ' ', c['cmd'])[:60] for c in all_cmds if not c['cmd'].startswith('['))
    hot = [(k, v) for k, v in repeats.most_common(5) if v >= 3]
    if hot:
        print('  繰り返し: ' + ', '.join(f'{k[:40]} ×{v}' for k, v in hot))
    if recorded_children:
        per = sorted(len(s.cmds) for s in recorded_children)
        print(
            '  子 1 セッションあたりのコマンド数（記録あり）: '
            f'中央 {per[len(per) // 2]} / 最大 {per[-1]}'
        )

    tstats = text_stats(sessions)
    drafts = draft_files(since, until)
    if tstats or drafts:
        n_drafts = sum(drafts.values())
        research = tstats.get('gemini 研究', 0)
        outward = sum(tstats.get(name, 0) for _, name in OUTWARD_OPS)
        detail_kind = ' / '.join(f'{k} {v}' for k, v in sorted(drafts.items()))
        print('\n■ 文章（下書き）')
        print(
            f'  gemini 下書き {n_drafts} 件'
            + (f'（{detail_kind}）' if detail_kind else '')
            + f' / 研究 {research} 件 / 対外文書の操作 {outward} 件'
        )
        detail = ' / '.join(f'{name} {tstats[name]}' for _, name in OUTWARD_OPS if tstats.get(name))
        if detail:
            print(f'  内訳: {detail}')
        if outward and not n_drafts:
            print('  → 下書きは `draft.sh --kind=…` に任せる（tool-routing.md「対外文書の下書き」）')
        elif n_drafts:
            ratio = min(100, round(n_drafts * 100 / max(outward, 1)))
            print(f'  下書き率 {ratio}%（対外文書 {outward} 操作に対して）')

    print_usage(usage_rows(sessions))

    res = leftovers()
    print('\n■ 残骸')
    line = f"  セッション記録 {res['sessions']} / worktree {res['worktrees']} / ロック {res['locks']}"
    if res['unmanaged']:
        line += f"（ほかに管理外 worktree {len(res['unmanaged'])}）"
    print(line)
    used = [
        p
        for p in res['unmanaged']
        if any(s.cwd == p or s.cwd.startswith(p + os.sep) for s in sessions)
    ]
    if used:
        print('  この日のセッションが使った管理外 worktree（~/.herdr/worktrees の外。cleanup の対象外）:')
        for path in used[:6]:
            print(f"    {path.replace(str(HOME), '~')}")
        if len(used) > 6:
            print(f"    … ほか {len(used) - 6} 本")
        print('  → 次は `git worktree add ~/.herdr/worktrees/{repo}/{branch}` に作る')
    if res['locks_history']:
        print(
            f"  ロック履歴 {res['locks_history']} キー（うち失効 {res['locks_stale']}）: "
            'flock 用の 0 バイト guard。消すのは *.lock が無く誰も握っていないものだけ'
        )
    print('  確認: ~/.claude/scripts/herdr-cleanup.sh --worktrees --all-owners')
    return 0


if __name__ == '__main__':
    sys.exit(main())
