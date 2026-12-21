"""Router tests: two fake Splash nodes behind a single router."""

from __future__ import annotations

import json
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from http.server import ThreadingHTTPServer
from typing import Callable

import pytest

from tests.fakenode import FakeNode
from squad import __version__
from squad.pool import Pool
from squad.router import RouterConfig, make_server


@dataclass
class Rig:
    url: str
    a: FakeNode
    b: FakeNode
    server: ThreadingHTTPServer
    pool: Pool
    poll_once: Callable[[], None]


def _start(cfg: RouterConfig) -> tuple[ThreadingHTTPServer, Pool, Callable[[], None], threading.Thread]:
    server, pool, poll_once = make_server(cfg)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    poll_once()
    return server, pool, poll_once, thread


def _stop(server: ThreadingHTTPServer, thread: threading.Thread, nodes: list[FakeNode]) -> None:
    server.shutdown()
    server.server_close()
    thread.join(timeout=5)
    for node in nodes:
        node.stop()


@pytest.fixture
def rig() -> Rig:
    a = FakeNode("node-a").start()
    b = FakeNode("node-b").start()
    cfg = RouterConfig(nodes=[a.url, b.url], host="127.0.0.1", port=0)
    server, pool, poll_once, thread = _start(cfg)
    try:
        yield Rig(url=f"http://127.0.0.1:{server.server_address[1]}", a=a, b=b,
                  server=server, pool=pool, poll_once=poll_once)
    finally:
        _stop(server, thread, [a, b])


# -- client helpers --------------------------------------------------------
def _send(req: urllib.request.Request, timeout: float = 8.0) -> tuple[int, bytes, object]:
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read(), resp.headers
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read(), exc.headers


def _post(url: str, body: object | None = None, headers: dict | None = None,
          timeout: float = 8.0) -> tuple[int, bytes, object]:
    payload = {"messages": [{"role": "user", "content": "hello"}]} if body is None else body
    req = urllib.request.Request(url, data=json.dumps(payload).encode(), method="POST")
    req.add_header("Content-Type", "application/json")
    for name, value in (headers or {}).items():
        req.add_header(name, value)
    return _send(req, timeout)


def _get(url: str, timeout: float = 8.0) -> tuple[int, bytes, object]:
    return _send(urllib.request.Request(url), timeout)


def _run_parallel(count: int, target: Callable[[int], None]) -> float:
    threads = [threading.Thread(target=target, args=(i,)) for i in range(count)]
    started = time.monotonic()
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=8)
    return time.monotonic() - started


# -- tests -----------------------------------------------------------------
def test_three_requests_queue_on_two_nodes(rig: Rig) -> None:
    rig.a.delay_s = 0.5
    rig.b.delay_s = 0.5
    replies: list[tuple[int, bytes]] = []
    lock = threading.Lock()

    def worker(i: int) -> None:
        # a distinct first user message: three different conversations, so the
        # pool spreads them over both nodes instead of queueing them on one.
        body = {"messages": [{"role": "user", "content": f"hello {i}"}]}
        status, resp, _ = _post(rig.url + "/v1/chat/completions", body)
        with lock:
            replies.append((status, resp))

    elapsed = _run_parallel(3, worker)

    assert len(replies) == 3
    assert all(status == 200 for status, _ in replies)
    assert rig.a.max_active == 1 and rig.b.max_active == 1
    assert rig.a.count + rig.b.count == 3
    assert elapsed >= 0.9  # the third request waited for a free slot


def test_same_session_id_stays_on_one_node(rig: Rig) -> None:
    for turn in range(3):
        body = {"messages": [{"role": "user", "content": f"turn {turn}"}]}
        status, _, _ = _post(rig.url + "/v1/chat/completions", body, {"X-Session-Id": "conv-1"})
        assert status == 200
    assert (rig.a.count, rig.b.count) in [(3, 0), (0, 3)]


def test_same_conversation_stays_on_one_node(rig: Rig) -> None:
    first = {"role": "user", "content": "hello"}
    for turn in range(3):
        messages = [first, {"role": "assistant", "content": "hi"},
                    {"role": "user", "content": f"turn {turn}"}]
        status, _, _ = _post(rig.url + "/v1/chat/completions", {"messages": messages})
        assert status == 200
    assert (rig.a.count, rig.b.count) in [(3, 0), (0, 3)]


def test_down_node_is_skipped(rig: Rig) -> None:
    rig.a.stop()
    rig.poll_once()
    for _ in range(3):
        status, _, _ = _post(rig.url + "/v1/chat/completions")
        assert status == 200
    assert rig.b.count == 3
    assert rig.a.count == 0
    status, body, _ = _get(rig.url + "/status")
    assert status == 200
    node = next(n for n in json.loads(body)["nodes"] if n["url"] == rig.a.url)
    assert node["ready"] is False


