"""Find, launch and watch the Splash server (the worker side of Squad).

Splash is a local LLM server for Apple silicon that Squad never bundles: it is
either already on the machine (an executable launcher, or an archive Squad
downloaded and verified earlier) or nowhere to be found.  This module turns a
:class:`Recipe` (the ``splash.json`` format) into a command line, runs it,
reads its download progress and restarts it when it dies.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import threading
import time
import urllib.request
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from squad import node

__all__ = [
    "DEFAULT_LAUNCHER_PATHS",
    "HOME_LAUNCHER",
    "SYSTEM_LAUNCHERS",
    "Recipe",
    "SplashCommand",
    "SplashProcess",
    "find_splash",
]

#: Environment variable naming an explicit Splash launcher.
SPLASH_ENV = "SQUAD_SPLASH"
#: Name of the launcher looked up on ``PATH``.
LAUNCHER_NAME = "splash"
#: Default launcher path relative to the home directory.
HOME_LAUNCHER = ".local/bin/splash"
#: System launcher paths; tests monkeypatch this tuple.
SYSTEM_LAUNCHERS: tuple[str, ...] = ("/opt/homebrew/bin/splash", "/usr/local/bin/splash")
#: The default launcher paths, the first one relative to the home directory.
DEFAULT_LAUNCHER_PATHS: tuple[str, ...] = (HOME_LAUNCHER, *SYSTEM_LAUNCHERS)

#: Arguments Squad fixes itself, a recipe is not allowed to set them.
FORBIDDEN_SERVE_ARGS = frozenset({"--host", "--port", "--model"})

#: Progress lines printed by Splash while it downloads a model.
DOWNLOAD_RE = re.compile(r"Downloading (\S+): ([0-9.]+) of ([0-9.]+) GB \(([0-9]+)%\)")

#: Number of output lines kept for the error message.
TAIL_LINES = 10
#: Timeout of a single ``/ready`` probe.
READY_TIMEOUT_S = 2.0
#: Granularity of the "is the process still alive" loop.
EXIT_POLL_S = 0.05


@dataclass(frozen=True)
class Recipe:
    """A Splash recipe: the model to serve plus the extra ``serve`` arguments."""

    model: str
    serve: tuple[str, ...] = ()

    @classmethod
    def from_json(cls, obj: Any) -> "Recipe":
        """Build a recipe from its JSON form, refusing what Squad fixes."""
        if not isinstance(obj, dict):
            raise ValueError("a recipe is a JSON object")
        model = obj.get("model")
        if not isinstance(model, str):
            raise ValueError("a recipe needs a string 'model'")
        serve = obj.get("serve", ())
        if isinstance(serve, (str, bytes)) or not isinstance(serve, (list, tuple)):
            raise ValueError("'serve' must be a list of strings")
        args: list[str] = []
        for item in serve:
            if not isinstance(item, str):
                raise ValueError("'serve' must be a list of strings")
            args.append(item)
        for arg in args:
            head = arg.split("=", 1)[0]
            if head in FORBIDDEN_SERVE_ARGS:
                raise ValueError(f"'serve' cannot set {head}: Squad fixes it")
        return cls(model=model, serve=tuple(args))

    def to_json(self) -> dict:
        """The JSON form of the recipe."""
        return {"model": self.model, "serve": list(self.serve)}

    def fingerprint(self) -> str:
        """Short stable hash of the canonical JSON of the recipe."""
        canonical = json.dumps(
            self.to_json(), sort_keys=True, separators=(",", ":"), ensure_ascii=False
        )
        return hashlib.sha256(canonical.encode("utf-8")).hexdigest()[:16]


@dataclass(frozen=True)
class SplashCommand:
    """How to launch Splash: its argv, extra environment and where it comes from."""

    argv: tuple[str, ...]
    env: dict[str, str]
    origin: str


def _is_executable_file(path: Path) -> bool:
    return path.is_file() and os.access(path, os.X_OK)


def _version_key(tag: str) -> tuple[tuple[int, int, str], ...]:
    """Order tags by version: numeric parts first, non-numeric parts last."""
    parts: list[tuple[int, int, str]] = []
    for chunk in tag.split("."):
        if chunk.isdigit():
            parts.append((0, int(chunk), ""))
        else:
            parts.append((1, 0, chunk))
    return tuple(parts)


def _newest_install(home: Path) -> Path | None:
    """Root of the newest Squad install of `home`, or None."""
    base = home / node.SUPPORT_DIR
    if not base.is_dir():
        return None
    tags = sorted(
        (p for p in base.iterdir() if p.is_dir()),
        key=lambda p: _version_key(p.name),
        reverse=True,
    )
    for tag_dir in tags:
        root = node._extracted_root(tag_dir)
        if root is not None:
            return root
    return None


def find_splash(env: Mapping[str, str], home: Path) -> SplashCommand | None:
    """The Splash command to use, or None when there is none.

    Order: ``SQUAD_SPLASH``, ``splash`` on ``PATH``, the default launcher paths
    (``~/.local/bin/splash`` then the system ones), then the archives Squad
    installed itself under ``home/SUPPORT_DIR/<tag>/``.
    """
    environ = dict(env)

    raw = environ.get(SPLASH_ENV)
    if raw is not None and raw.strip():
        candidate = Path(raw.strip()).expanduser()
        if _is_executable_file(candidate):
            return SplashCommand(argv=(str(candidate),), env={}, origin=str(candidate))

    found = shutil.which(LAUNCHER_NAME, path=environ.get("PATH", ""))
    if found:
        return SplashCommand(argv=(found,), env={}, origin=found)

    for raw_path in (HOME_LAUNCHER, *SYSTEM_LAUNCHERS):
        candidate = Path(raw_path)
        if not candidate.is_absolute():
            candidate = home / candidate
        if _is_executable_file(candidate):
            return SplashCommand(argv=(str(candidate),), env={}, origin=str(candidate))

    root = _newest_install(home)
    if root is not None:
        argv = (
            str(root / "python" / "bin" / "python3"),
            "-s",
            "-u",
            str(root / "install" / "launcher.py"),
        )
        return SplashCommand(argv=argv, env={"PYTHONDONTWRITEBYTECODE": "1"}, origin=str(root))

    return None


def _terminate_group(proc: subprocess.Popen[str], grace_s: float) -> None:
    """SIGTERM the whole process group, then SIGKILL it after `grace_s`."""
    if proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except OSError:
        try:
            proc.terminate()
        except OSError:
            return
    deadline = time.monotonic() + grace_s
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return
        time.sleep(0.02)
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except OSError:
        try:
            proc.kill()
        except OSError:
            return
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return
        time.sleep(0.02)


class SplashProcess:
    """Launches Splash, watches it and restarts it when it dies.

    The phases are ``absent`` (nothing found), ``stopped``, ``starting``,
    ``downloading``, ``ready`` and ``error``.
    """

    def __init__(
        self,
        finder: Callable[[], SplashCommand | None],
        port: int = 8000,
        ready_url: str | None = None,
        restart_delays: tuple[float, ...] = (1, 2, 4, 8, 16, 32, 60),
        poll_interval_s: float = 1.0,
        stop_grace_s: float = 10.0,
    ) -> None:
        self._finder = finder
        self._port = int(port)
        self._ready_url = ready_url if ready_url else f"http://127.0.0.1:{self._port}/ready"
        delays = tuple(restart_delays)
        self._restart_delays = delays if delays else (0.0,)
        self._poll_interval_s = float(poll_interval_s)
        self._stop_grace_s = float(stop_grace_s)

        self._lock = threading.RLock()
        self._stop_event = threading.Event()
        self._generation = 0
        self._phase = "stopped"
        self._pid: int | None = None
        self._model: str | None = None
        self._recipe_fp: str | None = None
        self._progress: dict[str, Any] | None = None
        self._error: str | None = None
        self._origin: str | None = None
        self._restarts = 0
        self._restart_index = 0
        self._proc: subprocess.Popen[str] | None = None
        self._tail: list[str] = []

    # -- command line ------------------------------------------------------
    def argv_for(self, cmd: SplashCommand, recipe: Recipe) -> list[str]:
        """The full command line: the launcher plus a fixed ``serve``."""
        return [
            *cmd.argv,
            "serve",
            "--model",
            recipe.model,
            *recipe.serve,
            "--host",
            "0.0.0.0",
            "--port",
            str(self._port),
        ]

    # -- lifecycle ----------------------------------------------------------
    def start(self, recipe: Recipe) -> None:
        """Remember `recipe` and launch Splash, stopping a running one first."""
        with self._lock:
            self._stop_event.clear()
            self._generation += 1
            generation = self._generation
            self._model = recipe.model
            self._recipe_fp = recipe.fingerprint()
            self._restarts = 0
            self._restart_index = 0
            self._tail = []
            self._progress = None
            self._error = None
            self._pid = None
            self._origin = None
            self._phase = "starting"
            previous = self._proc
            self._proc = None
        if previous is not None:
            _terminate_group(previous, self._stop_grace_s)
        thread = threading.Thread(
            target=self._supervise, args=(generation, recipe), daemon=True, name="squad-splash"
        )
        thread.start()

    def stop(self) -> None:
        """Stop Splash for good: no relaunch, SIGTERM then SIGKILL."""
        with self._lock:
            self._stop_event.set()
            self._generation += 1
            proc = self._proc
            self._proc = None
            self._pid = None
            if self._phase != "absent":
                self._phase = "stopped"
        if proc is not None:
            _terminate_group(proc, self._stop_grace_s)

    def state(self) -> dict:
        """A snapshot of what Splash is doing."""
        with self._lock:
            progress = dict(self._progress) if self._progress is not None else None
            return {
                "phase": self._phase,
                "pid": self._pid,
                "model": self._model,
                "recipe": self._recipe_fp,
                "progress": progress,
                "error": self._error,
                "origin": self._origin,
                "restarts": self._restarts,
            }

    # -- supervision --------------------------------------------------------
    def _supervise(self, generation: int, recipe: Recipe) -> None:
        while True:
            with self._lock:
                if self._stop_event.is_set() or self._generation != generation:
                    return
            try:
                cmd = self._finder()
            except Exception as exc:  # defensive: a broken finder is an error
                with self._lock:
                    if self._stop_event.is_set() or self._generation != generation:
                        return
                    self._phase = "error"
                    self._error = f"splash lookup failed: {exc}"
                return

            with self._lock:
                if self._stop_event.is_set() or self._generation != generation:
                    return
                if cmd is None:
                    self._phase = "absent"
                    self._pid = None
                    self._proc = None
                    return
                self._origin = cmd.origin
                self._tail = []
                proc = self._spawn(cmd, recipe)
                if proc is None:
                    self._phase = "error"
                    self._error = "could not start splash"
                    return
                self._proc = proc
                self._pid = proc.pid

            drain = threading.Thread(
                target=self._drain, args=(proc, generation), daemon=True, name="squad-splash-log"
            )
            watcher = threading.Thread(
                target=self._watch, args=(proc, generation), daemon=True, name="squad-splash-ready"
            )
            drain.start()
            watcher.start()

            code = self._wait_exit(proc, generation)
            drain.join(timeout=2.0)

            with self._lock:
                if self._stop_event.is_set() or self._generation != generation:
                    return
                self._phase = "error"
                self._error = self._exit_message(code)
                self._pid = None
                self._proc = None
                delay = self._restart_delays[
                    min(self._restart_index, len(self._restart_delays) - 1)
                ]
                self._restart_index += 1
            if self._stop_event.wait(delay):
                return
            with self._lock:
                if self._stop_event.is_set() or self._generation != generation:
                    return
                self._restarts += 1
                self._phase = "starting"

    def _spawn(self, cmd: SplashCommand, recipe: Recipe) -> subprocess.Popen[str] | None:
        try:
            return subprocess.Popen(
                self.argv_for(cmd, recipe),
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
                start_new_session=True,
                env={**os.environ, **cmd.env},
            )
        except OSError:
            return None

    def _wait_exit(self, proc: subprocess.Popen[str], generation: int) -> int | None:
        """Wait for `proc` to die, interruptible by `stop()`."""
        while True:
            if self._stop_event.wait(EXIT_POLL_S):
                break
            with self._lock:
                if self._generation != generation:
                    break
            if proc.poll() is not None:
                break
        try:
            proc.wait(timeout=5.0)
        except subprocess.TimeoutExpired:
            pass
        return proc.returncode

    def _drain(self, proc: subprocess.Popen[str], generation: int) -> None:
        """Keep the last lines and read the download progress out of them."""
        stream = proc.stdout
        if stream is None:
            return
        for line in stream:
            with self._lock:
                if self._generation != generation:
                    return
                self._tail.append(line)
                del self._tail[:-TAIL_LINES]
                match = DOWNLOAD_RE.search(line)
                if match is not None and self._phase != "ready":
                    repo, done, total, percent = match.groups()
                    self._phase = "downloading"
                    self._progress = {
                        "repo": repo,
                        "done_gb": float(done),
                        "total_gb": float(total),
                        "percent": int(percent),
                    }

    def _watch(self, proc: subprocess.Popen[str], generation: int) -> None:
        """Poll ``/ready`` until Splash answers 200."""
        while True:
            if self._stop_event.wait(self._poll_interval_s):
                return
            with self._lock:
                if (
                    self._stop_event.is_set()
                    or self._generation != generation
                    or self._proc is not proc
                ):
                    return
            try:
                request = urllib.request.Request(self._ready_url)
                with urllib.request.urlopen(request, timeout=READY_TIMEOUT_S) as response:
                    ok = response.status == 200
            except Exception:
                ok = False
            if not ok:
                continue
            with self._lock:
                if self._stop_event.is_set() or self._generation != generation:
                    return
                self._phase = "ready"
                self._error = None
                self._restart_index = 0
            return

    def _exit_message(self, code: int | None) -> str:
        with self._lock:
            tail = "".join(self._tail).strip()
        if tail:
            return f"splash exited with code {code}: {tail}"
        return f"splash exited with code {code}"
