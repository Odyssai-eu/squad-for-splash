"""Cluster: the master polls its replicas, a replica announces itself."""

import dataclasses
import time

import pytest

from squad import __version__, config, discovery
from squad.cluster import Cluster, PeerUnreachable, RETRY_BASE_S, UNREACHABLE_AFTER
from squad.engine import Engine
from squad.splash import Recipe, SplashProcess

RECIPE = {"model": "m", "serve": ["--x"]}


def _peer(name: str, host: str, port: int = 8800, **txt) -> dict:
    return {"name": name, "host": host, "port": port, "txt": dict(txt)}


class FakeBrowser:
    """A `discovery.Browser` whose peer list the test mutates."""

    def __init__(self, peers=None):
        self.list = list(peers or [])
        self.started = 0
        self.stopped = 0

    def start(self) -> None:
        self.started += 1

    def stop(self) -> None:
        self.stopped += 1

    def peers(self) -> list[dict]:
        return list(self.list)


class FakeAdvertiser:
    """A `discovery.Advertiser` that records what the cluster announced."""

    made: list = []

    def __init__(self, name, port, txt, dns_sd=None):
        self.name = name
        self.port = port
        self.txt = txt
        self.started = 0
        self.stopped = 0
        FakeAdvertiser.made.append(self)

    def start(self) -> None:
        self.started += 1

    def stop(self) -> None:
        self.stopped += 1

    def update(self, txt) -> None:
        self.txt = txt


@pytest.fixture
def build_engine(tmp_path):
    """A real `Engine` on port 0, with a Splash whose finder finds nothing."""
    engines = []

    def build(**changes):
        cfg_path = tmp_path / "config.json"
        # `config.updated` validates the ports (1..65535) and the tests need port 0:
        # build the dataclass directly, it is not validated, and save nothing.
        cfg = dataclasses.replace(config.load(cfg_path), **changes)
        splash = SplashProcess(lambda: None, port=cfg.splash_port)
        engine = Engine(cfg, cfg_path, splash, tmp_path)
        engines.append(engine)
        return engine

    yield build
    for engine in engines:
        engine.server.server_close()


def _urls(engine) -> list[str]:
    return [node["url"] for node in engine.pool.snapshot()["nodes"]]


def _state(splash_port=9001, recipe=None, phase="ready", model=None) -> dict:
    return {"splash_phase": phase, "model": model, "recipe": recipe, "splash_port": splash_port}


def test_a_replica_of_the_same_cluster_enters_the_pool(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state(model="llama"))
    cluster.poll_once()
    assert "http://h1:9001" in _urls(engine)
    view = cluster.view()
    assert [entry["name"] for entry in view] == ["r1"]
    assert view[0]["status"] == "ok"
    assert view[0]["url"] == "http://h1:9001"
    assert view[0]["splash_phase"] == "ready"
    assert view[0]["model"] == "llama"
    assert view[0]["error"] is None


def test_a_replica_of_another_cluster_is_ignored(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000)
    browser = FakeBrowser([
        _peer("r2", "h2", 8800, role="replica", cluster="beta"),
        _peer("m2", "h3", 8800, role="master", cluster="alpha"),
    ])
    asked = []

    def fetch(host, port):
        asked.append((host, port))
        return _state()

    cluster = Cluster(engine, "mac-1", browser=browser, fetch_state=fetch)
    cluster.poll_once()
    assert asked == []
    assert cluster.view() == []
    assert _urls(engine) == [f"http://127.0.0.1:{engine.cfg.splash_port}"]


def test_a_replica_that_leaves_leaves_the_pool(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state())
    cluster.poll_once()
    assert "http://h1:9001" in _urls(engine)
    browser.list = []
    cluster.poll_once()
    assert "http://h1:9001" not in _urls(engine)
    assert cluster.view() == []


