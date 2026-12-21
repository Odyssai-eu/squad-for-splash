#!/usr/bin/env python3
"""A fake `splash` launcher, used by tests/test_splash.py.

It mimics the parts of `splash serve` that Squad watches: it prints the
`Downloading ...` progress lines, serves `GET /ready` and dies on demand.
Everything is driven by the environment so a test can pick the behaviour:

    FAKE_SPLASH_DOWNLOAD_STEPS  int, 0 by default: print that many progress lines
    FAKE_SPLASH_EXIT            int: print a fatal line and exit with this code
    FAKE_SPLASH_ARGS_FILE       path: write the received argv there as JSON

Usage: ``fake_splash_launcher.py serve --model M ... --host H --port P``.
"""

from __future__ import annotations

import json
import os
import signal
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

REPO = "incoai/Qwen3.8-27B-DFlash2"
TOTAL_GB = 32.04
STEP_DELAY_S = 0.05


def _parse_args(argv: list[str]) -> tuple[str | None, int | None]:
    """Read --model and --port, ignore everything else."""
    model: str | None = None
    port: int | None = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--model" and i + 1 < len(argv):
            model = argv[i + 1]
            i += 2
            continue
        if arg.startswith("--model="):
            model = arg.split("=", 1)[1]
            i += 1
            continue
        if arg == "--port" and i + 1 < len(argv):
            port = int(argv[i + 1])
            i += 2
            continue
        if arg.startswith("--port="):
            port = int(arg.split("=", 1)[1])
            i += 1
            continue
        i += 1
    return model, port


def _download(steps: int) -> None:
    for i in range(steps):
        done = TOTAL_GB * (i + 1) / steps
        percent = int(100 * (i + 1) / steps)
        print(
            f"Downloading {REPO}: {done:.2f} of {TOTAL_GB:.2f} GB ({percent}%)",
            flush=True,
        )
        time.sleep(STEP_DELAY_S)


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    server_version = "FakeSplash/1.0"
    sys_version = ""

    def log_message(self, fmt, *args) -> None:
        pass  # silence request logging

    def _send(self, status: int, payload: dict) -> None:
        body = json.dumps(payload).encode()
        self.close_connection = True
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        path = urllib.parse.urlsplit(self.path).path
        if path == "/ready":
            self._send(200, {"status": "ready"})
        elif path == "/v1/models":
            self._send(200, {"object": "list", "data": [{"id": "fake/model"}]})
        else:
            self._send(404, {"error": "not found"})


def _on_term(signum, frame) -> None:
    raise SystemExit(0)


def main(argv: list[str]) -> int:
    _model, port = _parse_args(argv)

    args_file = os.environ.get("FAKE_SPLASH_ARGS_FILE")
    if args_file:
        Path(args_file).write_text(json.dumps(list(argv)))

    steps = int(os.environ.get("FAKE_SPLASH_DOWNLOAD_STEPS") or 0)
    if steps > 0:
        _download(steps)

    exit_code = os.environ.get("FAKE_SPLASH_EXIT")
    if exit_code is not None and exit_code.strip():
        print("fatal: fake failure", flush=True)
        return int(exit_code.strip())

    if port is None:
        print("fatal: no --port given", file=sys.stderr, flush=True)
        return 2

    signal.signal(signal.SIGTERM, _on_term)
    signal.signal(signal.SIGINT, _on_term)
    server = ThreadingHTTPServer(("127.0.0.1", port), _Handler)
    server.daemon_threads = True
    try:
        server.serve_forever(poll_interval=0.05)
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
