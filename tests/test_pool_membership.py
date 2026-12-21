"""Membership: `add`/`remove` at runtime, and what `set_ready` may not do."""

import threading

from squad.pool import Pool

A = "http://a:7000"
B = "http://b:7000"


def _acquire_async(pool, session=None, exclude=frozenset()):
    """Start a thread calling `pool.acquire`; returns (thread, result box)."""
    box: dict = {}

    def run():
        try:
            box["url"] = pool.acquire(session, exclude)
        except BaseException as exc:  # pragma: no cover - reported by the checks below
            box["error"] = exc

    thread = threading.Thread(target=run, daemon=True)
    thread.start()
    return thread, box


def _urls(snapshot):
    return [node["url"] for node in snapshot["nodes"]]


def test_add_then_set_ready_makes_it_eligible():
    pool = Pool([])
    pool.add(A)
    assert _urls(pool.snapshot()) == [A]
    assert pool.snapshot()["nodes"][0]["ready"] is False

    pool.set_ready(A, True)
    thread, box = _acquire_async(pool, "s1")
    thread.join(1)
    assert "error" not in box
    assert box["url"] == A


def test_add_is_idempotent():
    pool = Pool([])
    pool.add(A)
    pool.add(A)
    pool.add(A)
    snapshot = pool.snapshot()
    assert _urls(snapshot) == [A]
    assert len(snapshot["nodes"]) == 1


def test_remove_while_idle_deletes_it():
    pool = Pool([A, B])
    pool.set_ready(A, True)
    pool.set_ready(B, True)

    pool.remove(A)
    assert _urls(pool.snapshot()) == [B]


def test_remove_while_inflight_is_never_granted_again():
    pool = Pool([A, B])
    pool.set_ready(A, True)
    pool.set_ready(B, True)

    first, box1 = _acquire_async(pool, "s1")
    first.join(1)
    assert box1["url"] == A

    pool.remove(A)
    assert _urls(pool.snapshot()) == [B]

    second, box2 = _acquire_async(pool, "s2")
    second.join(1)
    assert box2["url"] == B

    pool.release(A, True)
    assert _urls(pool.snapshot()) == [B]

    pool.release(B, True)
    third, box3 = _acquire_async(pool, "s3")
    third.join(1)
    assert box3["url"] == B
    assert _urls(pool.snapshot()) == [B]


def test_session_bound_to_a_removed_node_moves():
    pool = Pool([A, B])
    pool.set_ready(A, True)
    pool.set_ready(B, True)

    first, box1 = _acquire_async(pool, "s1")
    first.join(1)
    assert box1["url"] == A

    pool.remove(A)
    second, box2 = _acquire_async(pool, "s1")
    second.join(1)
    assert box2["url"] == B


def test_set_ready_after_remove_does_not_bring_it_back():
    pool = Pool([A])
    pool.set_ready(A, True)
    pool.remove(A)

    pool.set_ready(A, True)
    assert pool.snapshot()["nodes"] == []


def test_set_ready_on_unknown_url_does_not_create_it():
    pool = Pool([])
    pool.set_ready("http://c:7000", True)
    assert pool.snapshot()["nodes"] == []


def test_add_after_remove_brings_it_back_not_ready():
    pool = Pool([], when_down="wait")
    pool.add(A)
    pool.set_ready(A, True)
    pool.remove(A)

    pool.add(A)
    nodes = pool.snapshot()["nodes"]
    assert _urls(pool.snapshot()) == [A]
    assert nodes[0]["ready"] is False

    thread, box = _acquire_async(pool, "s1")
    thread.join(0.2)
    assert thread.is_alive()
    assert "url" not in box

    pool.set_ready(A, True)
    thread.join(1)
    assert box["url"] == A


def test_when_down_error_waiting_acquire_returns_none_when_the_only_node_is_removed():
    pool = Pool([A], when_down="error")
    pool.set_ready(A, True)

    first, box1 = _acquire_async(pool, "s1")
    first.join(1)
    assert box1["url"] == A

    second, box2 = _acquire_async(pool, "s2")
    second.join(0.2)
    assert second.is_alive()

    pool.remove(A)
    second.join(1)
    assert box2["url"] is None
