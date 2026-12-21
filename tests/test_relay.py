"""Tests for squad.relay, run against a fake Splash node."""

from __future__ import annotations

import json
import socket
import time

from squad.relay import fetch, relay
from tests.fakenode import FakeNode


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def _relay(url: str, path: str = "/v1/chat/completions",
           body: bytes = b'{"model":"fake/model"}', content_type: str | None = None,
           timeout_s: float = 5.0, on_chunk=None):
    """Relay one request and collect what the client would have received."""
    head: list[tuple[int, list[tuple[str, str]]]] = []
    chunks: list[bytes] = []

    def write_head(status: int, headers: list[tuple[str, str]]) -> None:
        head.append((status, list(headers)))

    def write_chunk(block: bytes) -> None:
        chunks.append(block)
        if on_chunk is not None:
            on_chunk(block)

    outcome, status = relay(url, path, body, content_type, write_head, write_chunk, timeout_s)
    return outcome, status, head, b"".join(chunks)


def test_json_200_is_copied_verbatim() -> None:
    with FakeNode("alpha") as node:
        payload = {
            "id": "chatcmpl-1",
            "object": "chat.completion",
            "model": node.model,
            "choices": [{
                "index": 0,
                "message": {"role": "assistant", "content": "hi from alpha"},
                "finish_reason": "stop",
            }],
        }
        node.body = json.dumps(payload).encode()

        outcome, status, head, body = _relay(node.url)

        assert outcome == "done"
        assert status == 200
        assert body == node.body
        assert len(head) == 1
        headers = dict(head[0][1])
        assert head[0][0] == 200
        assert headers["Content-Type"] == "application/json"
        assert headers["Content-Length"] == str(len(node.body))
        assert headers["Connection"] == "close"
        assert node.count == 1
        assert node.last_body == b'{"model":"fake/model"}'


def test_400_context_length_exceeded_is_relayed_as_done() -> None:
    with FakeNode("beta") as node:
        error = {
            "error": {
                "message": "This model's maximum context length is 4097 tokens.",
                "type": "invalid_request_error",
                "code": "context_length_exceeded",
            }
        }
        node.status = 400
        node.body = json.dumps(error).encode()

        outcome, status, head, body = _relay(node.url)

        assert outcome == "done"
        assert status == 400
        assert body == node.body
        assert head[0][0] == 400
        assert dict(head[0][1])["Content-Type"] == "application/json"


def test_503_is_retry_and_nothing_is_written() -> None:
    with FakeNode("gamma") as node:
        node.status = 503
        node.body = b'{"error":"overloaded"}'

        outcome, status, head, body = _relay(node.url)

        assert outcome == "retry"
        assert status == 503
        assert head == []
        assert body == b""


def test_closed_port_is_retry() -> None:
    url = f"http://127.0.0.1:{_free_port()}"

    outcome, status, head, body = _relay(url)

    assert outcome == "retry"
    assert status is None
    assert head == []
    assert body == b""


def test_sse_first_block_arrives_before_the_end_of_the_stream() -> None:
    with FakeNode("delta") as node:
        node.stream_events = 3
        node.delay_s = 0.3
        stamps: list[float] = []
        start = time.monotonic()

        outcome, status, head, body = _relay(
            node.url, on_chunk=lambda block: stamps.append(time.monotonic())
        )

        end = time.monotonic()
        assert outcome == "done"
        assert status == 200
        assert dict(head[0][1])["Content-Type"] == "text/event-stream"
        assert stamps, "no block received"
        # the first block comes right away, the stream keeps going for ~0.9 s
        assert stamps[0] - start < 0.5
        assert stamps[-1] - start > 0.5
        assert end - start > 0.5
        text = body.decode()
        assert text.count("data: ") == 4
        assert text.rstrip().endswith("data: [DONE]")


def test_fetch_on_closed_port_is_unreachable() -> None:
    url = f"http://127.0.0.1:{_free_port()}"

    assert fetch(url, "/ready", 2.0) == (0, b"")
