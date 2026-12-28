"""harness-daily — reconcile the day's sessions and commands into a retrospective.

Reads (all read-only):
  ~/.claude/projects/*/*.jsonl        Claude Code transcripts (parent and child)
  ~/.pi/agent/sessions/*/*.jsonl      pi sessions
  ~/.codex/sessions/**/*.jsonl        Codex sessions
  ~/.cursor/chats/*/*/store.db        Cursor chats (SQLite)
  ~/.cache/harness/herdr-*/, locks    harness records (who started what, when)

Reports:
  - Sessions (who: PM / manager / orchestrator; what: orchestrate / architect / consult)
  - Parentage (from harness records; works even when the PM is Cursor)
  - Failed commands
  - Role drift (PM / manager / orchestrator doing work meant for children)
  - Instruction-flow efficiency (delegation ratio, ensure/delegate/external-ask counts, repeats)
  - Tokens and cost (per-model input / cache rate / output / $, top sessions)
  - Leftovers (records, worktrees, locks)

Usage:
  harness-daily.py                 today (JST)
  harness-daily.py --date YYYY-MM-DD
  harness-daily.py --days 7        last 7 days including today
  harness-daily.py --repo NAME     filter by repository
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

# Worktrees do not only live under ~/.herdr/worktrees (some are under ~/src/<repo>-<task>).
# Detect by the git marker, not the path string: linked worktree .git is a file,
# a normal clone .git is a directory.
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

# Commands a parent should delegate to children instead of running itself
CHILD_WORK = [
    (re.compile(r'\b(pnpm|npm|yarn|bun)\s+(run\s+)?(test|build|lint|type-?check)\b'), 'test/build/lint'),
    (re.compile(r'\b(pytest|go\s+test|cargo\s+test|swift\s+test|flutter\s+test|mvn\s+test|gradle\s+test)\b'), 'tests'),
    (re.compile(r'\b(tsc|eslint|biome|ruff|prettier)\b'), 'lint/format'),
    (re.compile(r'\bgit\s+(commit|push|merge|rebase)\b'), 'git writes'),
    (re.compile(r'\b(gh|glab)\s+(pr|mr)\s+create\b'), 'PR/MR creation'),
    (re.compile(r'\b(docker|docker-compose|make)\b'), 'heavy builds'),
]
EDIT_TOOLS = {'Edit', 'Write', 'MultiEdit', 'NotebookEdit', 'edit', 'write', 'apply_patch'}

# Drafting (draft.sh) vs outward-document operations. Count drafts by the files
# draft.sh writes ($TMPDIR/draft-<kind>-<ts>.md), not by command strings.
DRAFT_KINDS = ('pr', 'comment', 'commit', 'section', 'reply')
RESEARCH_OPS = [(re.compile(r'(?:consult|external-ask)\.sh[^\n]*--to\s+(?:agy|pi)'), 'gemini research')]
OUTWARD_OPS = [
    (re.compile(r'^\[mcp__\w+__save_comment\]'), 'Linear comment'),
    (re.compile(r'^\[mcp__\w+__(save_issue|create_issue)\]'), 'Linear issue'),
    (re.compile(r'^\[mcp__\w+__(save_document|update_page)\]'), 'Notion'),
    (re.compile(r'\bglab\s+mr\s+(create|note|update)'), 'MR body/comment'),
    (re.compile(r'\bgh\s+pr\s+(create|comment|edit)'), 'PR body/comment'),
    (re.compile(r'\bgit\s+commit\b'), 'commit message'),
]
DELEGATE_CMDS = [
    ('herdr-agent.sh ensure', 'ensure'),
    ('herdr-agent.sh delegate', 'delegate'),
    ('external-ask.sh', 'external-ask'),
    ('orchestrate-parallel.sh', 'parallel'),
    ('phase-run.sh', 'phase'),
]


# --- Tokens and cost ---
# The three CLIs record differently; normalize into one shape:
#   fresh = uncached billed input
#   read  = cache-read input / write = cache-write input
#   billed = fresh + read + write
# Claude/pi `input` is fresh only; Codex `input_tokens` includes cache (subtract for fresh).
# Claude splits one response across lines, so dedupe by `message.id`.
# Prefer recorded $ (Claude cost-state / pi usage.cost); Codex uses models-store.json list prices.


class Usage:
    """Token usage for one model."""

    __slots__ = ('reqs', 'fresh', 'read', 'write', 'out', 'peak')

    def __init__(self):
        self.reqs = 0
        self.fresh = 0
        self.read = 0
        self.write = 0
        # thinking / reasoning is included in output; no separate counter
        self.out = 0
        # max input of one request (price tier and window usage)
        self.peak = 0

    @property
    def billed(self) -> int:
        return self.fresh + self.read + self.write

    @property
    def cache_rate(self) -> float:
        return self.read * 100.0 / self.billed if self.billed else 0.0


class UsageBook:
    """One session: accumulate per model and keep one recorded $ amount."""

    def __init__(self):
        self.by_model: dict[str, Usage] = {}
        self.recorded_cost: float | None = None
        # per-model costUSD from Claude cost-state (computed by Claude Code)
        self.recorded_by_model: dict[str, float] = {}
        self._seen: set[str] = set()

    def add(self, model: str, fresh=0, read=0, write=0, out=0,
            peak=None, msg_id: str | None = None) -> bool:
        """Add one request. Ignore a msg_id seen before."""
        if msg_id:
            if msg_id in self._seen:
                return False
            self._seen.add(msg_id)
        u = self.by_model.setdefault(model or '(unknown)', Usage())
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
        """Recorded amount if present, else compute from list prices (None if any unknown)."""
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
        # single-model session: recorded total belongs to this model
        if self.recorded_cost is not None and len(self.by_model) == 1:
            return self.recorded_cost
        return price_cost(model, u)


_PRICES: dict[str, dict] | None = None


def prices() -> dict[str, dict]:
    """Read list prices from pi model definitions (models-store.json); empty when absent."""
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
    """List price ($ / 1M tokens). Tier (e.g. >272k) selected by request size."""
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
        # name and role from harness records (inferred from commands when unnamed)
        self.name = ''
        self.role = ''
        self.role_inferred = False
        # whether the name came from harness records (unrecorded = manually started)
        self.recorded = False
        # recorded work kind (orchestrate | architect | consult); empty when absent
        self.work = ''

    @property
    def label(self) -> str:
        if not self.cwd:
            return '(cwd unknown)'
        if WORKTREE_MARK in self.cwd:
            return str(Path(self.cwd).relative_to(self.cwd.split(WORKTREE_MARK)[0])).strip()
        if is_linked_worktree(self.cwd):
            # worktree created outside herdr, e.g. ~/src/<repo>-<task>
            return self.short_cwd
        return self.cwd

    @property
    def short_cwd(self) -> str:
        c = self.cwd.replace(str(HOME), '~')
        # pi sessions only restore slugs, so expand the leading ~/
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
                # No timestamp (written once at session end); extract before time checks.
                cost_state = o
                continue
            ts = to_jst(o.get('timestamp'))
            cwd = o.get('cwd') or ''
            sid = o.get('sessionId') or Path(path).stem
            if ts is None:
                # Lines without timestamps (queue-operation etc.) do not start a session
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
                    msg.get('model') or '(unknown)',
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
                        cmd = f'[edit] {inp.get("file_path") or inp.get("path") or ""}'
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
                # pi records its own $ per response (input is fresh only)
                sess.usage.add(
                    msg.get('model') or '(unknown)',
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
                    add_cmd(sess, ts, name, f'[edit] {args.get("path", "")}')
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
                # Codex input_tokens includes cache; subtract for fresh.
                u = payload.get('usage') or {}
                total_in = u.get('input_tokens') or 0
                cached = u.get('cached_input_tokens') or 0
                sess.usage.add(
                    payload.get('model') or '(unknown)',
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
                        cmd = f'[edit] {args.get("path") or args.get("file_path") or ""}'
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


# --- Role (who) and child classification (what) ---
# Parentage is decided by cwd (inside a worktree), but managers appear in both
# checkout and worktree. Resolve roles from recorded names and infer unnamed
# sessions from commands. Classify children by artifact into orchestrate /
# architect / consult instead of a blanket "worker".
ROLE_PM = 'PM'
ROLE_MANAGER = 'manager'
ROLE_ORCH = 'orchestrator'
ROLE_IMPLEMENT = 'orchestrate'
ROLE_DESIGN = 'architect'
ROLE_CONSULT = 'consult'
ROLE_NONE = 'no role'
ROLE_ORDER = (
    ROLE_PM,
    ROLE_MANAGER,
    ROLE_ORCH,
    ROLE_IMPLEMENT,
    ROLE_DESIGN,
    ROLE_CONSULT,
    ROLE_NONE,
)
# Child classification, decided by artifact even without records
CHILD_ROLES = (ROLE_IMPLEMENT, ROLE_DESIGN, ROLE_CONSULT)
# Recorded work kind -> displayed role. The kind is set by manager `--work`.
WORK_ROLE = {
    ROLE_IMPLEMENT: ROLE_ORCH,
    ROLE_DESIGN: ROLE_DESIGN,
    ROLE_CONSULT: ROLE_CONSULT,
}
# Roles that must not do hands-on work (counted as drift)
COORD_ROLES = (ROLE_PM, ROLE_MANAGER, ROLE_ORCH)
# Records match cwd only in worktrees; checkout can match a different session.
ASK_RX = re.compile(r'herdr-agent\.sh\s+(?:manager|ask|inbox)\b')
DELEGATE_RX = re.compile(r'herdr-agent\.sh\s+(?:ensure|delegate)\b')
ORCH_RX = re.compile(r'(orchestrate-parallel\.sh|phase-run\.sh)')
# Evidence: outward actions (PR/MR, commits), code edits, design docs, research.
# Read-only commands like `git merge-base` are not counted.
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
DESIGN_DIR_RX = re.compile(r'(?:^|/)\.local/share/harness/tasks/')


def role_of_name(name: str) -> str:
    """Name only tells who; child classification (what) is not decided by name."""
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
    """Estimate for record-only sessions (parentage listing without transcripts)."""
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
    """Decide what a child did from artifacts; return empty when evidence is absent."""
    edits = []
    for c in sess.cmds:
        if not c['cmd'].startswith('[edit]'):
            continue
        path = c['cmd'][len('[edit] '):].strip()
        if path and not path.startswith(('/tmp/', '/var/folders/')):
            edits.append(path)
    body = '\n'.join(str(c['cmd']) for c in sess.cmds)
    wrote_code = any(
        not DESIGN_PATH_RX.search(p) and not DESIGN_DIR_RX.search(p) for p in edits
    )
    docs = [p for p in edits if DESIGN_PATH_RX.search(p) and not DESIGN_DIR_RX.search(p)]
    if wrote_code:
        return ROLE_IMPLEMENT
    # Design docs stay architect even when committed; TASK_FILE-only rounds look at commits
    if docs:
        return ROLE_DESIGN
    if PR_WRITE_RX.search(body):
        return ROLE_IMPLEMENT
    if edits:
        return ROLE_DESIGN
    if RESEARCH_RX.search(body):
        return ROLE_CONSULT
    # Codex does not record edits; building in a worktree implies implementation
    if in_worktree(sess.cwd) and BUILD_RX.search(body):
        return ROLE_IMPLEMENT
    if in_worktree(sess.cwd) and sess.cmds:
        return ROLE_CONSULT
    return ''


def role_from_commands(sess: Session) -> str:
    """Classify unrecorded sessions (e.g. Cursor PMs) from what they did."""
    # Recorded work kind is the manager decision; do not overwrite with artifacts
    if WORK_ROLE.get(sess.work):
        return WORK_ROLE[sess.work]
    body = '\n'.join(str(c['cmd']) for c in sess.cmds)
    if ASK_RX.search(body):
        return ROLE_PM
    if DELEGATE_RX.search(body):
        return ROLE_MANAGER
    kind, hint = work_kind(sess), kind_of_name(sess.name)
    # A child that implemented stays implement even if it used phase-run.sh.
    # Coordinators run in checkout, so only inside a worktree or with an implement name.
    if kind == ROLE_IMPLEMENT and (hint == ROLE_IMPLEMENT or in_worktree(sess.cwd)):
        return ROLE_IMPLEMENT
    if ORCH_RX.search(body):
        return ROLE_ORCH
    return kind or hint or ROLE_NONE


def harness_records() -> list[dict]:
    """Records with name, cwd, creation time, and kind (claude / pi / ...).

    Closed session records disappear, so some of today's sessions may be invisible.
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
    """Match worktree paths to session names.

    Checkout is not bound by name: PM and manager run concurrently in the same repo,
    so cwd + time can mix them up (`docs/session-lifecycle.md`). Use commands there.
    """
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
    """Who started whom on that day, built from records alone (works without transcripts).

    Use the session classification when a same-name session exists, else the name hint.
    """
    rows = [r for r in records if r['src'] == 'record' and r['created'] and since <= r['created'] <= until]
    if not rows:
        return
    kind_by_name: dict[str, str] = {}
    for s in sessions:
        if s.name:
            kind_by_name.setdefault(s.name, s.role)
    by_owner: dict[str, list[dict]] = defaultdict(list)
    for r in rows:
        by_owner[r['owner'] or '(no record)'].append(r)
    print('\n# Who started whom (harness records, today only)')
    for owner in sorted(by_owner, key=lambda o: min(r['created'] for r in by_owner[o])):
        print(f"  {owner.replace('agent:', '')}")
        for r in sorted(by_owner[owner], key=lambda r: r['created']):
            boss = f" boss={r['boss'].replace('agent:', '')}" if r['boss'] else ''
            print(
                f"    {r['created']:%H:%M}  {r['name']:<26} "
                f"{(WORK_ROLE.get(r.get('work') or '') or kind_by_name.get(r['name']) or kind_of_name(r['name']) or '-'):<13}"
                f" {r['topology'] or '-':<9} {r['cwd'].replace(str(HOME), '~')}{boss}"
            )


