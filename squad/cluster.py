"""Squad for Splash: the cluster, the master and its replicas."""

from __future__ import annotations

import json
import threading
import time
import urllib.error
import urllib.request

from . import __version__, discovery, relay
from .splash import Recipe

UNREACHABLE_AFTER = 3
RETRY_BASE_S = 5.0
RETRY_MAX_S = 60.0

STATE_TIMEOUT_S = 2.0
PUSH_TIMEOUT_S = 5.0
STOP_WAIT_S = 5.0
POLL_THREAD_NAME = "squad-cluster-poll"


class PeerUnreachable(Exception):
    """A replica did not answer, or answered with something unreadable."""


def fetch_state(host: str, port: int) -> dict:
    """`GET http://host:port/squad/state`, as a JSON object.

    Raises `PeerUnreachable` when the status is not 200 or the body is not a JSON object.
    """
    status, body = relay.fetch(f"http://{host}:{port}", "/squad/state", STATE_TIMEOUT_S)
    if status != 200:
        raise PeerUnreachable(f"status {status}")
    try:
        obj = json.loads(body.decode("utf-8"))
    except Exception as exc:
        raise PeerUnreachable("the body is not JSON") from exc
    if not isinstance(obj, dict):
        raise PeerUnreachable("the body is not a JSON object")
    return obj


def push_recipe(host: str, port: int, recipe: dict) -> int:
    """`POST http://host:port/squad/recipe`, the recipe as JSON.

    Returns the HTTP status, 0 when the network fails; never raises.
    """
    request = urllib.request.Request(
        f"http://{host}:{port}/squad/recipe",
        data=json.dumps(recipe).encode("utf-8"),
        method="POST",
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=PUSH_TIMEOUT_S) as response:
            return int(response.status)
    except urllib.error.HTTPError as exc:
        return int(exc.code)
    except Exception:
        return 0


# The defaults used when the caller passes none (the parameter names shadow them).
_DEFAULT_FETCH_STATE = fetch_state
_DEFAULT_PUSH_RECIPE = push_recipe


class _Entry:
    """One replica seen by the master."""

    __slots__ = ("name", "host", "port", "status", "failures", "state", "url", "error",
                 "next_push_at", "retry_s")

    def __init__(self, name: str):
        self.name = name
        self.host: str | None = None
        self.port: int | None = None
        # "pending" until the replica answered once or was silent UNREACHABLE_AFTER times.
        self.status = "pending"
        self.failures = 0
        self.state: dict = {}
        self.url: str | None = None
        self.error: str | None = None
        self.next_push_at: float | None = None
        self.retry_s = RETRY_BASE_S


