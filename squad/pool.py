"""Node pool: slots, FIFO queue, session affinity. No network access."""

import threading
import time
from collections import OrderedDict, deque

MAX_SESSIONS = 10_000


class _Node:
    """State of one Splash node, identified by its URL."""

    __slots__ = ("url", "ready", "slots", "inflight", "served", "failed", "model", "removed")

    def __init__(self, url: str):
        self.url = url
        self.ready = False
        self.slots = 1
        self.inflight = 0
        self.served = 0
        self.failed = 0
        self.model = None
        # A removed node is kept only until its last request is released: it is never
        # granted again and never shown by `snapshot`.
        self.removed = False


class _Waiter:
    """One queued request, resolved once it gets a node or is refused."""

    __slots__ = ("session", "exclude", "url", "resolved")

    def __init__(self, session: str | None, exclude: frozenset[str]):
        self.session = session
        self.exclude = exclude
        self.url: str | None = None
        self.resolved = False

    def resolve(self, url: str | None) -> None:
        self.url = url
        self.resolved = True


class Pool:
    """Several Splash nodes seen as one server.

    `acquire` blocks until a node is granted, with `inflight` already counted; the caller
    must call `release` with the same session. Affinity keeps a session on its node for
    `affinity_ttl_s` after its last grant. `when_down` is "error" (refuse at once) or "wait" (stay queued).

    Nodes are discovered at runtime: `add` puts a URL in the pool (not ready until
    `set_ready`), `remove` takes it out again.
    """

    def __init__(
        self,
        urls: list[str],
        affinity_ttl_s: float = 1800,
        when_down: str = "error",
        now=time.monotonic,
    ):
        if when_down not in ("error", "wait"):
            raise ValueError('when_down must be "error" or "wait"')
        self._ttl = affinity_ttl_s
        self._when_down = when_down
        self._now = now
        self._cond = threading.Condition(threading.Lock())
        # Constructor order is the tie-break order.
        self._nodes: dict[str, _Node] = {url: _Node(url) for url in urls}
        # session -> (url, expires_at), oldest use first.
        self._affinity: OrderedDict[str, tuple[str, float]] = OrderedDict()
        # session -> requests in progress. A turn never overlaps the one before it, so a second
        # request with the same key while one runs is another conversation, not its next turn.
        self._running: dict[str, int] = {}
        self._queue: deque[_Waiter] = deque()

    # --- public ---------------------------------------------------------------------------------

    def acquire(self, session: str | None, exclude: frozenset[str] = frozenset()) -> str | None:
        """Block until a node is granted. Returns its URL, `inflight` already counted."""
        waiter = _Waiter(session, frozenset(exclude))
        with self._cond:
            self._queue.append(waiter)
            self._grant_locked()
            while not waiter.resolved:
                self._cond.wait()
            return waiter.url

    def release(self, url: str, ok: bool, session: str | None = None) -> None:
        """End a request of `session` held on `url`; `ok` counts a served request."""
        with self._cond:
            if session in self._running:
                self._running[session] -= 1
                if self._running[session] <= 0:
                    del self._running[session]
            node = self._nodes.get(url)
            if node is not None:
                if node.inflight > 0:
                    node.inflight -= 1
                if ok:
                    node.served += 1
                else:
                    node.failed += 1
                if node.removed and node.inflight == 0:
                    del self._nodes[url]
            self._grant_locked()

    def add(self, url: str) -> None:
        """Put `url` in the pool, at the end of the order, not ready until `set_ready`.

        Adding a URL already in the pool is a no-op, except for a removed one, which is
        un-marked and comes back not ready.
        """
        with self._cond:
            node = self._nodes.get(url)
            if node is None:
                self._nodes[url] = _Node(url)
            else:
                node.removed = False
            self._grant_locked()

    def remove(self, url: str) -> None:
        """Take `url` out of the pool; an unknown URL is a no-op.

        The sessions bound to it are forgotten, it is never granted again, and it leaves
        the pool at once when idle, or at the `release` that brings its `inflight` to 0.
        """
        with self._cond:
            node = self._nodes.get(url)
            if node is None:
                return
            self._forget_locked(url)
            node.removed = True
            node.ready = False
            if node.inflight == 0:
                del self._nodes[url]
            self._grant_locked()

    def set_ready(self, url: str, ready: bool, slots: int | None = None, model: str | None = None) -> None:
        """Set the state of `url`; `None` keeps the previous slots or model.

        An unknown or removed URL is ignored: this never creates or revives a node.
        """
        with self._cond:
            node = self._nodes.get(url)
            if node is None or node.removed:
                return
            node.ready = ready
            if slots is not None and slots >= 1:
                node.slots = slots
            if model is not None:
                node.model = model
            if not ready:
                self._forget_locked(url)
            self._grant_locked()

    def snapshot(self) -> dict:
        """Plain copy of the queue length, live sessions and per-node state.

        Removed nodes are left out.
        """
        with self._cond:
            self._purge_locked(self._now())
            return {
                "queue": len(self._queue),
                "sessions": len(self._affinity),
                "nodes": [
                    {
                        "url": node.url,
                        "ready": node.ready,
                        "slots": node.slots,
                        "inflight": node.inflight,
                        "served": node.served,
                        "failed": node.failed,
                        "model": node.model,
                    }
                    for node in self._nodes.values()
                    if not node.removed
                ],
            }

    # --- internals ------------------------------------------------------------------------------

    def _purge_locked(self, now: float) -> None:
        """Drop expired affinities, then evict the oldest beyond `MAX_SESSIONS`."""
        while self._affinity:
            _, (_, expires_at) = next(iter(self._affinity.items()))
            if expires_at > now:
                break
            self._affinity.popitem(last=False)
        while len(self._affinity) > MAX_SESSIONS:
            self._affinity.popitem(last=False)

    def _forget_locked(self, url: str) -> None:
        """Drop the affinities pointing at `url`."""
        for session in [key for key, (held, _) in self._affinity.items() if held == url]:
            del self._affinity[session]

    def _eligible(self, exclude: frozenset[str]) -> list[str]:
        return [
            url
            for url, node in self._nodes.items()
            if node.ready and not node.removed and url not in exclude
        ]

    def _pick_locked(self, eligible: list[str], waiter: _Waiter) -> str | None:
        """Node for `waiter` among `eligible`, or None when it has to stay queued.

        A session keeps its node while that node has a free slot and no request of the session
        is in progress. A full node never keeps a session waiting, and requests that begin
        alike and run together are spread: the request goes to the least loaded node with a
        free slot and the session is re-bound to it. Only when no eligible node has a free
        slot does the request stay queued.
        """
        held = None
        if waiter.session is not None and waiter.session not in self._running:
            held = self._affinity.get(waiter.session)
        if held is not None and held[0] in eligible:
            node = self._nodes[held[0]]
            if node.inflight < node.slots:
                return held[0]
        free = [url for url in eligible if self._nodes[url].inflight < self._nodes[url].slots]
        if not free:
            return None
        # Least loaded first, constructor order on ties.
        return min(free, key=lambda url: self._nodes[url].inflight)

    def _grant_locked(self) -> None:
        """Walk the queue in arrival order and hand out nodes. Caller holds the lock."""
        now = self._now()
        self._purge_locked(now)
        waiting: deque[_Waiter] = deque()
        for waiter in self._queue:
            eligible = self._eligible(waiter.exclude)
            if not eligible:
                if self._when_down == "error":
                    waiter.resolve(None)
                    continue
                # A retry must not keep it off the only node that will come back:
                # drop the exclude and try again in this same pass.
                waiter.exclude = frozenset()
                eligible = self._eligible(waiter.exclude)
                if not eligible:
                    waiting.append(waiter)
                    continue
            target = self._pick_locked(eligible, waiter)
            if target is None:
                waiting.append(waiter)
                continue
            self._nodes[target].inflight += 1
            waiter.resolve(target)
            if waiter.session is not None:
                self._running[waiter.session] = self._running.get(waiter.session, 0) + 1
                self._affinity[waiter.session] = (target, now + self._ttl)
                self._affinity.move_to_end(waiter.session)
        self._queue = waiting
        self._purge_locked(now)
        self._cond.notify_all()
