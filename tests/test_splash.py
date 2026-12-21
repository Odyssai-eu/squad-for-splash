"""Tests for squad.splash: finding, launching and watching Splash."""

from __future__ import annotations

import json
import os
import shlex
import socket
import sys
import time
from pathlib import Path

import pytest

from squad import node, splash

FAKE_LAUNCHER = Path(__file__).with_name("fake_splash_launcher.py")


# -- helpers -----------------------------------------------------------------
def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def _wait_until(predicate, timeout: float = 5.0, interval: float = 0.01) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return True
        time.sleep(interval)
    return bool(predicate())


def _write_launcher(directory: Path, name: str = "splash") -> Path:
    """An executable `splash` wrapper that execs the fake launcher."""
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / name
    path.write_text(
        "#!/bin/sh\n"
        f"exec {shlex.quote(sys.executable)} {shlex.quote(str(FAKE_LAUNCHER))} \"$@\"\n"
    )
    path.chmod(0o755)
    return path


def _make_install(home: Path, tag: str) -> Path:
    """A fake Squad install: home/SUPPORT_DIR/<tag>/<one top dir>/..."""
    root = home / node.SUPPORT_DIR / tag / "splash-root"
    (root / "python" / "bin").mkdir(parents=True, exist_ok=True)
    (root / "install").mkdir(parents=True, exist_ok=True)
    python3 = root / "python" / "bin" / "python3"
    python3.write_text("#!/bin/sh\n")
    python3.chmod(0o755)
    (root / "install" / "launcher.py").write_text("# fake launcher\n")
    return root


def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


# -- find_splash -------------------------------------------------------------
def test_find_splash_order(tmp_path, monkeypatch):
    monkeypatch.setattr(
        splash,
        "SYSTEM_LAUNCHERS",
        (str(tmp_path / "sys-a" / "splash"), str(tmp_path / "sys-b" / "splash")),
    )
    empty_bin = tmp_path / "empty-bin"
    empty_bin.mkdir()
    home = tmp_path / "home"
    home.mkdir()

    # 1. SQUAD_SPLASH wins over everything else.
    explicit = _write_launcher(tmp_path / "explicit")
    cmd = splash.find_splash({"SQUAD_SPLASH": str(explicit), "PATH": str(empty_bin)}, home)
    assert cmd is not None
    assert cmd.argv == (str(explicit),)
    assert cmd.env == {}
    assert cmd.origin == str(explicit)

    # 2. `splash` found on PATH.
    on_path = tmp_path / "path-bin"
    path_splash = _write_launcher(on_path)
    cmd = splash.find_splash({"PATH": str(on_path)}, home)
    assert cmd is not None
    assert cmd.argv == (str(path_splash),)
    assert cmd.env == {}

    # 3. home/.local/bin/splash.
    home_local = _write_launcher(home / ".local" / "bin")
    cmd = splash.find_splash({"PATH": str(empty_bin)}, home)
    assert cmd is not None
    assert cmd.argv == (str(home_local),)

    # 4. the system launcher paths.
    home2 = tmp_path / "home2"
    home2.mkdir()
    first = _write_launcher(tmp_path / "sys-a")
    _write_launcher(tmp_path / "sys-b")
    cmd = splash.find_splash({"PATH": str(empty_bin)}, home2)
    assert cmd is not None
    assert cmd.argv == (str(first),)

    # 5. the newest Squad install, by version order: the system launchers are
    #    gone now, otherwise they would still win over the installs.
    monkeypatch.setattr(
        splash,
        "SYSTEM_LAUNCHERS",
        (str(tmp_path / "gone-a" / "splash"), str(tmp_path / "gone-b" / "splash")),
    )
    home3 = tmp_path / "home3"
    _make_install(home3, "1.8.2")
    newest = _make_install(home3, "1.10.0")
    cmd = splash.find_splash({"PATH": str(empty_bin)}, home3)
    assert cmd is not None
    assert cmd.argv == (
        str(newest / "python" / "bin" / "python3"),
        "-s",
        "-u",
        str(newest / "install" / "launcher.py"),
    )
    assert cmd.env == {"PYTHONDONTWRITEBYTECODE": "1"}
    assert cmd.origin == str(newest)

    # nothing at all
    home4 = tmp_path / "home4"
    home4.mkdir()
    assert splash.find_splash({"PATH": str(empty_bin)}, home4) is None


# -- Recipe ------------------------------------------------------------------
def test_recipe_round_trip():
    recipe = splash.Recipe(model="incoai/Qwen3.8-27B", serve=("--ctx-size", "4096"))
    assert recipe.to_json() == {"model": "incoai/Qwen3.8-27B", "serve": ["--ctx-size", "4096"]}
    assert splash.Recipe.from_json(recipe.to_json()) == recipe
    assert splash.Recipe.from_json({"model": "m"}).serve == ()


@pytest.mark.parametrize(
    "obj",
    [
        {"model": "m", "serve": ["--port", "8000"]},
        {"model": "m", "serve": ["--port=8000"]},
        {"model": "m", "serve": ["--host", "0.0.0.0"]},
        {"model": "m", "serve": ["--host=0.0.0.0"]},
        {"model": "m", "serve": ["--model", "other"]},
        {"model": "m", "serve": ["--model=other"]},
        {"model": 3},
        {"serve": []},
        ["model"],
        {"model": "m", "serve": "--ctx-size"},
    ],
)
def test_recipe_refusals(obj):
    with pytest.raises(ValueError):
        splash.Recipe.from_json(obj)


