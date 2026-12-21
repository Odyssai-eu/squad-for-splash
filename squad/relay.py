"""Relay an inference request to a Splash node and copy its response back."""

from __future__ import annotations

import http.client
import urllib.parse
from typing import Callable

RETRY_STATUSES = (502, 503, 504)
RELAYED_HEADERS = ("Content-Type", "Content-Length", "Cache-Control", "Retry-After")
COPY_BLOCK = 64 * 1024
CONNECT_TIMEOUT_S = 5.0


def _host_port(url: str) -> tuple[str, int]:
    """Split "http://127.0.0.1:8000" into (host, port); the port defaults to 80."""
    parts = urllib.parse.urlsplit(url)
    return parts.hostname or "127.0.0.1", parts.port or 80


def relay(
    url: str,
    path: str,
    raw_body: bytes,
    content_type: str | None,
    write_head: Callable[[int, list[tuple[str, str]]], None],
    write_chunk: Callable[[bytes], None],
    timeout_s: float,
) -> tuple[str, int | None]:
    """POST `path` to the node at `url` and copy the answer to the client.

    Outcomes:
      "retry"       - connection, timeout or response-header failure, or a 502/503/504
                      status; nothing has been written to the client;
      "done"        - the response was copied in full, any other status included
                      (4xx and 500 are relayed, never replayed);
      "client_gone" - the client left during the copy; the node connection is closed at once;
      "broken"      - the node cut the stream after the first byte; no replay.

    `write_head` is called once, at the first byte; `write_chunk` for every block read,
    without waiting for a full block, so SSE stays continuous.
    The second element of the tuple is the node status, or None when there was none.
    """
    host, port = _host_port(url)
    headers = {
        "Content-Type": content_type or "application/json",
        "Connection": "close",
    }
    conn = http.client.HTTPConnection(host, port, timeout=CONNECT_TIMEOUT_S)
    try:
        try:
            conn.connect()
            conn.sock.settimeout(timeout_s)
            conn.request("POST", path, body=raw_body, headers=headers)
            resp = conn.getresponse()
        except (OSError, http.client.HTTPException):
            return "retry", None
        status = resp.status
        if status in RETRY_STATUSES:
            return "retry", status
        copied = [(name, resp.getheader(name)) for name in RELAYED_HEADERS]
        copied = [(name, value) for name, value in copied if value is not None]
        try:
            write_head(status, [*copied, ("Connection", "close")])
        except OSError:
            return "client_gone", status
        while True:
            try:
                block = resp.read1(COPY_BLOCK)
            except (OSError, http.client.HTTPException):
                return "broken", status
            if not block:
                return "done", status
            try:
                write_chunk(block)
            except OSError:
                return "client_gone", status
    finally:
        conn.close()


def fetch(url: str, path: str, timeout_s: float) -> tuple[int, bytes]:
    """Plain GET; any failure (refused, timeout, invalid answer) gives (0, b"")."""
    host, port = _host_port(url)
    conn = http.client.HTTPConnection(host, port, timeout=timeout_s)
    try:
        conn.request("GET", path)
        resp = conn.getresponse()
        return resp.status, resp.read()
    except Exception:
        return 0, b""
    finally:
        conn.close()
