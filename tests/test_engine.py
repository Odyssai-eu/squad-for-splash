"""Tests for squad.engine."""

from __future__ import annotations

import contextlib
import json
import os
import shlex
import socket
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import pytest

from squad import __version__, config, node
from squad.config import Config
from squad.engine import Engine
from squad.splash import SplashProcess, find_splash

TESTS = Path(__file__).resolve().parent
if str(TESTS) not in sys.path:
    sys.path.insert(0, str(TESTS))

from fakenode import FakeNode  # noqa: E402


# -- helpers ---------------------------------------------------------------
def request(url: str, data: bytes | None = None) -> tuple[int, object]:
    req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, json.loads(resp.read() or b"null")
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        try:
            return exc.code, json.loads(raw)
        except Exception:
            return exc.code, raw


def get(url: str) -> tuple[int, object]:
    return request(url)


def post(url: str, body: dict | None = None) -> tuple[int, object]:
    data = b"" if body is None else json.dumps(body).encode()
    return request(url, data)


def free_port(*avoid: int) -> int:
    while True:
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        if port not in avoid:
            return port


def wait_for(fn, timeout: float = 8.0, interval: float = 0.05):
    """The first truthy value `fn` gives, or None."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            value = fn()
        except Exception:
            value = None
        if value:
            return value
        time.sleep(interval)
    return None


def state_of(engine: Engine) -> dict:
    return get(engine.url + "/admin/state")[1]


def splash_field(engine: Engine, key: str):
    return state_of(engine)["splash"].get(key)


def wait_for_phase(engine: Engine, phase: str):
    return wait_for(lambda: splash_field(engine, "phase") == phase)


def model_of(argv) -> str | None:
    if isinstance(argv, dict):
        return argv.get("model")
    for index, item in enumerate(argv):
        if item == "--model" and index + 1 < len(argv):
            return argv[index + 1]
    return None


def wait_for_args(args_file: Path, model: str, previous=None):
    def check():
        try:
            argv = json.loads(args_file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return None
        if argv == previous or model_of(argv) != model:
            return None
        return argv

    return wait_for(check)


def make_engine(tmp_path: Path, cfg: Config | None = None,
                installer=node.ensure_splash, finder=None) -> Engine:
    home = tmp_path / "home"
    home.mkdir(exist_ok=True)
    if cfg is None:
        cfg = Config(splash_port=free_port(8800))
    cfg_path = config.default_path(home)
    config.save(cfg, cfg_path)
    if finder is None:
        finder = lambda: find_splash(os.environ, home)  # noqa: E731
    splash = SplashProcess(finder, port=cfg.splash_port, poll_interval_s=0.1, stop_grace_s=2.0)
    engine = Engine(cfg, cfg_path, splash, home, host="127.0.0.1",
                    poll_interval_s=0.2, installer=installer)
    engine.start()
    return engine


@contextlib.contextmanager
def running(tmp_path: Path, cfg: Config | None = None, installer=node.ensure_splash, finder=None):
    engine = make_engine(tmp_path, cfg=cfg, installer=installer, finder=finder)
    try:
        yield engine
    finally:
        engine.close()


@pytest.fixture
def fake_splash(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Point Squad at the fake launcher and record its argv."""
    wrapper = tmp_path / "splash"
    wrapper.write_text(
        "#!/bin/sh\nexec " + shlex.quote(sys.executable) + " "
        + shlex.quote(str(TESTS / "fake_splash_launcher.py")) + ' "$@"\n',
        encoding="utf-8")
    wrapper.chmod(0o755)
    monkeypatch.setenv("SQUAD_SPLASH", str(wrapper))
    args_file = tmp_path / "splash-args.json"
    monkeypatch.setenv("FAKE_SPLASH_ARGS_FILE", str(args_file))
    return args_file


@pytest.fixture
def engine(tmp_path: Path, fake_splash: Path) -> Engine:
    eng = make_engine(tmp_path)
    try:
        yield eng
    finally:
        eng.close()


# -- tests -----------------------------------------------------------------
def test_health_and_state(engine: Engine) -> None:
    assert get(engine.url + "/health") == (200, {"status": "ok"})
    status, state = get(engine.url + "/admin/state")
    assert status == 200
    assert state["version"] == __version__
    assert state["role"] == "master"
    assert state["cluster"] == "squad"
    assert state["port"] == engine.cfg.port
    assert state["splash_port"] == engine.cfg.splash_port
    assert state["when_down"] == "error"
    assert state["recipe"] is None
    assert state["splash"]["phase"] == "stopped"
    assert state["install"] == {"phase": "idle", "version": None, "root": None, "error": None}
    assert [n["url"] for n in state["pool"]["nodes"]] == [engine.local_url]