def test_a_silent_replica_is_unreachable_then_comes_back(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    asked = []

    def fetch(host, port):
        asked.append(host)
        if len(asked) <= UNREACHABLE_AFTER:
            raise PeerUnreachable("no answer")
        return _state()

    cluster = Cluster(engine, "mac-1", browser=browser, fetch_state=fetch)
    for _ in range(UNREACHABLE_AFTER - 1):
        cluster.poll_once()
        assert cluster.view() == []
    cluster.poll_once()
    view = cluster.view()
    assert [entry["status"] for entry in view] == ["unreachable"]
    assert view[0]["error"]
    assert "http://h1:9001" not in _urls(engine)
    cluster.poll_once()
    assert cluster.view()[0]["status"] == "ok"
    assert "http://h1:9001" in _urls(engine)


def test_a_different_recipe_is_pushed(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    payload = Recipe.from_json(RECIPE).to_json()
    engine = build_engine(role="master", cluster="alpha", splash_port=9000, recipe=RECIPE)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    pushes = []

    def push(host, port, body):
        pushes.append((host, port, body))
        return 200

    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state(recipe="other"), push_recipe=push)
    cluster.poll_once()
    assert pushes == [("h1", 8800, payload)]
    assert cluster.view()[0]["recipe_ok"] is False


def test_a_replica_already_on_the_recipe_is_left_alone(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    fingerprint = Recipe.from_json(RECIPE).fingerprint()
    engine = build_engine(role="master", cluster="alpha", splash_port=9000, recipe=RECIPE)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    pushes = []

    def push(host, port, body):
        pushes.append((host, port, body))
        return 200

    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state(recipe=fingerprint),
                      push_recipe=push)
    cluster.poll_once()
    assert pushes == []
    assert cluster.view()[0]["recipe_ok"] is True


def test_a_failed_push_is_retried_with_a_growing_delay(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000, recipe=RECIPE)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    clock = {"t": 1000.0}
    pushes = []

    def push(host, port, body):
        pushes.append(clock["t"])
        return 0

    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state(recipe="other"), push_recipe=push,
                      now=lambda: clock["t"])
    cluster.poll_once()
    assert len(pushes) == 1
    clock["t"] += RETRY_BASE_S - 0.5
    cluster.poll_once()
    assert len(pushes) == 1
    clock["t"] += 1.0
    cluster.poll_once()
    assert len(pushes) == 2
    # the delay doubled after the second failure
    clock["t"] += RETRY_BASE_S * 2 - 0.5
    cluster.poll_once()
    assert len(pushes) == 2
    clock["t"] += 1.0
    cluster.poll_once()
    assert len(pushes) == 3


def test_a_200_resets_the_retry_delay(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000, recipe=RECIPE)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    pushes = []

    def push(host, port, body):
        pushes.append(body)
        return 200

    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state(recipe="other"), push_recipe=push,
                      now=lambda: 1000.0)
    cluster.poll_once()
    cluster.poll_once()
    assert len(pushes) == 2


def test_the_master_polls_in_a_thread_and_drops_its_urls_on_stop(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "ipv4_host", lambda host: host)
    engine = build_engine(role="master", cluster="alpha", splash_port=9000)
    browser = FakeBrowser([_peer("r1", "h1", 8800, role="replica", cluster="alpha")])
    cluster = Cluster(engine, "mac-1", browser=browser,
                      fetch_state=lambda host, port: _state(), poll_interval_s=0.01)
    cluster.start()
    assert browser.started == 1
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline and "http://h1:9001" not in _urls(engine):
        time.sleep(0.01)
    assert "http://h1:9001" in _urls(engine)
    cluster.stop()
    assert browser.stopped == 1
    assert "http://h1:9001" not in _urls(engine)


def test_a_replica_announces_itself(build_engine, monkeypatch):
    monkeypatch.setattr(discovery, "Advertiser", FakeAdvertiser)
    FakeAdvertiser.made.clear()
    engine = build_engine(role="replica", cluster="alpha", splash_port=9000)
    cluster = Cluster(engine, "mac-2")
    cluster.start()
    announced = FakeAdvertiser.made[-1]
    assert announced.name == "mac-2"
    assert announced.port == engine.cfg.port
    assert announced.txt == {"role": "replica", "cluster": "alpha", "version": __version__,
                            "splash_port": "9000"}
    assert announced.started == 1
    cluster.stop()
    assert announced.stopped == 1
    cluster.poll_once()
    assert cluster.view() == []
    assert _urls(engine) == [f"http://127.0.0.1:{engine.cfg.splash_port}"]
