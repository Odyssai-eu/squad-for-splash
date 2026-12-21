"""Squad for Splash: one HTTP server in front of several Splash nodes."""

from __future__ import annotations

import html
import json
import threading
import time
import urllib.parse
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Callable

from . import __version__
from .pool import Pool
from .relay import fetch, relay
from .session import session_key

RELAY_ATTEMPTS = 2
NO_NODE_MESSAGE = "no Splash node is ready"


class Server(ThreadingHTTPServer):
    """The HTTP server of Squad.

    `socketserver` lets 5 connections wait to be accepted and macOS drops the rest, so a burst of clients
    lost some before they reached the queue. 128 is the most macOS allows (`kern.ipc.somaxconn`).
    """

    request_queue_size = 128
    daemon_threads = True


@dataclass
class RouterConfig:
    """What the router needs to know about its nodes."""

    nodes: list[str]
    host: str = "0.0.0.0"
    port: int = 8800
    poll_interval_s: float = 2.0
    relay_timeout_s: float = 900.0
    affinity_ttl_s: float = 1800.0
    when_down: str = "error"   # "error" or "wait", passed to Pool


# -- error bodies (OpenAI format) -----------------------------------------
def _error(message: str, type_: str, code: str) -> bytes:
    return json.dumps({"error": {"message": message, "type": type_, "code": code}}).encode()


def _not_found() -> bytes:
    return _error("not found", "invalid_request_error", "not_found")


def _length_required() -> bytes:
    return _error("Content-Length is required", "invalid_request_error", "length_required")


def _no_node() -> bytes:
    return _error(NO_NODE_MESSAGE, "server_error", "no_node_available")


# -- polling ---------------------------------------------------------------
def _read_slots(url: str) -> int:
    """`memory_plan.budget.concurrent_requests`, 1 when it is missing or unreadable."""
    status, body = fetch(url, "/status", 2)
    if status != 200:
        return 1
    try:
        value = json.loads(body)["memory_plan"]["budget"]["concurrent_requests"]
    except Exception:
        return 1
    if isinstance(value, bool) or not isinstance(value, int) or value < 1:
        return 1
    return value


def _read_model(url: str) -> str | None:
    status, body = fetch(url, "/v1/models", 2)
    if status != 200:
        return None
    try:
        model = json.loads(body)["data"][0]["id"]
    except Exception:
        return None
    return model if isinstance(model, str) else None


def _poll_node(pool: Pool, url: str, already_ready: bool) -> None:
    status, _ = fetch(url, "/ready", 2)
    if status != 200:
        pool.set_ready(url, False)
        return
    if already_ready:
        return  # slots and model were read when the node came up
    pool.set_ready(url, True, _read_slots(url), _read_model(url))