# --- Leftovers ---
def unmanaged_worktrees() -> list[str]:
    """Linked worktrees outside ~/.herdr/worktrees (not picked up by herdr-cleanup)."""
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
    # task-file.sh lock flocks a 0-byte $path.guard; release only deletes the lease,
    # so one guard accumulates per key. Not state, but proportional to task count.
    guards = glob.glob(str(locks / '*.lock.guard'))
    res['locks_history'] = len(guards)
    res['locks_stale'] = sum(1 for g in guards if not os.path.exists(g[: -len('.guard')]))
    root = HOME / '.herdr/worktrees'
    for wt in glob.glob(str(root / '*' / '*')):
        res['worktrees'] += 1
    res['unmanaged'] = unmanaged_worktrees()
    return res


def herdr_children(since: datetime, until: datetime) -> list[str]:
    """Sessions started via Hermes that day (Cursor PMs do not record commands)."""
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
    """Drafts written by draft.sh that day ($TMPDIR/draft-<kind>-<ts>.md)."""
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
    """Counts of drafts (gemini) and outward-document operations."""
    counts: Counter = Counter()
    for s in sessions:
        for c in s.cmds:
            for rx, name in RESEARCH_OPS + OUTWARD_OPS:
                if rx.search(c['cmd']):
                    counts[name] += 1
                    break
    return counts