class Cluster:
    """The replicas of one Mac, seen by the master, or announced by a replica.

    The master lists the Bonjour peers of its cluster, asks each of them where it stands,
    keeps the reachable ones in the pool and pushes its recipe to the ones that lag behind.
    A replica only announces itself.
    """

    def __init__(
        self,
        engine,
        node_name: str,
        browser=None,
        advertiser=None,
        fetch_state=None,
        push_recipe=None,
        poll_interval_s: float = 2.0,
        now=time.monotonic,
    ) -> None:
        cfg = engine.cfg
        self._engine = engine
        self._node_name = node_name
        self._role = cfg.role
        self._poll_interval_s = poll_interval_s
        self._now = now
        self._lock = threading.RLock()
        # One round at a time: `poll_once` called by hand while the loop runs stays coherent.
        self._poll_lock = threading.Lock()
        self._entries: dict[str, _Entry] = {}
        self._thread: threading.Thread | None = None
        self._stop_event: threading.Event | None = None
        if cfg.role == "master":
            self._browser = browser if browser is not None else discovery.Browser(own_name=node_name)
            self._advertiser = None
        else:
            self._advertiser = (advertiser if advertiser is not None
                                 else discovery.Advertiser(node_name, cfg.port, self._txt(cfg)))
            self._browser = None
        self._fetch_state = fetch_state if fetch_state is not None else _DEFAULT_FETCH_STATE
        self._push_recipe = push_recipe if push_recipe is not None else _DEFAULT_PUSH_RECIPE

    # --- public ---------------------------------------------------------------------------------

    def start(self) -> None:
        """Master: browse, then poll in a daemon thread. Replica: announce."""
        if self._role == "master":
            self._browser.start()
            with self._lock:
                if self._thread is not None and self._thread.is_alive():
                    return
                stop = threading.Event()
                self._stop_event = stop
                self._thread = threading.Thread(target=self._loop, args=(stop,),
                                                name=POLL_THREAD_NAME, daemon=True)
                self._thread.start()
        else:
            self._advertiser.start()

    def stop(self) -> None:
        """Stop the poller and the browser (or the advertiser), and drop the replica URLs."""
        with self._lock:
            stop, thread = self._stop_event, self._thread
            self._stop_event = None
            self._thread = None
        if stop is not None:
            stop.set()
        if thread is not None and thread is not threading.current_thread():
            thread.join(STOP_WAIT_S)
        if self._role == "master":
            self._browser.stop()
            for url in self._take_urls():
                self._engine.pool.remove(url)
        else:
            self._advertiser.stop()

    def poll_once(self) -> None:
        """One round: ask every replica of the cluster, then sync the pool. Replica: no-op."""
        if self._role != "master":
            return
        with self._poll_lock:
            peers = self._cluster_peers(self._engine.cfg.cluster)
            with self._lock:
                gone = self._sync_entries(peers)
            for url in gone:
                self._engine.pool.remove(url)
            for peer in peers:
                self._poll_peer(peer)

    def view(self) -> list[dict]:
        """One dict per listed replica, sorted by name. Copies."""
        with self._lock:
            want = self._fingerprint()
            return [self._view(entry, want)
                    for entry in sorted(self._entries.values(), key=lambda entry: entry.name)
                    if entry.status != "pending"]

    # --- internals ------------------------------------------------------------------------------

    @staticmethod
    def _txt(cfg) -> dict:
        """The TXT a replica announces."""
        return {
            "role": "replica",
            "cluster": cfg.cluster,
            "version": __version__,
            "splash_port": str(cfg.splash_port),
        }

    def _cluster_peers(self, cluster: str) -> list[dict]:
        """The Bonjour peers announcing a replica of `cluster`."""
        found = []
        for peer in self._browser.peers():
            txt = peer.get("txt") or {}
            if txt.get("role") == "replica" and txt.get("cluster") == cluster:
                found.append(peer)
        return found

    def _sync_entries(self, peers: list[dict]) -> list[str]:
        """Drop the replicas that left, create or refresh the others. Under `_lock`.

        Returns the pool URLs of the replicas that left.
        """
        names = {peer["name"] for peer in peers}
        gone: list[str] = []
        for name in [name for name in self._entries if name not in names]:
            entry = self._entries.pop(name)
            if entry.url is not None:
                gone.append(entry.url)
                entry.url = None
        for peer in peers:
            entry = self._entries.get(peer["name"])
            if entry is None:
                entry = _Entry(peer["name"])
                self._entries[peer["name"]] = entry
            entry.host = discovery.ipv4_host(peer["host"])
            entry.port = peer["port"]
        return gone

    def _poll_peer(self, peer: dict) -> None:
        """Ask one replica, record the answer, then push the recipe when it is due."""
        host = discovery.ipv4_host(peer["host"])
        port = peer["port"]
        try:
            state = self._fetch_state(host, port)
            error = None
        except Exception as exc:
            state = None
            error = str(exc) or exc.__class__.__name__
        push = None
        with self._lock:
            entry = self._entries.get(peer["name"])
            if entry is None:
                return
            entry.host, entry.port = host, port
            if state is None:
                entry.failures += 1
                entry.error = error
                if entry.failures >= UNREACHABLE_AFTER:
                    entry.status = "unreachable"
                    self._clear_url(entry)
                return
            entry.failures = 0
            entry.error = None
            entry.status = "ok"
            entry.state = state
            self._set_url(entry, host, state)
            push = self._push_due(entry)
        if push is not None:
            status = self._push_recipe(entry.host, entry.port, push)
            with self._lock:
                self._record_push(entry, status)

    def _set_url(self, entry: _Entry, host: str, state: dict) -> None:
        """Put the Splash URL of `entry` in the pool, or take it out. Under `_lock`."""
        splash_port = state.get("splash_port")
        url = f"http://{host}:{splash_port}" if isinstance(splash_port, int) else None
        if entry.url is not None and entry.url != url:
            self._engine.pool.remove(entry.url)
        entry.url = url
        if url is not None:
            self._engine.pool.add(url)

    def _clear_url(self, entry: _Entry) -> None:
        """Take the Splash URL of `entry` out of the pool. Under `_lock`."""
        if entry.url is not None:
            self._engine.pool.remove(entry.url)
            entry.url = None

    def _fingerprint(self) -> str | None:
        """The fingerprint of the master's recipe, None when it has none."""
        recipe = self._engine.cfg.recipe
        if not recipe:
            return None
        try:
            return Recipe.from_json(recipe).fingerprint()
        except ValueError:
            return None

    def _push_due(self, entry: _Entry) -> dict | None:
        """The recipe to push to `entry`, or None. Under `_lock`."""
        recipe = self._engine.cfg.recipe
        if not recipe:
            return None
        try:
            found = Recipe.from_json(recipe)
        except ValueError:
            return None
        if entry.state.get("recipe") == found.fingerprint():
            return None
        now = self._now()
        if entry.next_push_at is not None and now < entry.next_push_at:
            return None
        return found.to_json()

    def _record_push(self, entry: _Entry, status: int) -> None:
        """A push came back: reset the delay on 200, back off otherwise. Under `_lock`."""
        if status == 200:
            entry.retry_s = RETRY_BASE_S
            entry.next_push_at = None
        else:
            entry.next_push_at = self._now() + entry.retry_s
            entry.retry_s = min(entry.retry_s * 2, RETRY_MAX_S)

    def _take_urls(self) -> list[str]:
        """Every pool URL the cluster added, and forget them. Under `_lock`."""
        with self._lock:
            urls = [entry.url for entry in self._entries.values() if entry.url is not None]
            for entry in self._entries.values():
                entry.url = None
            self._entries.clear()
        return urls

    @staticmethod
    def _view(entry: _Entry, want: str | None) -> dict:
        return {
            "name": entry.name,
            "host": entry.host,
            "port": entry.port,
            "status": entry.status,
            "splash_phase": entry.state.get("splash_phase"),
            "model": entry.state.get("model"),
            "recipe_ok": (entry.state.get("recipe") == want) if want else True,
            "url": entry.url,
            "error": entry.error,
        }

    def _loop(self, stop: threading.Event) -> None:
        while not stop.is_set():
            try:
                self.poll_once()
            except Exception:
                pass  # a failed round does not kill the loop: the next one tries again
            if stop.wait(self._poll_interval_s):
                return
