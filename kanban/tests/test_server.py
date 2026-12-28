"""HTTP layer tests against a real server on an ephemeral port."""

from __future__ import annotations

import json
import os
import re
import threading
import time
import urllib.error
import urllib.request
from collections.abc import Iterator
from pathlib import Path

import pytest

from taskboard.scanner import Scanner
from taskboard.server import BoardState, serve

TASK = """\
# Task: ABC-1 — first

## Meta
- linear_id: ABC-1
- tier: S
- status: planning

## Brief
Something real.
"""


@pytest.fixture()
def decisions(tmp_path: Path) -> Path:
    folder = tmp_path / "proj" / ".claude" / "docs" / "decisions"
    folder.mkdir(parents=True)
    (folder / "task-ABC-1-first.md").write_text(TASK, encoding="utf-8")
    return folder


@pytest.fixture()
def server(decisions: Path) -> Iterator[str]:
    srv = serve(roots=(str(decisions),), port=0)
    thread = threading.Thread(target=srv.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{srv.server_address[1]}"
    finally:
        srv.shutdown()
        srv.server_close()


def get(url: str, headers: dict[str, str] | None = None):
    request = urllib.request.Request(url, headers=headers or {})
    return urllib.request.urlopen(request, timeout=5)


def test_index_is_served(server: str) -> None:
    response = get(f"{server}/")
    assert response.status == 200
    assert b"Task Board" in response.read()


def test_static_assets_are_served(server: str) -> None:
    assert get(f"{server}/app.js").status == 200
    assert get(f"{server}/style.css").status == 200


def test_board_api_returns_cards(server: str) -> None:
    payload = json.loads(get(f"{server}/api/board").read())
    assert payload["counts"]["planning"] == 1
    assert payload["cards"][0]["id"] == "ABC-1"
    assert "planning" in payload["columns"]


def test_board_api_sets_an_etag(server: str) -> None:
    assert get(f"{server}/api/board").headers["ETag"]


def test_conditional_request_returns_304(server: str) -> None:
    etag = get(f"{server}/api/board").headers["ETag"]
    with pytest.raises(urllib.error.HTTPError) as excinfo:
        get(f"{server}/api/board", {"If-None-Match": etag})
    assert excinfo.value.code == 304
    # A 304 must not carry a body.
    assert excinfo.value.read() == b""


def test_unknown_path_is_404(server: str) -> None:
    with pytest.raises(urllib.error.HTTPError) as excinfo:
        get(f"{server}/../etc/passwd")
    assert excinfo.value.code == 404


def test_healthz(server: str) -> None:
    assert json.loads(get(f"{server}/healthz").read()) == {"ok": True}


def test_state_version_bumps_only_when_content_changes(decisions: Path) -> None:
    state = BoardState(Scanner(roots=(str(decisions),)), poll_seconds=60)
    first = state.version
    assert state.refresh() is False, "no on-disk change means no new version"
    assert state.version == first

    target = decisions / "task-ABC-1-first.md"
    target.write_text(TASK.replace("planning", "done"), encoding="utf-8")
    os.utime(target, (1_800_000_000, 1_800_000_000))
    assert state.refresh() is True
    assert state.version == first + 1


def test_repeated_refresh_without_filesystem_change_never_bumps(decisions: Path) -> None:
    """Rescanning must not churn the ETag just because scan metadata moved."""
    state = BoardState(Scanner(roots=(str(decisions),)), poll_seconds=60)
    first = state.version
    for _ in range(3):
        assert state.refresh() is False
    assert state.version == first


def test_touch_bumps_version_because_it_reorders_the_board(decisions: Path) -> None:
    """Cards sort most-recently-modified first, so an mtime change is real."""
    state = BoardState(Scanner(roots=(str(decisions),)), poll_seconds=60)
    first = state.version
    os.utime(decisions / "task-ABC-1-first.md", (1_900_000_000, 1_900_000_000))
    assert state.refresh() is True
    assert state.version == first + 1


def test_wait_for_change_returns_immediately_when_already_ahead(decisions: Path) -> None:
    state = BoardState(Scanner(roots=(str(decisions),)), poll_seconds=60)
    assert state.wait_for_change(-1, timeout=0.1) == state.version


def read_sse_data_lines(url: str, count: int, timeout: float) -> list[str]:
    """Collect `count` `data:` lines from an SSE stream."""
    lines: list[str] = []
    with urllib.request.urlopen(url, timeout=timeout) as stream:
        for raw in stream:
            text = raw.decode().strip()
            if text.startswith("data:"):
                lines.append(text)
                if len(lines) >= count:
                    return lines
    return lines


def test_sse_advertises_a_retry_interval(server: str) -> None:
    with urllib.request.urlopen(f"{server}/events", timeout=5) as stream:
        assert stream.headers["Content-Type"].startswith("text/event-stream")
        assert stream.readline().decode().startswith("retry:")


def test_sse_replays_current_version_on_connect(server: str) -> None:
    """Guards the race where a change lands between the first fetch and connect."""
    assert read_sse_data_lines(f"{server}/events", 1, timeout=5) == ["data: 0"]


def test_sse_emits_an_event_when_a_file_changes(decisions: Path) -> None:
    srv = serve(roots=(str(decisions),), port=0, poll_seconds=0.2)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{srv.server_address[1]}"
    received: list[str] = []
    ready = threading.Event()

    def listen() -> None:
        ready.set()
        received.extend(read_sse_data_lines(f"{base}/events", 2, timeout=10))

    listener = threading.Thread(target=listen, daemon=True)
    listener.start()
    ready.wait(timeout=5)
    time.sleep(0.4)

    target = decisions / "task-ABC-1-first.md"
    target.write_text(TASK.replace("planning", "done"), encoding="utf-8")
    listener.join(timeout=10)
    srv.shutdown()
    srv.server_close()

    # First line is the on-connect replay; the second is the real change.
    assert len(received) == 2, received
    assert received[1] == "data: 1"


def test_head_on_events_sends_no_body_and_does_not_stream(server: str) -> None:
    """HEAD must not enter the SSE loop: it desyncs the connection and parks a thread."""
    request = urllib.request.Request(f"{server}/events", method="HEAD")
    with urllib.request.urlopen(request, timeout=5) as response:
        assert response.status == 200
        assert response.read() == b""


def test_head_on_events_does_not_leak_threads(server: str) -> None:
    before = threading.active_count()
    for _ in range(6):
        request = urllib.request.Request(f"{server}/events", method="HEAD")
        with urllib.request.urlopen(request, timeout=5) as response:
            response.read()
    time.sleep(0.5)
    assert threading.active_count() <= before + 2, "HEAD /events parked handler threads"


def test_head_on_board_sends_headers_but_no_body(server: str) -> None:
    request = urllib.request.Request(f"{server}/api/board", method="HEAD")
    with urllib.request.urlopen(request, timeout=5) as response:
        assert response.status == 200
        assert response.headers["ETag"]
        assert response.read() == b""


def test_foreign_host_header_is_rejected(server: str) -> None:
    """Guards against DNS rebinding: the board is unauthenticated."""
    with pytest.raises(urllib.error.HTTPError) as excinfo:
        get(f"{server}/api/board", {"Host": "evil.example.com"})
    assert excinfo.value.code == 403


def test_localhost_host_header_is_accepted(decisions: Path) -> None:
    srv = serve(roots=(str(decisions),), port=0)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    port = srv.server_address[1]
    try:
        response = get(f"http://127.0.0.1:{port}/api/board", {"Host": f"localhost:{port}"})
        assert response.status == 200
    finally:
        srv.shutdown()
        srv.server_close()


def test_allow_host_accepts_only_the_named_host(decisions: Path) -> None:
    """--allow-host is for a reverse proxy that forwards the original Host."""
    srv = serve(roots=(str(decisions),), port=0, extra_hosts=("board.example.ts.net",))
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    port = srv.server_address[1]
    try:
        allowed = get(
            f"http://127.0.0.1:{port}/api/board",
            {"Host": f"board.example.ts.net:{port}"},
        )
        assert allowed.status == 200

        with pytest.raises(urllib.error.HTTPError) as excinfo:
            get(f"http://127.0.0.1:{port}/api/board", {"Host": "evil.example.ts.net"})
        assert excinfo.value.code == 403
    finally:
        srv.shutdown()
        srv.server_close()


class _ScannerStub:
    """Delegates to a real Scanner but lets a test intercept scan().

    Scanner uses `slots=True`, so its instances cannot be monkeypatched.
    """

    def __init__(self, inner: Scanner) -> None:
        self.inner = inner
        self.on_scan = None
        self.raise_on_scan: Exception | None = None

    def fingerprint(self):
        return self.inner.fingerprint()

    def scan(self):
        if self.raise_on_scan is not None:
            raise self.raise_on_scan
        board = self.inner.scan()
        if self.on_scan is not None:
            hook, self.on_scan = self.on_scan, None
            hook()
        return board


def test_initial_fingerprint_precedes_the_first_scan(decisions: Path) -> None:
    """A file written during the cold scan must still be picked up later.

    Fingerprinting after scanning would record the post-write state for a file
    the scan never saw, so refresh() would report no change forever.
    """
    stub = _ScannerStub(Scanner(roots=(str(decisions),)))
    extra = decisions / "task-ABC-9-written-mid-scan.md"
    stub.on_scan = lambda: extra.write_text(TASK.replace("ABC-1", "ABC-9"), encoding="utf-8")

    state = BoardState(stub, poll_seconds=60)  # type: ignore[arg-type]
    assert len(state.board.cards) == 1, "the mid-scan write should not be in the cold scan"
    assert state.refresh() is True, "file written during the cold scan was lost"
    assert len(state.board.cards) == 2


def test_failed_scan_does_not_swallow_the_change(decisions: Path) -> None:
    """If scan() raises, the fingerprint must not advance past the change."""
    stub = _ScannerStub(Scanner(roots=(str(decisions),)))
    state = BoardState(stub, poll_seconds=60)  # type: ignore[arg-type]

    target = decisions / "task-ABC-1-first.md"
    target.write_text(TASK.replace("planning", "done"), encoding="utf-8")

    stub.raise_on_scan = OSError("disk gone")
    with pytest.raises(OSError):
        state.refresh()

    stub.raise_on_scan = None
    assert state.refresh() is True, "the change was lost when the scan failed"
    assert state.board.cards[0].phase == "done"


ASK_WAITING = """\
Q1. どちらにしますか？

#### 待機状態
- state: waiting
- comment_url: https://linear.app/x/issue/ABC-1#comment-1234abcd
- posted_at: 2026-10-21T04:00:00Z
- deadline: 2026-10-21T08:00:00Z
"""


def write_ask(decisions: Path, text: str, mtime: int) -> Path:
    logs = decisions.parent.parent / "logs"
    logs.mkdir(exist_ok=True)
    path = logs / "ask-ABC-1-plan-20261021-1300.md"
    path.write_text(text, encoding="utf-8")
    os.utime(path, (mtime, mtime))
    return path


def test_board_api_includes_question_and_waiting_count(decisions: Path) -> None:
    write_ask(decisions, ASK_WAITING, 1_800_000_000)
    srv = serve(roots=(str(decisions),), port=0)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        payload = json.loads(get(f"http://127.0.0.1:{srv.server_address[1]}/api/board").read())
    finally:
        srv.shutdown()
        srv.server_close()
    assert payload["waitingCount"] == 1
    question = payload["cards"][0]["question"]
    assert question["summary"] == "どちらにしますか？"
    assert question["deadline"] == "2026-10-21T08:00:00Z"


def test_board_api_question_is_null_without_logs(server: str) -> None:
    payload = json.loads(get(f"{server}/api/board").read())
    assert payload["waitingCount"] == 0
    assert payload["cards"][0]["question"] is None


def test_resolving_a_question_bumps_version(decisions: Path) -> None:
    path = write_ask(decisions, ASK_WAITING, 1_800_000_000)
    state = BoardState(Scanner(roots=(str(decisions),)), poll_seconds=60)
    first = state.version
    assert state.board.cards[0].question is not None

    path.write_text(ASK_WAITING.replace("state: waiting", "state: resolved"), encoding="utf-8")
    os.utime(path, (1_800_000_100, 1_800_000_100))
    assert state.refresh() is True
    assert state.version == first + 1
    assert state.board.cards[0].question is None


def test_touching_an_ask_log_without_change_keeps_version(decisions: Path) -> None:
    path = write_ask(decisions, ASK_WAITING, 1_800_000_000)
    state = BoardState(Scanner(roots=(str(decisions),)), poll_seconds=60)
    first = state.version
    os.utime(path, (1_800_000_100, 1_800_000_100))
    assert state.refresh() is False, "same question content must keep the ETag"
    assert state.version == first


# -- --harness -------------------------------------------------------------

from taskboard.harness import HarnessPaths  # noqa: E402
from taskboard.server import HarnessOptions  # noqa: E402


@pytest.fixture()
def harness_paths(tmp_path: Path) -> HarnessPaths:
    root = tmp_path / "harness"
    paths = HarnessPaths(
        agents=str(root / "herdr-agents"),
        consult=str(root / "herdr-consult"),
        inbox=str(root / "inbox"),
        locks=str(root / "locks"),
        worktrees=str(root / "herdr-worktrees"),
    )
    for folder in (paths.agents, paths.consult, paths.inbox, paths.locks, paths.worktrees):
        os.makedirs(folder)
    Path(paths.agents, "child.json").write_text(
        json.dumps({"agent": "child", "pane": "w1:p2", "boss": "boss", "kind": "claude"})
    )
    return paths


@pytest.fixture()
def harness_server(decisions: Path, harness_paths: HarnessPaths) -> Iterator[str]:
    srv = serve(
        roots=(str(decisions),),
        port=0,
        poll_seconds=0.2,
        harness=HarnessOptions(paths=harness_paths, herdr=False),
    )
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        yield f"http://127.0.0.1:{srv.server_address[1]}"
    finally:
        srv.shutdown()
        srv.server_close()


def read_sse_events(url: str, count: int, timeout: float) -> list[tuple[str, str]]:
    """Collect `count` (event, data) pairs from an SSE stream."""
    events: list[tuple[str, str]] = []
    name = "message"
    with urllib.request.urlopen(url, timeout=timeout) as stream:
        for raw in stream:
            text = raw.decode().strip()
            if text.startswith("event:"):
                name = text.split(":", 1)[1].strip()
            elif text.startswith("data:"):
                events.append((name, text.split(":", 1)[1].strip()))
                name = "message"
                if len(events) >= count:
                    break
    return events


def test_activity_is_404_without_harness(server: str) -> None:
    with pytest.raises(urllib.error.HTTPError) as caught:
        get(f"{server}/api/activity")
    assert caught.value.code == 404


def test_activity_js_is_served(server: str) -> None:
    assert get(f"{server}/activity.js").status == 200


def test_activity_api_returns_agents_and_revalidates(harness_server: str) -> None:
    response = get(f"{harness_server}/api/activity")
    payload = json.loads(response.read())
    assert [a["name"] for a in payload["agents"]] == ["child"]
    assert payload["agents"][0]["status"] == "unknown"  # --no-herdr
    assert payload["herdr"]["ok"] is False
    etag = response.headers["ETag"]
    with pytest.raises(urllib.error.HTTPError) as caught:
        get(f"{harness_server}/api/activity", {"If-None-Match": etag})
    assert caught.value.code == 304


def test_activity_rejects_foreign_host(harness_server: str) -> None:
    with pytest.raises(urllib.error.HTTPError) as caught:
        get(f"{harness_server}/api/activity", {"Host": "evil.example"})
    assert caught.value.code == 403


def test_sse_replays_both_topics_and_keeps_change_numeric(harness_server: str) -> None:
    events = read_sse_events(f"{harness_server}/events", 2, timeout=5)
    assert [name for name, _ in events] == ["change", "activity"]
    assert all(data.isdigit() for _, data in events)


def test_new_inbox_item_emits_an_activity_event(
    harness_server: str, harness_paths: HarnessPaths
) -> None:
    received: list[tuple[str, str]] = []
    ready = threading.Event()

    def listen() -> None:
        ready.set()
        received.extend(read_sse_events(f"{harness_server}/events", 3, timeout=10))

    listener = threading.Thread(target=listen, daemon=True)
    listener.start()
    ready.wait(timeout=5)
    time.sleep(0.4)

    boss = Path(harness_paths.inbox, "boss")
    boss.mkdir()
    (boss / "child-20261120-110000.question.md").write_text(
        "from: child\nto: boss\nat: 2026-11-20T11:00:00+09:00\nkind: question\n\nWhich?\n"
    )
    started = time.monotonic()
    listener.join(timeout=10)

    assert len(received) == 3, received
    assert received[2][0] == "activity"
    assert int(received[2][1]) > int(received[1][1])
    assert time.monotonic() - started < 3
    payload = json.loads(get(f"{harness_server}/api/activity").read())
    assert payload["counts"]["attention"] == 1
    assert payload["agents"][0]["unreadFrom"] == {"question": 1}


def test_hidden_attribute_beats_every_display_rule() -> None:
    # `.tabs { display: flex }` used to beat the UA's [hidden], so the tabs
    # showed without --harness. One global rule covers every element.
    css = (Path(__file__).parent.parent / "taskboard" / "static" / "style.css").read_text()
    assert re.search(r"(?m)^\[hidden\]\s*\{\s*display:\s*none\s*!important;\s*\}", css)