def usage_rows(sessions: list[Session]) -> dict:
    """Per-model totals and top sessions by cost; unknown $ stays None."""
    models: dict[str, dict] = {}
    picked: list[dict] = []
    unknown = 0
    split = 0
    for s in sessions:
        book = s.usage
        if not book.by_model:
            continue
        main = book.main_model()
        # If cost records include a model absent from transcripts, label with the larger cost.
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
            # Count steps only for the session's main model (do not double count)
            row['cmds'] += len(s.cmds) if model == main else 0
            c = book.model_cost(model)
            if c is None:
                row['unknown'] += 1
            else:
                row['cost'] += c
        # cost-state may include models with no transcript lines; keep a row so sums match.
        for model, c in book.recorded_by_model.items():
            if model in book.by_model:
                continue
            row = models.setdefault(
                model,
                {'sessions': 0, 'reqs': 0, 'billed': 0, 'read': 0, 'out': 0,
                 'cost': 0.0, 'unknown': 0, 'cmds': 0},
            )
            row['cost'] += c
    return {'models': models, 'sessions': picked, 'unknown': unknown, 'split': split}


def print_usage(rows: dict) -> None:
    """Per-model consumption and sessions; use recorded numbers, never guess."""
    models = rows['models']
    if not models:
        return
    print('\n# Tokens and cost (transcript usage; input includes cache reads; $ recorded when available, else list price)')
    for model, r in sorted(models.items(), key=lambda kv: -kv[1]['billed'])[:8]:
        if not r['billed']:
            continue
        cache = r['read'] * 100.0 / r['billed'] if r['billed'] else 0.0
        money = f"${r['cost']:.2f}{'+' if r['unknown'] else ''}"
        if r['unknown'] == r['sessions'] and not r['cost']:
            money = '-'
        per = f"  ${r['cost'] / r['cmds']:.3f}/step" if r['cmds'] and not r['unknown'] else ''
        print(
            f'  {model[:24]:<24} {r["sessions"]:>3} sessions  {human(r["billed"]):>7} input'
            f'（cache {cache:.0f}%）  out {human(r["out"]):>6}  {money:>9}{per}'
        )
    if len(models) > 8:
        print(f'  ... {len(models) - 8} more models')
    cost_only = [(m, r) for m, r in models.items() if not r['billed']]
    if cost_only:
        detail = ' / '.join(f'{m} ${r["cost"]:.2f}' for m, r in cost_only)
        print(f'  (models with $ only: {detail})')
    split = rows.get('split')
    if split:
        print(f'  * {split} sessions have a different model in cost records (before compaction/switch)')

    paid = [p for p in rows['sessions'] if p['cost'] is not None]
    paid.sort(key=lambda p: -p['cost'])
    if paid:
        print('  Top sessions by cost:')
        for p in paid[:5]:
            s = p['session']
            print(
                f"    {s.start:%H:%M}  ${p['cost']:>6.2f}  {p['model'][:20]:<20} "
                f"req {p['reqs']:<3} steps {p['cmds']:<3} out {human(p['out']):>6}  "
                f'{s.role:<12} {s.short_cwd}'
            )
    total = sum(p['cost'] for p in rows['sessions'] if p['cost'] is not None)
    tail = f' ({rows["unknown"]} sessions with unknown $ show tokens only)' if rows['unknown'] else ''
    notes = []
    if any(r['unknown'] for r in models.values()):
        notes.append('+ means $ unknown for some sessions only')
    if abs(sum(r['cost'] for r in models.values()) - total) > 0.01:
        notes.append(f'sum of models differs from total ({rows["split"]} sessions have cost for models outside transcripts)')
    print(f'  total ${total:.2f}{tail}' + (f"  {' / '.join(notes)}" if notes else ''))
    thin = [
        (model, r) for model, r in models.items()
        if r['billed'] >= 100_000 and r['read'] * 100.0 / r['billed'] < 90
    ]
    if thin:
        detail = ' / '.join(
            f"{model} {r['read'] * 100.0 / r['billed']:.0f}%" for model, r in thin
        )
        print(f'  Cache rate below 90%: {detail} (shrink the window or context)')


