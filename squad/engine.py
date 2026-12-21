"""Squad for Splash: the engine, the one HTTP server of one Mac."""

from __future__ import annotations

import json
import os
import signal
import socket
import sys
import threading
import urllib.parse
from dataclasses import asdict
from http.server import ThreadingHTTPServer
from pathlib import Path

from . import __version__, config, node
from .config import Config, ConfigError
from .pool import Pool
from .router import RouterConfig, _Handler, _error, _poll_node
from .splash import Recipe, SplashProcess, find_splash


class Busy(Exception):
    """An install is already running."""


class Engine:
    """The router of one Mac, plus its Splash and its administration."""

    def __init__(self, cfg: Config, cfg_path: Path, splash: SplashProcess, home: Path,
                 host: str = "0.0.0.0", poll_interval_s: float = 2.0,
                 installer=node.ensure_splash, cluster_factory=None) -> None:
        self.cfg = cfg
        self.cfg_path = Path(cfg_path)
        self.splash = splash
        self.home = Path(home)
        self.host = host
        self.poll_interval_s = poll_interval_s
        self.installer = installer
        self.cluster_factory = cluster_factory
        self.cluster = None
        self.local_url = f"http://127.0.0.1:{cfg.splash_port}"
        self.pool = Pool([self.local_url], when_down=cfg.when_down)
        self._lock = threading.RLock()
        self._stop = threading.Event()
        self._poll_thread: threading.Thread | None = None
        self._install_lock = threading.Lock()
        self._install = {"phase": "idle", "version": None, "root": None, "error": None}
        self.server = ThreadingHTTPServer((host, cfg.port), EngineHandler)
        self.server.daemon_threads = True
        self.server.cfg = RouterConfig(nodes=[self.local_url], host=host, port=cfg.port,
                                       poll_interval_s=poll_interval_s, when_down=cfg.when_down)
        self.server.pool = self.pool
        self.server.engine = self
        self.port = self.server.server_address[1]
        self.url = f"http://{host}:{self.port}"

    # -- polling -----------------------------------------------------------
    def poll_once(self) -> None:
        """Ask every node of the pool where it stands."""
        urls = [n["url"] for n in self.pool.snapshot().get("nodes", [])]
        ready = {n["url"] for n in self.pool.snapshot().get("nodes", []) if n.get("ready")}
        for url in urls:
            _poll_node(self.pool, url, url in ready)

    def _poll_loop(self) -> None:
        while not self._stop.is_set():
            try:
                self.poll_once()
            except Exception:
                pass
            if self._stop.wait(self.poll_interval_s):
                return

    # -- lifecycle ---------------------------------------------------------
    def start(self) -> None:
        """Start Splash with the saved recipe, then serve."""
        with self._lock:
            recipe = self.cfg.recipe
        if recipe:
            self.splash.start(Recipe.from_json(recipe))
        self._stop.clear()
        self._poll_thread = threading.Thread(target=self._poll_loop, daemon=True)
        self._poll_thread.start()
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        if self.cluster_factory is not None:
            self.cluster = self.cluster_factory(self)
            self.cluster.start()

    def close(self) -> None:
        """Stop the poller, Splash and the server."""
        if self.cluster is not None:
            self.cluster.stop()
            self.cluster = None
        self._stop.set()
        thread = self._poll_thread
        self._poll_thread = None
        if thread is not None and thread.is_alive():
            thread.join(timeout=5.0)
        self.splash.stop()
        self.server.shutdown()
        self.server.server_close()

    # -- state -------------------------------------------------------------
    def state(self) -> dict:
        with self._lock:
            cfg = self.cfg
            install = dict(self._install)
        return {
            "version": __version__,
            "role": cfg.role,
            "cluster": cfg.cluster,
            "port": cfg.port,
            "splash_port": cfg.splash_port,
            "when_down": cfg.when_down,
            "recipe": cfg.recipe,
            "splash": self.splash.state(),
            "install": install,
            "pool": self.pool.snapshot(),
            "replicas": self.cluster.view() if self.cluster is not None else [],
        }

    # -- administration ----------------------------------------------------
    def apply_config(self, changes: dict) -> Config:
        """Save new values; a new recipe restarts Splash."""
        with self._lock:
            old = self.cfg
            new = config.updated(old, changes)
            config.save(new, self.cfg_path)
            self.cfg = new
            if new.recipe != old.recipe:
                self.pool.set_ready(self.local_url, False)
                if new.recipe:
                    self.splash.start(Recipe.from_json(new.recipe))
                else:
                    self.splash.stop()
        return new

    def install_splash(self, version: str | None) -> dict:
        """Install Splash in the background; returns the install state."""
        with self._install_lock:
            if self._install["phase"] == "installing":
                raise Busy("an install is already running")
            self._install = {"phase": "installing", "version": version, "root": None, "error": None}
            snapshot = dict(self._install)
        threading.Thread(target=self._install_run, args=(version,), daemon=True).start()
        return snapshot

    def _install_run(self, version: str | None) -> None:
        try:
            root = self.installer(version, self.home)
        except Exception as exc:
            with self._install_lock:
                self._install = {"phase": "error", "version": version, "root": None,
                                 "error": str(exc) or exc.__class__.__name__}
            return
        with self._lock:
            recipe = self.cfg.recipe
        with self._install_lock:
            self._install = {"phase": "done", "version": version, "root": str(root), "error": None}
        if recipe:
            try:
                self.splash.start(Recipe.from_json(recipe))
            except Exception:
                pass


