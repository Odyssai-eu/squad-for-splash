import threading

import pytest

from squad.pool import Pool


def _start(pool, results, session=None, exclude=frozenset()):
    """Run one blocking `acquire` in a daemon thread, appending its result."""
    thread = threading.Thread(
        target=lambda: results.append(pool.acquire(session, exclude)), daemon=True
    )
    thread.start()
    return thread


def test_least_loaded_then_blocks_until_release():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True)

    assert pool.acquire(None) == "http://a"
    assert pool.acquire(None) == "http://b"

    got = []
    thread = _start(pool, got)
    thread.join(timeout=0.2)
    assert thread.is_alive() and got == []
    assert pool.snapshot()["queue"] == 1

    pool.release("http://a", True)
    thread.join(timeout=0.2)
    assert not thread.is_alive()
    assert got == ["http://a"]

    pool.release("http://a", True)
    pool.release("http://b", True)
    assert pool.snapshot()["nodes"][0]["served"] == 2


def test_affinity_keeps_the_session_on_its_node():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True, slots=2)
    pool.set_ready("http://b", True)

    assert pool.acquire("s") == "http://a"
    assert pool.acquire(None) == "http://b"
    assert pool.acquire(None) == "http://a"
    pool.release("http://a", True, "s")  # the turn is over, A still runs another request
    pool.release("http://b", True)  # B is now the least loaded node

    assert pool.acquire("s") == "http://a"  # affinity wins over load
    pool.release("http://a", True, "s")
    pool.release("http://a", True)


def test_full_node_sends_its_session_to_a_free_node():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True)
    assert pool.acquire("s") == "http://a"

    got = []
    thread = _start(pool, got, session="s")
    thread.join(timeout=0.5)
    assert not thread.is_alive()
    assert got == ["http://b"]  # A is full: the session moves instead of waiting

    pool.release("http://a", True, "s")
    pool.release("http://b", True, "s")

    assert pool.acquire("s") == "http://b"  # the session is now bound to B
    pool.release("http://b", True, "s")


def test_session_waits_only_when_every_node_is_full():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True)
    assert pool.acquire("s") == "http://a"
    assert pool.acquire(None) == "http://b"

    got = []
    thread = _start(pool, got, session="s")
    thread.join(timeout=0.2)
    assert thread.is_alive() and got == []  # both nodes are full

    pool.release("http://b", True)
    thread.join(timeout=0.2)
    assert got == ["http://b"]  # A is still full, B has the free slot

    pool.release("http://a", True)
    pool.release("http://b", True)


def test_waiting_waiter_does_not_block_the_next_one():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True)
    assert pool.acquire("s") == "http://a"  # A is full and s may only use A, so it waits

    first, second = [], []
    stuck = _start(pool, first, session="s", exclude=frozenset({"http://b"}))
    stuck.join(timeout=0.2)
    assert stuck.is_alive()

    free = _start(pool, second)
    free.join(timeout=0.2)
    assert not free.is_alive() and second == ["http://b"]

    pool.release("http://a", True)
    stuck.join(timeout=0.2)
    assert first == ["http://a"]

    pool.release("http://b", True)
    pool.release("http://a", True)


def test_node_down_forgets_its_sessions():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True)
    assert pool.acquire("s") == "http://a"
    pool.release("http://a", True)

    pool.set_ready("http://a", False)
    assert pool.acquire("s") == "http://b"
    pool.release("http://b", True)


def test_error_mode_refuses_waiters_when_no_node_is_ready():
    pool = Pool(["http://a"])
    pool.set_ready("http://a", True)
    assert pool.acquire(None) == "http://a"

    got = []
    thread = _start(pool, got)
    thread.join(timeout=0.2)
    assert thread.is_alive()

    pool.set_ready("http://a", False)
    thread.join(timeout=0.2)
    assert got == [None]

    pool.release("http://a", True)


def test_wait_mode_blocks_until_a_node_comes_back():
    pool = Pool(["http://a"], when_down="wait")
    got = []
    thread = _start(pool, got)
    thread.join(timeout=0.2)
    assert thread.is_alive()
    assert pool.snapshot()["queue"] == 1

    pool.set_ready("http://a", True)
    thread.join(timeout=0.2)
    assert got == ["http://a"]

    pool.release("http://a", True)


def test_wait_mode_drops_exclude_to_use_the_only_node_that_comes_back():
    pool = Pool(["http://a"], when_down="wait")
    got = []
    thread = _start(pool, got, exclude=frozenset({"http://a"}))
    thread.join(timeout=0.2)
    assert thread.is_alive() and got == []

    pool.set_ready("http://a", True)
    thread.join(timeout=0.2)
    assert got == ["http://a"]

    pool.release("http://a", True)