def window(date_arg: str | None, days: int) -> tuple[datetime, datetime, str]:
    """Target period (JST); days includes the target date (--days 7 = last 7 days)."""
    if date_arg:
        day = datetime.strptime(date_arg, '%Y-%m-%d').replace(tzinfo=JST)
    else:
        day = datetime.now(JST).replace(hour=0, minute=0, second=0, microsecond=0)
    since = day - timedelta(days=days - 1)
    until = day + timedelta(days=1)
    label = f'{since:%Y-%m-%d}' if days == 1 else f'{since:%Y-%m-%d} 〜 {day:%Y-%m-%d}'
    return since, until, label


def main() -> int:
    ap = argparse.ArgumentParser(description='Reconcile the day\'s sessions, commands, and leftovers')
    ap.add_argument('--date', help='target date (JST, YYYY-MM-DD); default today')
    ap.add_argument('--days', type=int, default=1, help='number of days ending at the target date (default 1)')
    ap.add_argument('--repo', help='only sessions whose cwd contains this string')
    args = ap.parse_args()

    since, until, label = window(args.date, args.days)

    sessions: list[Session] = []
    for loader in (load_claude, load_pi, load_codex, load_cursor):
        try:
            sessions.extend(loader(since, until))
        except Exception as exc:  # broken logs must not stop everything
            print(f'warn: {loader.__name__} failed: {exc}', file=sys.stderr)

    if args.repo:
        sessions = [s for s in sessions if args.repo in s.cwd]
    sessions.sort(key=lambda s: s.start)

    print(f'=== harness-daily {label} ===')
    if not sessions:
        print('\nNo sessions found for that day (try another --date or drop --repo).')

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
    print(f'\n# Sessions ({len(sessions)}) {counts or "none"}')
    if any(s.role_inferred for s in sessions):
        print('  * trailing ? = role inferred from executed commands')
    shown = sessions if len(sessions) <= 30 else sessions[:30]
    for s in shown:
        fails = sum(1 for c in s.cmds if c['failed'])
        name = f'{s.name} ' if s.name else ''
        print(
            f"  {owner_label(s):<13} {s.start:%m-%d %H:%M}  {s.source:<7}  {len(s.cmds):>4} cmds"
            f"  fail {fails:<3} {name}{s.short_cwd}"
        )
    if len(sessions) > len(shown):
        print(f'  ... {len(sessions) - len(shown)} more sessions (filter with --repo or see aggregates below)')

    print_chain(records, since, until, sessions)

    print(f'\n# Failed commands ({len(failed)})')
    owner_of = {id(c): s for s in sessions for c in s.cmds}
    for c in sorted(failed, key=lambda x: x['ts'] or since)[:30]:
        s = owner_of[id(c)]
        exit_part = f"exit {c['exit']}" if c['exit'] is not None else 'error'
        print(f"  {c['ts']:%H:%M}  {owner_label(s)} {s.source:<7} {exit_part:<8} {c['cmd'][:100]}")
    if len(failed) > 30:
        print(f'  ... {len(failed) - 30} more')

    print('\n# Role drift (PM / manager / orchestrator doing work meant for children)')
    violations = []
    for s in coord:
        for c in s.cmds:
            if c['cmd'].startswith('[edit]'):
                path = c['cmd'][len('[edit] '):].strip()
                # /tmp requests, PR bodies, TASK_FILE are PM work: exclude
                if not path or path.startswith(('/tmp/', '/var/folders/')):
                    continue
                if '/.local/share/harness/' in path or '/.cache/harness/' in path:
                    continue
                violations.append((s, c, 'repository edit'))
                continue
            for rx, why in CHILD_WORK:
                if rx.search(c['cmd']):
                    violations.append((s, c, why))
                    break
    if not violations:
        print('  none')
    else:
        grouped: dict[tuple[str, str, str], Counter] = defaultdict(Counter)
        first = {}
        for s, c, why in violations:
            key = (owner_label(s), s.source, s.short_cwd)
            grouped[key][why] += 1
            if key not in first:
                first[key] = c['ts']
        print(f'  {len(violations)} items / {len(grouped)} sessions')
        for (role, source, cwd), kinds_by_why in sorted(
            grouped.items(), key=lambda kv: -sum(kv[1].values())
        )[:15]:
            detail = ' / '.join(f'{w} {n}' for w, n in kinds_by_why.most_common())
            print(f"  {first[(role, source, cwd)]:%H:%M}  {role:<13} {source:<7} {detail:<32} {cwd}")

    print('\n# Instruction-flow efficiency')
    per_role = {r: sum(len(s.cmds) for s in by_role[r]) for r in ROLE_ORDER}
    total = sum(per_role.values())
    # Children with no record or worktree count as self, not delegation
    loose_sessions = [s for s in children if not s.recorded and not in_worktree(s.cwd)]
    loose = sum(len(s.cmds) for s in loose_sessions)
    own = per_role[ROLE_PM] + per_role[ROLE_NONE] + loose
    ratio = ((total - own) / total * 100) if total else 0
    print(
        '  Commands: '
        + ' / '.join(f'{r} {per_role[r]}' for r in ROLE_ORDER if per_role[r])
        + f' (delegation {ratio:.0f}%)'
    )
    print('  Delegation ratio = share executed by recorded children (manager / orchestrator / 3 child kinds)')
    if loose:
        print(f'  ({len(loose_sessions)} sessions / {loose} commands with no record or worktree count as self)')
    kinds = Counter()
    for s in sessions:
        for c in s.cmds:
            for needle, name in DELEGATE_CMDS:
                if needle in c['cmd']:
                    kinds[name] += 1
                    break
    if kinds:
        print('  Delegation calls: ' + ' / '.join(f'{k} x{v}' for k, v in sorted(kinds.items())))
    else:
        print('  Delegation calls: none (possibly doing everything yourself)')
    made = herdr_children(since, until)
    if made:
        print(f'  Sessions started via Hermes: {len(made)} (' + ', '.join(made[:4]) + ('...' if len(made) > 4 else '') + ')')
    elif not kinds and children:
        print('  Children exist but no delegate/phase records (Cursor PMs do not record commands)')
    repeats = Counter(re.sub(r'\s+', ' ', c['cmd'])[:60] for c in all_cmds if not c['cmd'].startswith('['))
    hot = [(k, v) for k, v in repeats.most_common(5) if v >= 3]
    if hot:
        print('  Repeats: ' + ', '.join(f'{k[:40]} x{v}' for k, v in hot))
    if recorded_children:
        per = sorted(len(s.cmds) for s in recorded_children)
        print(
            '  Commands per recorded child session: '
            f'median {per[len(per) // 2]} / max {per[-1]}'
        )

    tstats = text_stats(sessions)
    drafts = draft_files(since, until)
    if tstats or drafts:
        n_drafts = sum(drafts.values())
        research = tstats.get('gemini research', 0)
        outward = sum(tstats.get(name, 0) for _, name in OUTWARD_OPS)
        detail_kind = ' / '.join(f'{k} {v}' for k, v in sorted(drafts.items()))
        print('\n# Prose (drafts)')
        print(
            f'  gemini drafts {n_drafts}'
            + (f' ({detail_kind})' if detail_kind else '')
            + f' / research {research} / outward-document operations {outward}'
        )
        detail = ' / '.join(f'{name} {tstats[name]}' for _, name in OUTWARD_OPS if tstats.get(name))
        if detail:
            print(f'  Breakdown: {detail}')
        if outward and not n_drafts:
            print('  -> delegate drafting to `draft.sh --kind=...` (tool-routing.md)')
        elif n_drafts:
            ratio = min(100, round(n_drafts * 100 / max(outward, 1)))
            print(f'  Draft ratio {ratio}% (for {outward} outward-document operations)')

    print_usage(usage_rows(sessions))

    res = leftovers()
    print('\n# Leftovers')
    line = f"  Session records {res['sessions']} / worktrees {res['worktrees']} / locks {res['locks']}"
    if res['unmanaged']:
        line += f" (+ {len(res['unmanaged'])} unmanaged worktrees)"
    print(line)
    used = [
        p
        for p in res['unmanaged']
        if any(s.cwd == p or s.cwd.startswith(p + os.sep) for s in sessions)
    ]
    if used:
        print('  Unmanaged worktrees used by today\'s sessions (outside ~/.herdr/worktrees; ignored by cleanup):')
        for path in used[:6]:
            print(f"    {path.replace(str(HOME), '~')}")
        if len(used) > 6:
            print(f"    ... {len(used) - 6} more")
        print('  -> create worktrees with `git worktree add ~/.herdr/worktrees/{repo}/{branch}` next time')
    if res['locks_history']:
        print(
            f"  Lock guards {res['locks_history']} keys (stale {res['locks_stale']}): "
            '0-byte guards for flock; delete only ones without *.lock and not held by anyone'
        )
    print('  Check: ~/.local/share/harness/bin/herdr-cleanup.sh --worktrees --all-owners')
    return 0


if __name__ == '__main__':
    sys.exit(main())