def test_recipe_fingerprint():
    a = splash.Recipe(model="m", serve=("--a", "1"))
    b = splash.Recipe(model="m", serve=("--a", "1"))
    c = splash.Recipe(model="m", serve=("--a", "2"))
    assert a.fingerprint() == b.fingerprint()
    assert a.fingerprint() != c.fingerprint()
    assert len(a.fingerprint()) == 16


# -- argv --------------------------------------------------------------------
def test_argv_for():
    proc = splash.SplashProcess(lambda: None, port=9001)
    cmd = splash.SplashCommand(argv=("/bin/splash",), env={}, origin="/bin/splash")
    recipe = splash.Recipe(model="fake/model", serve=("--ctx-size", "4096"))
    assert proc.argv_for(cmd, recipe) == [
        "/bin/splash",
        "serve",
        "--model",
        "fake/model",
        "--ctx-size",
        "4096",
        "--host",
        "0.0.0.0",
        "--port",
        "9001",
    ]


# -- with the fake launcher --------------------------------------------------
def test_fake_launcher_phases(tmp_path, monkeypatch):
    port = _free_port()
    args_file = tmp_path / "args.json"
    launcher = _write_launcher(tmp_path / "bin")
    # The fake launcher reads its behaviour from the environment of the process
    # Splash is spawned with, which is os.environ merged with the command env.
    monkeypatch.setenv("FAKE_SPLASH_DOWNLOAD_STEPS", "8")
    monkeypatch.setenv("FAKE_SPLASH_ARGS_FILE", str(args_file))
    monkeypatch.setenv("SQUAD_SPLASH", str(launcher))
    env = {"SQUAD_SPLASH": str(launcher)}
    proc = splash.SplashProcess(
        lambda: splash.find_splash(env, tmp_path),
        port=port,
        poll_interval_s=0.05,
        restart_delays=(0.1,),
    )
    recipe = splash.Recipe(model="fake/model", serve=("--ctx-size", "4096"))
    proc.start(recipe)
    try:
        saw_downloading = False
        progress = None
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            state = proc.state()
            if state["phase"] == "downloading":
                saw_downloading = True
                progress = state["progress"]
            if state["phase"] == "ready":
                break
            time.sleep(0.01)

        assert saw_downloading, proc.state()
        assert progress is not None
        assert progress["repo"]
        assert progress["percent"] > 0
        assert progress["total_gb"] == pytest.approx(32.04)

        state = proc.state()
        assert state["phase"] == "ready"
        assert state["model"] == "fake/model"
        assert state["recipe"] == recipe.fingerprint()
        assert state["origin"] == str(launcher)
        assert state["error"] is None
        pid = state["pid"]
        assert isinstance(pid, int)

        assert json.loads(args_file.read_text()) == [
            "serve",
            "--model",
            "fake/model",
            "--ctx-size",
            "4096",
            "--host",
            "0.0.0.0",
            "--port",
            str(port),
        ]

        proc.stop()
        assert proc.state()["phase"] == "stopped"
        assert proc.state()["pid"] is None
        assert _wait_until(lambda: not _alive(pid), timeout=5.0)
    finally:
        proc.stop()


def test_relaunch_after_crash(tmp_path, monkeypatch):
    port = _free_port()
    launcher = _write_launcher(tmp_path / "bin")
    monkeypatch.setenv("FAKE_SPLASH_EXIT", "3")
    monkeypatch.setenv("SQUAD_SPLASH", str(launcher))
    env = {"SQUAD_SPLASH": str(launcher)}
    proc = splash.SplashProcess(
        lambda: splash.find_splash(env, tmp_path),
        port=port,
        poll_interval_s=0.05,
        restart_delays=(0.1,),
    )
    proc.start(splash.Recipe(model="fake/model"))
    try:
        assert _wait_until(lambda: proc.state()["restarts"] >= 1, timeout=5.0)
        state = proc.state()
        assert state["error"] is not None
        assert "fatal: fake failure" in state["error"]
        assert "code 3" in state["error"]
        assert state["phase"] in {"error", "starting"}
    finally:
        proc.stop()


def test_stop_prevents_relaunch(tmp_path, monkeypatch):
    port = _free_port()
    launcher = _write_launcher(tmp_path / "bin")
    monkeypatch.setenv("FAKE_SPLASH_EXIT", "3")
    monkeypatch.setenv("SQUAD_SPLASH", str(launcher))
    env = {"SQUAD_SPLASH": str(launcher)}
    proc = splash.SplashProcess(
        lambda: splash.find_splash(env, tmp_path),
        port=port,
        poll_interval_s=0.05,
        restart_delays=(0.1,),
    )
    proc.start(splash.Recipe(model="fake/model"))
    try:
        assert _wait_until(lambda: proc.state()["restarts"] >= 1, timeout=5.0)
        pid = proc.state()["pid"]
        proc.stop()
        restarts = proc.state()["restarts"]
        time.sleep(0.5)
        state = proc.state()
        assert state["restarts"] == restarts
        assert state["phase"] == "stopped"
        assert state["pid"] is None
        if pid is not None:
            assert not _alive(pid)
    finally:
        proc.stop()


def test_finder_none_is_absent():
    proc = splash.SplashProcess(
        lambda: None,
        port=_free_port(),
        poll_interval_s=0.05,
        restart_delays=(0.1,),
    )
    recipe = splash.Recipe(model="fake/model")
    proc.start(recipe)
    try:
        assert _wait_until(lambda: proc.state()["phase"] == "absent", timeout=5.0)
        state = proc.state()
        assert state["phase"] == "absent"
        assert state["pid"] is None
        assert state["model"] == "fake/model"
        assert state["recipe"] == recipe.fingerprint()
    finally:
        proc.stop()