def test_wait_mode_retries_without_exclude_in_the_same_pass():
    pool = Pool(["http://a", "http://b"], when_down="wait")
    pool.set_ready("http://a", True)

    got = []
    thread = _start(pool, got, exclude=frozenset({"http://a"}))
    thread.join(timeout=0.2)
    assert not thread.is_alive()
    assert got == ["http://a"]

    pool.release("http://a", True)


def test_exclude_is_never_returned():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True)

    assert pool.acquire(None, exclude=frozenset({"http://a"})) == "http://b"
    pool.release("http://b", True)

    assert pool.acquire("s") == "http://a"
    pool.release("http://a", True)
    assert pool.acquire("s", exclude=frozenset({"http://a"})) == "http://b"
    pool.release("http://b", True)


def test_affinity_expires_after_the_ttl():
    clock = [1000.0]
    pool = Pool(["http://a", "http://b"], affinity_ttl_s=10, now=lambda: clock[0])
    pool.set_ready("http://a", True, slots=2)
    pool.set_ready("http://b", True)

    assert pool.acquire("s") == "http://a"
    assert pool.acquire(None) == "http://b"
    pool.release("http://b", True)  # B is now the least loaded node
    assert pool.snapshot()["sessions"] == 1

    clock[0] += 11
    assert pool.snapshot()["sessions"] == 0
    assert pool.acquire("s") == "http://b"  # expired: rebound to the least loaded node

    pool.release("http://a", True)
    pool.release("http://b", True)


def test_slots_allow_two_parallel_requests():
    pool = Pool(["http://a"])
    pool.set_ready("http://a", True, slots=2)
    assert pool.acquire(None) == "http://a"
    assert pool.acquire(None) == "http://a"

    got = []
    thread = _start(pool, got)
    thread.join(timeout=0.2)
    assert thread.is_alive()

    pool.release("http://a", True)
    thread.join(timeout=0.2)
    assert got == ["http://a"]

    pool.release("http://a", True)
    pool.release("http://a", True)


def test_set_ready_keeps_previous_slots_and_model():
    pool = Pool(["http://a"])
    pool.set_ready("http://a", True, slots=3, model="splash:7b")
    pool.set_ready("http://a", True)
    assert pool.snapshot()["nodes"][0]["slots"] == 3
    assert pool.snapshot()["nodes"][0]["model"] == "splash:7b"

    pool.set_ready("http://a", True, slots=0)
    assert pool.snapshot()["nodes"][0]["slots"] == 3


def test_snapshot_reports_queue_and_inflight():
    pool = Pool(["http://a", "http://b"])
    pool.set_ready("http://a", True)
    pool.set_ready("http://b", True, slots=2, model="splash:7b")

    assert pool.acquire(None) == "http://a"
    assert pool.acquire(None) == "http://b"
    assert pool.acquire(None) == "http://b"  # second slot of B

    got = []
    thread = _start(pool, got)
    thread.join(timeout=0.2)
    assert thread.is_alive() and got == []

    snap = pool.snapshot()
    assert snap["queue"] == 1
    assert snap["sessions"] == 0
    assert snap["nodes"] == [
        {
            "url": "http://a",
            "ready": True,
            "slots": 1,
            "inflight": 1,
            "served": 0,
            "failed": 0,
            "model": None,
        },
        {
            "url": "http://b",
            "ready": True,
            "slots": 2,
            "inflight": 2,
            "served": 0,
            "failed": 0,
            "model": "splash:7b",
        },
    ]

    pool.release("http://a", False)
    pool.release("http://b", True)
    thread.join(timeout=0.2)
    assert got == ["http://a"]
    pool.release("http://a", True)
    pool.release("http://b", True)

    snap = pool.snapshot()
    assert snap["queue"] == 0
    assert snap["nodes"][0]["failed"] == 1
    assert snap["nodes"][0]["served"] == 1
    assert snap["nodes"][1]["served"] == 2


def test_when_down_is_validated():
    with pytest.raises(ValueError):
        Pool(["http://a"], when_down="retry")


def test_requests_that_begin_alike_and_run_together_are_spread():
    pool = Pool(["http://a", "http://b", "http://c"])
    for url in ("http://a", "http://b", "http://c"):
        pool.set_ready(url, True, slots=4)
    first = pool.acquire("same")
    pool.release(first, True, "same")

    together = [pool.acquire("same") for _ in range(3)]
    assert sorted(together) == ["http://a", "http://b", "http://c"]


def test_the_next_turn_goes_back_to_its_node_once_the_previous_one_is_over():
    pool = Pool(["http://a", "http://b"])
    for url in ("http://a", "http://b"):
        pool.set_ready(url, True, slots=4)
    other = pool.acquire("other")
    held = pool.acquire("chat")
    assert (other, held) == ("http://a", "http://b")
    pool.release(other, True, "other")
    pool.release(held, True, "chat")
    # Both are idle: without affinity the tie would go to http://a.
    assert pool.acquire("chat") == "http://b"