def test_failing_node_is_retried_on_another(rig: Rig) -> None:
    rig.a.status = 503
    rig.a.body = json.dumps({"error": {"message": "engine_recovering",
                                       "type": "server_error",
                                       "code": "engine_recovering"}}).encode()
    status, _, _ = _post(rig.url + "/v1/chat/completions")
    assert status == 200
    assert rig.a.count == 1
    assert rig.b.count == 1


def test_client_error_is_relayed_asis(rig: Rig) -> None:
    payload = json.dumps({"error": {"message": "bad messages",
                                   "type": "invalid_request_error",
                                   "code": "invalid_messages"}}).encode()
    rig.a.status = 400
    rig.a.body = payload
    rig.b.status = 400
    rig.b.body = payload
    status, body, _ = _post(rig.url + "/v1/chat/completions", {"messages": []})
    assert status == 400
    assert body == payload


def test_no_node_error_mode(rig: Rig) -> None:
    rig.a.stop()
    rig.b.stop()
    rig.poll_once()
    status, body, headers = _post(rig.url + "/v1/chat/completions")
    assert status == 503
    assert headers.get("Retry-After") == "2"
    error = json.loads(body)["error"]
    assert error["code"] == "no_node_available"
    assert error["type"] == "server_error"


def test_no_node_wait_mode() -> None:
    a = FakeNode("node-a").start()
    b = FakeNode("node-b").start()
    cfg = RouterConfig(nodes=[a.url, b.url], host="127.0.0.1", port=0, when_down="wait")
    server, pool, poll_once, thread = _start(cfg)
    url = f"http://127.0.0.1:{server.server_address[1]}"
    try:
        a.ready = False
        b.ready = False
        poll_once()
        replies: list[tuple[int, bytes]] = []

        def worker() -> None:
            status, body, _ = _post(url + "/v1/chat/completions")
            replies.append((status, body))

        t = threading.Thread(target=worker, daemon=True)
        t.start()
        queued = False
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            _, body, _ = _get(url + "/status")
            if json.loads(body)["queue"] >= 1:
                queued = True
                break
            time.sleep(0.05)
        assert queued
        assert t.is_alive()  # the request waits, it is not refused

        a.ready = True  # the node comes back
        poll_once()
        t.join(timeout=8)
        assert not t.is_alive()
        assert replies and replies[0][0] == 200
    finally:
        _stop(server, thread, [a, b])


def test_slots_are_read_from_the_node(rig: Rig) -> None:
    rig.a.ready = False
    rig.b.ready = False
    rig.poll_once()
    rig.a.slots = 2
    rig.a.ready = True
    rig.poll_once()  # A is ready again, with 2 slots
    rig.a.delay_s = 0.4
    replies: list[int] = []
    lock = threading.Lock()

    def worker(_i: int) -> None:
        # B is down: both requests go to A, which has 2 slots.
        status, _, _ = _post(rig.url + "/v1/chat/completions")
        with lock:
            replies.append(status)

    elapsed = _run_parallel(2, worker)

    assert replies == [200, 200]
    assert rig.a.count == 2
    assert rig.a.max_active == 2  # both requests ran at the same time
    assert elapsed < 0.7


def test_status_page_and_json(rig: Rig) -> None:
    status, body, _ = _get(rig.url + "/")
    assert status == 200
    text = body.decode()
    assert rig.a.url in text
    assert rig.b.url in text
    assert 'http-equiv="refresh" content="2"' in text

    status, body, _ = _get(rig.url + "/status")
    assert status == 200
    data = json.loads(body)
    assert data["version"] == __version__
    assert data["queue"] == 0
    assert len(data["nodes"]) == 2


def test_same_request_sent_together_goes_to_both_nodes(rig: Rig) -> None:
    for node in (rig.a, rig.b):
        node.slots = 4
        node.delay_s = 0.3
    rig.poll_once()
    _run_parallel(2, lambda _i: _post(rig.url + "/v1/chat/completions"))
    nodes = {n["url"]: n["served"] for n in rig.pool.snapshot()["nodes"]}
    assert nodes == {rig.a.url: 1, rig.b.url: 1}


def test_a_finished_turn_lets_the_next_one_find_its_node(rig: Rig) -> None:
    chat = {"X-Session-Id": "chat"}
    held = rig.pool.acquire("other")  # keeps node-a busy, so the conversation starts on node-b
    assert held == rig.a.url
    assert _post(rig.url + "/v1/chat/completions", headers=chat)[0] == 200
    rig.pool.release(held, True, "other")
    assert _post(rig.url + "/v1/chat/completions", headers=chat)[0] == 200
    nodes = {n["url"]: n["served"] for n in rig.pool.snapshot()["nodes"]}
    assert nodes[rig.b.url] == 2