def test_squad_state(engine: Engine) -> None:
    status, body = get(engine.url + "/squad/state")
    assert status == 200
    assert body["role"] == "master"
    assert body["cluster"] == "squad"
    assert body["version"] == __version__
    assert body["splash_port"] == engine.cfg.splash_port
    assert body["splash_phase"] == "stopped"
    assert body["recipe"] is None
    assert body["model"] is None


def test_admin_config_get(engine: Engine) -> None:
    status, body = get(engine.url + "/admin/config")
    assert status == 200
    assert body == {"role": "master", "cluster": "squad", "recipe": None, "when_down": "error",
                     "port": engine.cfg.port, "splash_port": engine.cfg.splash_port}


def test_new_recipe_starts_splash(engine: Engine, fake_splash: Path) -> None:
    status, body = post(engine.url + "/admin/config", {"recipe": {"model": "llama3-8b"}})
    assert status == 200
    assert body["restart_needed"] is False
    assert body["config"]["recipe"]["model"] == "llama3-8b"
    assert config.load(engine.cfg_path).recipe == {"model": "llama3-8b", "serve": []}
    assert wait_for_args(fake_splash, "llama3-8b") is not None
    assert wait_for_phase(engine, "ready")
    assert splash_field(engine, "model") == "llama3-8b"


def test_second_recipe_restarts_splash(engine: Engine, fake_splash: Path) -> None:
    assert post(engine.url + "/admin/config", {"recipe": {"model": "first"}})[0] == 200
    assert wait_for_phase(engine, "ready")
    first_argv = wait_for_args(fake_splash, "first")
    first_pid = splash_field(engine, "pid")
    assert first_argv is not None
    assert first_pid

    assert post(engine.url + "/admin/config", {"recipe": {"model": "second"}})[0] == 200
    assert wait_for_args(fake_splash, "second", previous=first_argv) is not None
    assert wait_for(lambda: splash_field(engine, "pid") not in (None, first_pid))
    assert wait_for_phase(engine, "ready")


def test_invalid_config_is_refused(engine: Engine) -> None:
    before = engine.cfg_path.read_text(encoding="utf-8")
    status, body = post(engine.url + "/admin/config", {"role": "worker"})
    assert status == 400
    assert body["error"]["code"] == "invalid_config"
    assert engine.cfg_path.read_text(encoding="utf-8") == before
    assert get(engine.url + "/admin/config")[1]["role"] == "master"


def test_port_change_needs_a_restart(engine: Engine) -> None:
    port = free_port(engine.cfg.splash_port)
    status, body = post(engine.url + "/admin/config", {"port": port})
    assert status == 200
    assert body["restart_needed"] is True
    assert body["config"]["port"] == port
    assert config.load(engine.cfg_path).port == port
    assert engine.port != port  # the running server did not move

    status, body = post(engine.url + "/admin/config", {"when_down": "wait"})
    assert status == 200
    assert body["restart_needed"] is True
    assert config.load(engine.cfg_path).when_down == "wait"


def test_single_mac_serves_chat(tmp_path: Path) -> None:
    fake = FakeNode()
    fake.body = json.dumps(
        {"id": "c1", "choices": [{"message": {"role": "assistant", "content": "bonjour"}}]}
    ).encode()
    fake.start()
    try:
        port = int(fake.url.rsplit(":", 1)[1])
        with running(tmp_path, cfg=Config(splash_port=port), finder=lambda: None) as engine:
            engine.poll_once()
            status, body = post(engine.url + "/v1/chat/completions",
                                {"model": "m", "messages": [{"role": "user", "content": "salut"}]})
            assert status == 200
            assert body["choices"][0]["message"]["content"] == "bonjour"
    finally:
        fake.stop()


def test_replica_applies_a_recipe(tmp_path: Path, fake_splash: Path) -> None:
    with running(tmp_path, cfg=Config(role="replica", splash_port=free_port(8800))) as engine:
        status, body = post(engine.url + "/squad/recipe", {"model": "qwen3"})
        assert status == 200
        fingerprint = body["recipe"]
        assert isinstance(fingerprint, str) and fingerprint
        saved = config.load(engine.cfg_path)
        assert saved.role == "replica"
        assert saved.recipe["model"] == "qwen3"
        assert wait_for_args(fake_splash, "qwen3") is not None
        assert wait_for_phase(engine, "ready")
        status, state = get(engine.url + "/squad/state")
        assert status == 200
        assert state["role"] == "replica"
        assert state["cluster"] == "squad"
        assert state["version"] == __version__
        assert state["splash_port"] == engine.cfg.splash_port
        assert state["splash_phase"] == "ready"
        assert state["recipe"] == fingerprint
        assert state["model"] == "qwen3"


