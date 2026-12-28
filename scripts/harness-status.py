"""harness-status — read-only overview of the current harness state.

Reads only (never creates buckets or mutates records):
  1. Herdr         server liveness and agent list (`herdr status server` / `herdr agent list`)
  2. Session recs  ~/.cache/harness/herdr-agents/*.json (+ legacy herdr-consult/) vs live Herdr
  3. Locks         ~/.local/share/harness/locks/*.lock (updated_epoch + TTL; *.lock.guard excluded)
  4. Task files    ~/.local/share/harness/tasks/<repo>/task-*.md `## Meta` status and H1
  5. Worktrees     ~/.herdr/worktrees/<repo>/<branch> (recorded or not)
  6. Inbox         ~/.cache/harness/inbox/<boss>/*.md unread counts (never marks read)
  7. Board         ~/.local/share/harness/board/*.md active shared instructions
  8. Checks        checks/{crossrefs,phases,worktrees}.sh results

Usage:
  harness-status.py                 counts for all repos + action items
  harness-status.py --repo harness  filter by repo (inbox is per boss, not filtered)
  harness-status.py --all           list items that need no action too
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path

JST = timezone(timedelta(hours=9))
HOME = Path.home()
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "harness"
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "harness"
WORKTREE_ROOT = Path(os.environ.get("HERDR_WORKTREE_ROOT") or HOME / ".herdr/worktrees")
HERDR_BIN = os.environ.get("HARNESS_STATUS_HERDR", "herdr")
TASK_FILE_SH = os.environ.get("HARNESS_STATUS_TASKFILE") or str(Path(__file__).resolve().parent / "task-file.sh")
def env_seconds(name: str, default: int) -> int:
    """Positive-integer environment variable; empty/non-numeric/<=0 falls back to the default."""
    try:
        value = int(os.environ.get(name, ""))
    except ValueError:
        return default
    return value if value > 0 else default


HERDR_TIMEOUT = env_seconds("HARNESS_STATUS_HERDR_TIMEOUT", 5)
CHECK_TIMEOUT = env_seconds("HARNESS_STATUS_CHECK_TIMEOUT", 60)
DEFAULT_LOCK_TTL = 2700
ACTIVE_STATUSES = ("planning", "implementing", "reviewing", "deploying", "waiting-gate")
CHECK_NAMES = ("crossrefs", "phases", "worktrees")
SHOWN_LIMIT = 10
UNKNOWN = "unavailable"


def run(cmd: list[str], timeout: int) -> tuple[int | None, str]:
    """(exit, output). launch failure/timeout -> exit=None with the reason."""
    try:
        proc = subprocess.run(
            cmd, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL
        )
    except FileNotFoundError:
        return None, "not installed"
    except subprocess.TimeoutExpired:
        return None, f"timeout {timeout}s"
    except OSError as exc:
        return None, str(exc)
    return proc.returncode, proc.stdout + proc.stderr


def tasks_root() -> Path:
    """Ask task-file.sh for the tasks root (do not re-implement env resolution). Read-only."""
    code, out = run(["bash", TASK_FILE_SH, "root"], HERDR_TIMEOUT)
    if code == 0 and out.strip().startswith("/"):
        return Path(out.strip().splitlines()[0])
    return Path(os.environ.get("HARNESS_TASKS_DIR") or DATA / "tasks")


TASKS_ROOT = tasks_root()
LOCKS_ROOT = Path(os.environ.get("HARNESS_LOCKS_DIR") or TASKS_ROOT.parent / "locks")  # same rule as task-file.sh

_KEY_CACHE: dict[str, str] = {}


def repo_key(path: str) -> str:
    """Return the repo bucket name by running task-file.sh in a throwaway /tmp root."""
    if not path or not Path(path).is_dir():
        return ""
    if path not in _KEY_CACHE:
        key = ""
        with tempfile.TemporaryDirectory(prefix="harness-status.") as tmp:
            env = {**os.environ, "HARNESS_TASKS_DIR": tmp}
            try:
                proc = subprocess.run(
                    ["bash", TASK_FILE_SH, "new", "--feature=probe", f"--repo={path}"],
                    capture_output=True, text=True, timeout=HERDR_TIMEOUT, stdin=subprocess.DEVNULL, env=env,
                )
                if proc.returncode == 0 and proc.stdout.strip():
                    key = Path(proc.stdout.strip().splitlines()[0]).parent.name
            except (OSError, subprocess.TimeoutExpired):
                pass
        _KEY_CACHE[path] = key
    return _KEY_CACHE[path]


def repo_of_path(path: str) -> str:
    """Repository name of a working directory (worktree root or task-file.sh rule); empty if unknown."""
    if not path:
        return ""
    try:
        return Path(path).relative_to(WORKTREE_ROOT).parts[0]
    except (ValueError, IndexError):
        return repo_key(path)


def bucket_names(bucket: Path) -> list[str]:
    """Bucket names; for hash-suffixed `<repo>-<cksum>` also return the plain repo name."""
    names = [bucket.name]
    m = re.fullmatch(r"(.+)-\d+", bucket.name)
    if m and (bucket / ".origin").is_file():
        names.append(m.group(1))
    return names


def known_repos() -> list[str]:
    try:
        return sorted({n for b in TASKS_ROOT.glob("*") if b.is_dir() for n in bucket_names(b)}, key=len, reverse=True)
    except OSError:
        return []


def repo_of_lock_key(key: str, repos: list[str]) -> str:
    """Lock keys start with `<repo>-`; match the longest known bucket name (cwd can point elsewhere)."""
    return next((r for r in repos if key.startswith(r + "-")), "")


def record_path(rec: dict) -> str:
    """Working directory stored in a session record (herdr-agent uses repo, legacy consult uses cwd)."""
    return str(rec.get("repo") or rec.get("cwd") or "")


def load_json(path: Path) -> dict | None:
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError):  # UnicodeDecodeError is a ValueError; handle per file
        return None
    return data if isinstance(data, dict) else None


CONTROL_CHARS = re.compile(r"[\x00-\x1f\x7f-\x9f]")


def clean(text: str) -> str:
    """Strip control characters from stored identifiers/diagnostics (terminal safety)."""
    return CONTROL_CHARS.sub("?", text)


def head(title: str, summary: str) -> None:
    print(f"\n■ {clean(title)}  {clean(summary)}")


def listed(lines: list[str], full: bool) -> None:
    shown = lines if full else lines[:SHOWN_LIMIT]
    for line in shown:
        print(f"  {clean(line)}")
    if len(lines) > len(shown):
        print(f"  ... {len(lines) - len(shown)} more (use --all for all)")


# --- 1. Herdr ---------------------------------------------------------------


def herdr_agents() -> tuple[str, dict[str, dict] | None]:
    """(server line, name -> agent). agents=None when unreachable (not proof of stoppage)."""
    code, out = run([HERDR_BIN, "status", "server"], HERDR_TIMEOUT)
    if code is None:
        return f"{UNKNOWN} ({out})", None
    state = next((ln.split(":", 1)[1].strip() for ln in out.splitlines() if ln.startswith("status:")), "")
    if code != 0 or state != "running":
        return f"{UNKNOWN} (status={state or 'none'} exit={code})", None
    code, out = run([HERDR_BIN, "agent", "list"], HERDR_TIMEOUT)
    try:
        agents = json.loads(out)["result"]["agents"]
    except (ValueError, KeyError, TypeError):
        agents = None
    if code != 0 or not isinstance(agents, list):
        return f"running (agent list {UNKNOWN}: exit={code})", None
    return "running", {a["name"]: a for a in agents if isinstance(a, dict) and a.get("name")}


def section_herdr(agents: dict[str, dict] | None, server: str, repo: str | None, full: bool) -> None:
    if agents is None:
        head("Herdr", server)
        return
    shown = {n: a for n, a in agents.items() if not repo or repo_of_path(str(a.get("cwd") or "")) == repo}
    counts = Counter(str(a.get("agent_status", "?")) for a in shown.values())
    head("Herdr", f"{server} / named agents {len(shown)} ({', '.join(f'{k} {v}' for k, v in sorted(counts.items())) or 'none'})")
    lines = [
        f"{a.get('agent_status', '?'):<8} {n}  {a.get('cwd', '')}"
        for n, a in shown.items()
        if full or a.get("agent_status") == "working"
    ]
    listed(lines, full)


# --- 2. Session records ------------------------------------------------------


def section_sessions(agents: dict[str, dict] | None, repo: str | None, full: bool) -> None:
    rows: list[tuple[str, str, str, str]] = []  # (kind, name, state, repo)
    for kind in ("herdr-agents", "herdr-consult"):
        for path in sorted((CACHE / kind).glob("*.json")):
            rec = load_json(path)
            if rec is None:
                rows.append((kind, path.stem, "invalid record", ""))
                continue
            name = str(rec.get("agent") or path.stem)
            where = record_path(rec)
            rec_repo = repo_of_path(where) if where else ""
            state = UNKNOWN if agents is None else ("live" if name in agents else "gone")
            rows.append((kind, name, state, rec_repo))
    if repo:
        rows = [r for r in rows if r[3] == repo]
    counts = Counter(r[2] for r in rows)
    head("Session records", f"{len(rows)} items ({', '.join(f'{k} {v}' for k, v in sorted(counts.items())) or 'none'})")
    listed([f"{state:<8} {name}  [{kind}] {r}" for kind, name, state, r in rows if state != "live" or full], full)


# --- 3. Locks -----------------------------------------------------------------


def parse_ttl(raw: str) -> int:
    m = re.fullmatch(r"(\d+)([smh]?)", raw.strip())
    if not m:
        return DEFAULT_LOCK_TTL
    return int(m.group(1)) * {"": 1, "s": 1, "m": 60, "h": 3600}[m.group(2)]


def section_locks(repo: str | None, full: bool) -> None:
    now = time.time()
    repos = known_repos()
    rows: list[tuple[str, str]] = []  # (state, text)
    for path in sorted(LOCKS_ROOT.glob("*.lock")):  # *.lock.guard has a different extension and is skipped
        try:
            fields = dict(ln.split("=", 1) for ln in path.read_text().splitlines() if "=" in ln)
        except (OSError, ValueError):
            if not repo or repo_of_lock_key(path.stem, repos) == repo:  # attribute by filename even when unreadable
                rows.append(("invalid", path.name))
            continue
        if repo and repo_of_lock_key(fields.get("key", path.stem), repos) != repo:
            continue
        try:
            age = int(now - int(fields["updated_epoch"]))
        except (KeyError, ValueError):
            rows.append(("invalid", f"{path.name} (unreadable updated_epoch)"))
            continue
        ttl = parse_ttl(fields.get("ttl", ""))
        state = "expired" if age > ttl else "live"
        rows.append((state, f"{fields.get('key', path.stem)}  {age}s / ttl {ttl}s  holder {fields.get('runner', '?')}"))
    counts = Counter(s for s, _ in rows)
    head("Locks", f"{len(rows)} items ({', '.join(f'{k} {v}' for k, v in sorted(counts.items())) or 'none'})")
    listed([f"{s:<8} {t}" for s, t in rows if s != "live" or full], full)


# --- 4. Task files ------------------------------------------------------------


def task_status(path: Path) -> str:
    try:
        text = path.read_text()
    except (OSError, ValueError):
        return "invalid"
    meta = re.search(r"^## Meta[ \t]*\n(.*?)(?=^## |\Z)", text, re.MULTILINE | re.DOTALL)
    m = re.search(r"^- status:[ \t]*(.*)$", meta.group(1), re.MULTILINE) if meta else None
    return m.group(1).strip() if m and m.group(1).strip() else "missing"


def task_title(path: Path) -> str:
    """Extract the content from the H1 (`# Task: PROJ-1 - summary`), or empty."""
    try:
        text = path.read_text()
    except (OSError, ValueError):
        return ""
    m = re.search(r"^#[ \t]+(.+)$", text, re.MULTILINE)
    if not m:
        return ""
    return re.sub(r"^Task:[ \t]*", "", m.group(1).strip())


def task_ai(path: Path) -> str:
    """Return the owning AI from the last `AI: ...` line, falling back to Meta `runner:`."""
    try:
        text = path.read_text()
    except (OSError, ValueError):
        return ""
    found = re.findall(r"^AI:[ \t]*(.+)$", text, re.MULTILINE)
    if found:
        value = re.sub(r"[（(].*?[）)]\s*$", "", found[-1].strip())
        if value:
            return value
    meta = re.search(r"^## Meta[ \t]*\n(.*?)(?=^## |\Z)", text, re.MULTILINE | re.DOTALL)
    m = re.search(r"^- runner:[ \t]*(.*)$", meta.group(1), re.MULTILINE) if meta else None
    return m.group(1).strip() if m and m.group(1).strip() else ""


def clip(text: str, width: int = 110) -> str:
    return text if len(text) <= width else text[: width - 1] + "…"


def section_tasks(repo: str | None, full: bool) -> None:
    rows: list[tuple[str, str, str, str, str]] = []  # (repo, file, status, title, ai)
    try:
        buckets = sorted(p for p in TASKS_ROOT.glob("*") if p.is_dir())
    except OSError:
        buckets = []
    for bucket in buckets:
        names = bucket_names(bucket)
        if repo and repo not in names:
            continue
        for path in sorted(bucket.glob("task-*.md")):
            rows.append((names[-1], path.name, task_status(path), task_title(path), task_ai(path)))
    active = [r for r in rows if r[2].startswith(ACTIVE_STATUSES)]
    by_repo = Counter(r[0] for r in rows)
    head("Task files", f"{len(rows)} items / active {len(active)} (repo: {', '.join(f'{k} {v}' for k, v in sorted(by_repo.items())) or 'none'})")
    # Show the H1 title and owning AI (fallback filename; omit ai= when unknown).
    listed([f"{st:<14} {clip(title) or name}  [{r}]" +
            (f"  ai={ai}" if ai else "") for r, name, st, title, ai in (rows if full else active)], full)


# --- 5. worktree -------------------------------------------------------------


def section_worktrees(repo: str | None, full: bool) -> None:
    in_use: list[Path] = []
    for kind in ("herdr-agents", "herdr-consult"):
        for path in (CACHE / kind).glob("*.json"):
            rec = load_json(path)
            if rec and record_path(rec):
                in_use.append(Path(record_path(rec)))
    rows: list[tuple[str, str]] = []
    for wt in sorted(WORKTREE_ROOT.glob("*/*/")):
        if not wt.is_dir() or (repo and wt.parent.name != repo):
            continue
        path = str(wt).rstrip("/")
        if any(wt == u or wt in u.parents for u in in_use):  # records running in a subdirectory of the worktree also count as in-use
            rows.append(("in-use", path))
            continue
        code, out = run(["git", "--no-optional-locks", "-C", path, "status", "--short"], HERDR_TIMEOUT)
        if code is None or code != 0:
            rows.append(("unknown", f"{path} (git status: {UNKNOWN})"))
        else:
            dirty = len([ln for ln in out.splitlines() if ln.strip()])
            rows.append(("orphan", f"{path}（{'dirty ' + str(dirty) if dirty else 'clean'}）"))
    counts = Counter(s for s, _ in rows)
    head("Worktrees", f"{len(rows)} items ({', '.join(f'{k} {v}' for k, v in sorted(counts.items())) or 'none'})")
    listed([f"{s:<8} {t}" for s, t in rows if s != "in-use" or full], full)


# --- 6. inbox ----------------------------------------------------------------


def section_inbox(full: bool) -> None:
    rows: list[tuple[str, int]] = []
    for boss in sorted(p for p in (CACHE / "inbox").glob("*") if p.is_dir()):
        unread = len([p for p in boss.glob("*.md") if p.is_file()])  # done/ is read and not counted
        rows.append((boss.name, unread))
    total = sum(n for _, n in rows)
    head("Inbox", f"unread {total} items (bosses {len(rows)}; read-only)")
    listed([f"{n:>3} unread  {b}" for b, n in rows if n or full], full)


# --- 7. board ---------------------------------------------------------------


def section_board(full: bool) -> None:
    today = datetime.now(JST).strftime("%Y-%m-%d")
    rows: list[tuple[str, str, str]] = []
    expired = 0
    for path in sorted(p for p in (DATA / "board").glob("[0-9]*.md") if p.is_file()):
        head_text, _, body = path.read_text(encoding="utf-8", errors="replace").partition("\n\n")
        fields = dict(line.split(": ", 1) for line in head_text.splitlines() if ": " in line)
        until = fields.get("until", "")
        if until and until < today:
            expired += 1
            continue
        first = next((line.strip() for line in body.splitlines() if line.strip()), "")
        rows.append((fields.get("id", path.name[:4]), fields.get("from", "-"), first))
    note = f"{len(rows)} active"
    if expired:
        note += f" (expired {expired})"
    head("Board", note)
    listed([f"#{i}  {f:<14} {text[:100]}" for i, f, text in rows], full)


# --- 8. checks ---------------------------------------------------------------


def checks_dir() -> Path | None:
    candidates = [os.environ.get("HARNESS_CHECKS_DIR")]
    here = Path(__file__).resolve().parent
    # Running from the repository checkout: <repo>/scripts/harness-status.py
    if here.name == "scripts":
        candidates.append(str(here.parent.parent / "checks"))
    # Installed copy: consult the repo pointer written by sync-claude.sh, or $HARNESS.
    repo = os.environ.get("HARNESS")
    if not repo:
        pointer = Path(
            os.environ.get("HARNESS_HOME")
            or (Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "harness")
        ) / "repo"
        try:
            repo = pointer.read_text().strip()
        except OSError:
            repo = None
    if repo:
        candidates.append(str(Path(repo) / "checks"))
    return next(
        (Path(c) for c in candidates if c and all((Path(c) / f"{n}.sh").is_file() for n in CHECK_NAMES)),
        None,
    )


def check_result(script: Path) -> tuple[str, str]:
    code, out = run(["bash", str(script)], CHECK_TIMEOUT)
    if code is None:
        return UNKNOWN, out
    last = next((ln.strip() for ln in reversed(out.splitlines()) if ln.strip()), "")
    if code != 0:
        first_ng = next((ln.strip() for ln in out.splitlines() if ln.startswith("NG")), last)
        return "failed", first_ng
    if re.search(r"skip|nothing to check", out, re.IGNORECASE):
        return "skip", last
    return "passed", last


def section_checks(full: bool) -> None:
    root = checks_dir()
    if root is None:
        head("Checks", f"{UNKNOWN} (checks/ not found; set HARNESS_CHECKS_DIR)")
        return
    results = []
    for name in CHECK_NAMES:
        script = root / f"{name}.sh"
        state, note = check_result(script) if script.is_file() else (UNKNOWN, "no script")
        results.append((name, state, note))
    counts = Counter(s for _, s, _ in results)
    head("Checks", ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
    for name, state, note in results:
        print(f"  {state:<8} {name}" + (f"  {clean(note)[:100]}" if note and (state != "passed" or full) else ""))


# --- main --------------------------------------------------------------------


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Read-only overview of the current harness state")
    parser.add_argument("--repo", help="filter by repo name (inbox is per boss and not filtered)")
    parser.add_argument("--all", action="store_true", help="list items that need no action too")
    parser.add_argument("--no-checks", action="store_true", help="skip checks")
    args = parser.parse_args(argv)

    print(f"harness-status  {datetime.now(JST):%Y-%m-%d %H:%M} JST" + (f"  repo={args.repo}" if args.repo else ""))
    try:
        server, agents = herdr_agents()
    except Exception as exc:  # Unexpected Herdr response must not hide other sections
        server, agents = f"{UNKNOWN}（{type(exc).__name__}: {exc}）", None
    sections = [
        lambda: section_herdr(agents, server, args.repo, args.all),
        lambda: section_sessions(agents, args.repo, args.all),
        lambda: section_locks(args.repo, args.all),
        lambda: section_tasks(args.repo, args.all),
        lambda: section_worktrees(args.repo, args.all),
        lambda: section_inbox(args.all),
        lambda: section_board(args.all),
    ]
    if not args.no_checks:
        sections.append(lambda: section_checks(args.all))
    for section in sections:
        try:
            section()
        except Exception as exc:  # One failing section must not hide the others
            print(f"\n# (section failed: {type(exc).__name__}: {exc})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