# -- the handler -----------------------------------------------------------
class _Handler(BaseHTTPRequestHandler):
    """Serves the status pages and relays /v1/ calls to the pool."""

    protocol_version = "HTTP/1.1"
    server_version = "squad-router/" + __version__
    sys_version = ""

    @property
    def cfg(self) -> RouterConfig:
        return self.server.cfg

    @property
    def pool(self) -> Pool:
        return self.server.pool

    def log_message(self, fmt: str, *args: object) -> None:
        pass  # silence request logging

    # -- local responses ---------------------------------------------------
    def _send(self, status: int, body: bytes, content_type: str,
               extra: tuple[tuple[str, str], ...] = ()) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for name, value in extra:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def _send_json(self, status: int, body: bytes,
                   extra: tuple[tuple[str, str], ...] = ()) -> None:
        self._send(status, body, "application/json", extra)

    def _send_no_node(self) -> None:
        self._send_json(503, _no_node(), (("Retry-After", "2"),))

    def _index(self) -> None:
        snap = self.pool.snapshot()
        rows = []
        for node in snap.get("nodes", []):
            cells = (
                node.get("url", ""),
                "ready" if node.get("ready") else "down",
                node.get("slots", 0),
                node.get("inflight", 0),
                node.get("served", 0),
                node.get("failed", 0),
                node.get("model") or "-",
            )
            rows.append("<tr>" + "".join("<td>" + html.escape(str(c)) + "</td>" for c in cells) + "</tr>")
        page = (
            "<!doctype html>\n"
            '<html lang="en"><head><meta charset="utf-8">'
            '<meta http-equiv="refresh" content="2">'
            "<title>Squad for Splash</title></head><body>\n"
            "<h1>Squad for Splash</h1>\n"
            "<p>waiting requests: " + html.escape(str(snap.get("queue", 0))) + "</p>\n"
            "<table>\n"
            "<thead><tr><th>URL</th><th>state</th><th>slots</th><th>inflight</th>"
            "<th>served</th><th>failed</th><th>model</th></tr></thead>\n"
            "<tbody>" + "".join(rows) + "</tbody>\n"
            "</table>\n</body></html>\n"
        )
        self._send(200, page.encode(), "text/html; charset=utf-8")

    def _status(self) -> None:
        snap = self.pool.snapshot()
        snap["version"] = __version__
        self._send_json(200, json.dumps(snap).encode())

    def _models(self) -> None:
        url = None
        for node in self.pool.snapshot().get("nodes", []):
            if node.get("ready"):
                url = node.get("url")
                break
        if url is None:
            self._send_no_node()
            return
        status, body = fetch(url, "/v1/models", self.cfg.relay_timeout_s)
        if status == 0:
            self._send_no_node()
            return
        self._send_json(status, body or b"")

    # -- requests ----------------------------------------------------------
    def do_GET(self) -> None:
        path = urllib.parse.urlsplit(self.path).path
        if path == "/":
            self._index()
        elif path == "/status":
            self._status()
        elif path == "/v1/models":
            self._models()
        else:
            self._send_json(404, _not_found())

    def do_POST(self) -> None:
        raw = self._read_body()
        path = urllib.parse.urlsplit(self.path).path
        if not path.startswith("/v1/"):
            self._send_json(404, _not_found())
            return
        if raw is None:
            self._send_json(411, _length_required())
            return
        self._inference(path, raw)

    def _read_body(self) -> bytes | None:
        """The request body, or None when Content-Length is missing."""
        length = self.headers.get("Content-Length")
        if length is None:
            return None
        try:
            size = max(0, int(length))
        except ValueError:
            size = 0
        return self.rfile.read(size) if size else b""

    def _inference(self, path: str, raw: bytes) -> None:
        try:
            body = json.loads(raw)
        except Exception:
            body = None  # unreadable body: still relayed, the node answers 400 or 415
        session = session_key(body, self.headers)
        tried: set[str] = set()
        while True:
            url = self.pool.acquire(session, frozenset(tried))
            if url is None:
                self.close_connection = True
                self._send_no_node()
                return
            outcome, code = self._relay(url, path, raw)
            if outcome == "retry":
                # nothing reached the client: try another node, this one is down
                self.pool.release(url, False, session)
                self.pool.set_ready(url, False)  # the poller will bring it back
                tried.add(url)
                if len(tried) >= RELAY_ATTEMPTS:
                    self.close_connection = True
                    self._send_no_node()
                    return
                continue
            ok = outcome == "done" and code is not None and 200 <= code < 300
            self.pool.release(url, ok, session)
            if outcome != "done":
                self.close_connection = True
            return

    def _relay(self, url: str, path: str, raw: bytes) -> tuple[str, int | None]:
        """One relay attempt; returns (outcome, status)."""
        head: dict[str, int | None] = {"code": None}

        def write_head(code: int, headers: list[tuple[str, str]]) -> None:
            head["code"] = code
            self.send_response(code)
            for name, value in headers:
                self.send_header(name, value)
            self.end_headers()
            self.close_connection = True  # the node's headers say Connection: close

        def write_chunk(block: bytes) -> None:
            self.wfile.write(block)
            self.wfile.flush()

        try:
            outcome, code = relay(url, path, raw, self.headers.get("Content-Type"),
                                  write_head, write_chunk, self.cfg.relay_timeout_s)
        except Exception:
            outcome, code = "broken", None
        if code is None:
            code = head["code"]
        return outcome, code


# -- entry points ----------------------------------------------------------
def make_server(cfg: RouterConfig) -> tuple[ThreadingHTTPServer, Pool, Callable[[], None]]:
    """Build the server, the pool and the poller. Starts nothing."""
    pool = Pool(cfg.nodes, affinity_ttl_s=cfg.affinity_ttl_s, when_down=cfg.when_down)
    server = Server((cfg.host, cfg.port), _Handler)
    server.cfg = cfg
    server.pool = pool

    def poll_once() -> None:
        ready = {n["url"] for n in pool.snapshot().get("nodes", []) if n.get("ready")}
        for url in cfg.nodes:
            _poll_node(pool, url, url in ready)

    return server, pool, poll_once


def serve(cfg: RouterConfig) -> None:
    """Poll the nodes in a daemon thread, then serve forever."""
    server, _pool, poll_once = make_server(cfg)

    def loop() -> None:
        poll_once()
        while True:
            time.sleep(cfg.poll_interval_s)
            poll_once()

    threading.Thread(target=loop, daemon=True).start()
    server.serve_forever()