def test_master_refuses_a_recipe(engine: Engine) -> None:
    status, body = post(engine.url + "/squad/recipe", {"model": "qwen3"})
    assert status == 409
    assert body["error"]["code"] == "not_a_replica"


def test_splash_start_and_stop(engine: Engine) -> None:
    status, body = post(engine.url + "/admin/splash/start")
    assert status == 400
    assert body["error"]["code"] == "no_recipe"

    assert post(engine.url + "/admin/config", {"recipe": {"model": "llama3-8b"}})[0] == 200
    assert wait_for_phase(engine, "ready")
    status, body = post(engine.url + "/admin/splash/stop")
    assert status == 200
    assert body["splash"]["phase"] == "stopped"


def test_install_runs_in_the_background(tmp_path: Path, fake_splash: Path) -> None:
    root = tmp_path / "splash" / "v1.2.3"
    calls: list[tuple] = []

    def installer(version, home):
        calls.append((version, home))
        time.sleep(0.2)
        return root

    with running(tmp_path, installer=installer) as engine:
        status, body = post(engine.url + "/admin/splash/install", {"version": "1.2.3"})
        assert status == 202
        assert body["install"]["phase"] == "installing"
        assert body["install"]["version"] == "1.2.3"

        status, body = post(engine.url + "/admin/splash/install", {"version": None})
        assert status == 409
        assert body["error"]["code"] == "busy"

        assert wait_for(lambda: state_of(engine)["install"]["phase"] == "done")
        install = state_of(engine)["install"]
        assert install["root"] == str(root)
        assert install["error"] is None
        assert calls == [("1.2.3", tmp_path / "home")]


def test_install_error(tmp_path: Path, fake_splash: Path) -> None:
    def installer(version, home):
        time.sleep(0.05)
        raise node.NodeError("sha256 mismatch")

    with running(tmp_path, installer=installer) as engine:
        assert post(engine.url + "/admin/splash/install", {"version": "9.9.9"})[0] == 202
        assert wait_for(lambda: state_of(engine)["install"]["phase"] == "error")
        install = state_of(engine)["install"]
        assert install["version"] == "9.9.9"
        assert install["root"] is None
        assert "sha256" in install["error"]


def test_install_without_a_body(tmp_path: Path, fake_splash: Path) -> None:
    seen: list = []

    def installer(version, home):
        seen.append(version)
        time.sleep(0.05)
        return tmp_path / "splash"

    with running(tmp_path, installer=installer) as engine:
        assert post(engine.url + "/admin/splash/install")[0] == 202
        assert wait_for(lambda: state_of(engine)["install"]["phase"] == "done")
        assert seen == [None]


# --- cluster wiring (A4, part 3) --------------------------------------------------------------


class _FakeCluster:
    def __init__(self, engine):
        self.engine = engine
        self.started = False
        self.stopped = False

    def start(self):
        self.started = True

    def stop(self):
        self.stopped = True

    def view(self):
        return [{"name": "r1", "status": "ok"}]


def test_state_lists_no_replicas_without_cluster(tmp_path: Path) -> None:
    with running(tmp_path, cfg=Config(splash_port=free_port(8800)), finder=lambda: None) as engine:
        status, state = request(engine.url + "/admin/state")
        assert status == 200
        assert state["replicas"] == []


def test_cluster_is_started_listed_and_stopped(tmp_path: Path) -> None:
    from squad.engine import Engine
    from squad.splash import SplashProcess

    made = []

    def factory(engine):
        made.append(_FakeCluster(engine))
        return made[-1]

    cfg = Config(port=0, splash_port=free_port(8800))
    engine = Engine(cfg, tmp_path / "config.json", SplashProcess(lambda: None, port=cfg.splash_port), tmp_path,
                    cluster_factory=factory)
    engine.start()
    try:
        assert made and made[0].started and made[0].engine is engine
        status, state = request(f"http://127.0.0.1:{engine.port}/admin/state")
        assert state["replicas"] == [{"name": "r1", "status": "ok"}]
    finally:
        engine.close()
    assert made[0].stopped


def test_role_and_cluster_changes_need_a_restart(tmp_path: Path) -> None:
    with running(tmp_path, cfg=Config(splash_port=free_port(8800)), finder=lambda: None) as engine:
        status, body = post(engine.url + "/admin/config", {"role": "replica"})
        assert status == 200 and body["restart_needed"] is True
        status, body = post(engine.url + "/admin/config", {"cluster": "beta"})
        assert status == 200 and body["restart_needed"] is True
