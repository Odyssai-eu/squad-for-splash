"""A fake Splash node: a small OpenAI-compatible HTTP server used by the tests."""

from __future__ import annotations

import json
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


class _Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    node: "FakeNode"

    def handle_error(self, request, client_address) -> None:
        pass  # silence broken pipes from clients that go away


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    server_version = "FakeNode/1.0"
    sys_version = ""

    @property
    def node(self) -> "FakeNode":
        return self.server.node

    def log_message(self, fmt, *args) -> None:
        pass  # silence request logging

    # -- response helpers ------------------------------------------------
    def _send(self, status: int, body: bytes, content_type: str,
              extra: tuple[tuple[str, str], ...] = ()) -> None:
        self.close_connection = True
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for name, value in extra:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def _send_json(self, status: int, payload: Any,
                   extra: tuple[tuple[str, str], ...] = ()) -> None:
        self._send(status, json.dumps(payload).encode(), "application/json", extra)

    def _stream(self, node: "FakeNode") -> None:
        # SSE: no Content-Length, the connection is closed at the end.
        self.close_connection = True
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        for i in range(node.stream_events):
            if i:
                time.sleep(node.delay_s)
            event = {
                "id": "fake",
                "object": "chat.completion.chunk",
                "model": node.model,
                "choices": [{
                    "index": 0,
                    "delta": {"role": "assistant", "content": "hi from " + node.name},
                    "finish_reason": None,
                }],
            }
            self.wfile.write(b"data: " + json.dumps(event).encode() + b"\n\n")
            self.wfile.flush()
        time.sleep(node.delay_s)
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()

    # -- counters ---------------------------------------------------------
    def _begin(self, raw: bytes) -> None:
        node = self.node
        with node._lock:
            node.count += 1
            node.active += 1
            node.max_active = max(node.max_active, node.active)
            node.last_body = raw

    def _end(self) -> None:
        node = self.node
        with node._lock:
            node.active -= 1

    # -- routes -----------------------------------------------------------
    def do_GET(self) -> None:
        node = self.node
        path = urllib.parse.urlsplit(self.path).path
        if path == "/ready":
            if node.ready:
                self._send_json(200, {"status": "ok"})
            else:
                self._send_json(503, {"status": "unavailable"})
        elif path == "/status":
            self._send_json(200, {"memory_plan": {"budget": {"concurrent_requests": node.slots}}})
        elif path == "/v1/models":
            self._send_json(200, {"object": "list", "data": [{"id": node.model}]})
        else:
            self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        node = self.node
        path = urllib.parse.urlsplit(self.path).path
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length > 0 else b""
        if not path.startswith("/v1/"):
            self._send_json(404, {"error": "not found"})
            return
        self._begin(raw)
        try:
            if node.status == 200 and node.stream_events > 0:
                self._stream(node)
                return
            if node.delay_s:
                time.sleep(node.delay_s)
            body = node.body if node.body is not None else node.default_body()
            self._send(node.status, body, "application/json", (("X-Fake-Node", node.name),))
        finally:
            self._end()


class FakeNode:
    """A Splash node on a free port, served in a daemon thread.

    Every attribute can be changed at any time; it is read on each request.
    """

    def __init__(self, name: str = "fake-node") -> None:
        self.name = name
        self.ready = True
        self.slots = 1
        self.model = "fake/model"
        self.status = 200
        self.body: bytes | None = None  # None = default chat completion JSON
        self.delay_s = 0.0
        self.stream_events = 0  # 0 = JSON, N > 0 = SSE with N events
        # counters
        self.active = 0
        self.max_active = 0
        self.count = 0
        self.last_body: bytes = b""
        self._lock = threading.Lock()
        self._started = False
        self._server = _Server(("127.0.0.1", 0), _Handler)
        self._server.node = self
        self.port = self._server.server_address[1]
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.port}"

    def default_body(self) -> bytes:
        payload = {
            "id": "fake",
            "object": "chat.completion",
            "model": self.model,
            "choices": [{
                "index": 0,
                "message": {"role": "assistant", "content": "hi from " + self.name},
                "finish_reason": "stop",
            }],
        }
        return json.dumps(payload).encode()

    def start(self) -> "FakeNode":
        if not self._started:
            self._thread.start()
            self._started = True
        return self

    def stop(self) -> None:
        if self._started:
            self._server.shutdown()
            self._thread.join(timeout=5)
            self._started = False
        self._server.server_close()

    def __enter__(self) -> "FakeNode":
        return self.start()

    def __exit__(self, *exc) -> bool:
        self.stop()
        return False