class EngineHandler(_Handler):
    """The router handler, plus the engine's own routes."""

    @property
    def engine(self) -> Engine:
        return self.server.engine

    # -- helpers -----------------------------------------------------------
    def _json(self, status: int, obj: dict) -> None:
        self._send_json(status, json.dumps(obj).encode())

    def _fail(self, status: int, message: str, type_: str, code: str) -> None:
        self._send_json(status, _error(message, type_, code))

    def _object_body(self) -> dict | None:
        """A JSON object, or None when the body is not one."""
        raw = self._read_body() or b""
        if not raw.strip():
            return {}
        try:
            obj = json.loads(raw)
        except Exception:
            return None
        return obj if isinstance(obj, dict) else None

    def _squad_state(self) -> dict:
        engine = self.engine
        cfg = engine.cfg
        recipe = cfg.recipe
        fingerprint = None
        model = None
        if recipe:
            try:
                found = Recipe.from_json(recipe)
                fingerprint = found.fingerprint()
                model = found.model
            except ValueError:
                pass
        return {
            "role": cfg.role,
            "cluster": cfg.cluster,
            "version": __version__,
            "splash_port": cfg.splash_port,
            "splash_phase": engine.splash.state().get("phase"),
            "recipe": fingerprint,
            "model": model,
        }

    # -- routes --------------------------------------------------------------
    def do_GET(self) -> None:
        path = urllib.parse.urlsplit(self.path).path
        if path == "/health":
            self._json(200, {"status": "ok"})
        elif path == "/admin/state":
            self._json(200, self.engine.state())
        elif path == "/admin/config":
            self._json(200, asdict(self.engine.cfg))
        elif path == "/squad/state":
            self._json(200, self._squad_state())
        else:
            super().do_GET()

    def do_POST(self) -> None:
        path = urllib.parse.urlsplit(self.path).path
        if path == "/admin/config":
            self._post_config()
        elif path == "/admin/splash/install":
            self._post_install()
        elif path == "/admin/splash/start":
            self._post_splash_start()
        elif path == "/admin/splash/stop":
            self._post_splash_stop()
        elif path == "/squad/recipe":
            self._post_recipe()
        else:
            super().do_POST()

    def _post_config(self) -> None:
        changes = self._object_body()
        if changes is None:
            self._fail(400, "Content is not valid JSON", "invalid_request_error", "invalid_json")
            return
        engine = self.engine
        before = engine.cfg
        try:
            new = engine.apply_config(changes)
        except ConfigError as exc:
            self._fail(400, str(exc), "invalid_request_error", "invalid_config")
            return
        # These apply at the next start of the engine: the app restarts it.
        restart = any(getattr(before, key) != getattr(new, key) for key in RESTART_KEYS)
        self._json(200, {"config": asdict(new), "restart_needed": restart})

    def _post_install(self) -> None:
        body = self._object_body()
        if body is None:
            self._fail(400, "Content is not valid JSON", "invalid_request_error", "invalid_json")
            return
        version = body.get("version")
        if version is not None and not isinstance(version, str):
            self._fail(400, "version must be a string or null", "invalid_request_error", "invalid_json")
            return
        try:
            install = self.engine.install_splash(version)
        except Busy as exc:
            self._fail(409, str(exc), "invalid_request_error", "busy")
            return
        self._json(202, {"install": install})

    def _post_splash_start(self) -> None:
        engine = self.engine
        recipe = engine.cfg.recipe
        if not recipe:
            self._fail(400, "no recipe is saved", "invalid_request_error", "no_recipe")
            return
        try:
            engine.splash.start(Recipe.from_json(recipe))
        except Exception as exc:
            self._fail(500, str(exc), "server_error", "splash_start_failed")
            return
        self._json(200, {"splash": engine.splash.state()})

    def _post_splash_stop(self) -> None:
        engine = self.engine
        engine.splash.stop()
        self._json(200, {"splash": engine.splash.state()})

    def _post_recipe(self) -> None:
        engine = self.engine
        if engine.cfg.role != "replica":
            self._fail(409, "this Mac is not a replica", "invalid_request_error", "not_a_replica")
            return
        raw = self._read_body() or b""
        try:
            obj = json.loads(raw) if raw.strip() else None
        except Exception:
            self._fail(400, "Content is not valid JSON", "invalid_request_error", "invalid_json")
            return
        try:
            recipe = Recipe.from_json(obj)
        except Exception as exc:
            self._fail(400, f"invalid recipe: {exc}", "invalid_request_error", "invalid_recipe")
            return
        try:
            engine.apply_config({"recipe": recipe.to_json()})
        except ConfigError as exc:
            self._fail(400, str(exc), "invalid_request_error", "invalid_recipe")
            return
        self._json(200, {"recipe": recipe.fingerprint()})


RESTART_KEYS = ("role", "cluster", "port", "splash_port", "when_down")


def main(argv: list[str] | None = None) -> int:
    """Run the engine until SIGTERM or SIGINT. `argv` is accepted and ignored."""
    home = Path(os.environ.get("SQUAD_HOME", Path.home()))
    cfg_path = config.default_path(home)
    cfg = config.load(cfg_path)
    splash = SplashProcess(lambda: find_splash(os.environ, home), port=cfg.splash_port)
    from .cluster import Cluster  # cluster imports engine-level modules: imported here

    node_name = os.environ.get("SQUAD_NODE_NAME") or socket.gethostname().split(".")[0]
    engine = Engine(cfg, cfg_path, splash, home, cluster_factory=lambda e: Cluster(e, node_name=node_name))
    engine.start()
    print(f"Squad for Splash engine {__version__} on http://{engine.host}:{engine.port} "
          f"(role {cfg.role})", flush=True)
    stop = threading.Event()

    def ask_to_stop(*_args: object) -> None:
        stop.set()

    for number in (signal.SIGTERM, signal.SIGINT):
        try:
            signal.signal(number, ask_to_stop)
        except ValueError:
            pass  # not the main thread
    try:
        stop.wait()
    finally:
        engine.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
