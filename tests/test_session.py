"""Tests for squad.session.session_key."""

from squad.session import session_key


class _Headers:
    """Minimal stand-in for http.client.HTTPMessage."""

    def __init__(self, values):
        self._values = values

    def get(self, name):
        return self._values.get(name)


def test_session_id_wins_over_header():
    body = {
        "session_id": "  abc  ",
        "messages": [{"role": "user", "content": "hello"}],
    }
    assert session_key(body, {"X-Session-Id": "header-id"}) == "abc"


def test_header_used_alone():
    body = {"messages": [{"role": "user", "content": "hello"}]}
    assert session_key(body, {"X-Session-Id": "  hdr  "}) == "hdr"


def test_header_read_from_http_message_like_object():
    body = {"input": [{"role": "user", "content": "hello"}]}
    headers = _Headers({"X-Session-Id": "from-http-message"})
    assert session_key(body, headers) == "from-http-message"


def test_blank_session_id_and_header_fall_back_to_hash():
    body = {"session_id": "   ", "messages": [{"role": "user", "content": "hi"}]}
    key = session_key(body, {"X-Session-Id": "  "})
    assert key.startswith("h:")
    assert len(key) == 34


def test_same_head_different_tail_same_key():
    first = {"role": "user", "content": "hello"}
    reply = {"role": "assistant", "content": "hi there"}
    body_a = {"messages": [first, reply, {"role": "user", "content": "again"}]}
    body_b = {"messages": [first, reply, {"role": "user", "content": "something else"}]}
    key_a = session_key(body_a, None)
    key_b = session_key(body_b, None)
    assert key_a == key_b
    assert key_a.startswith("h:")
    assert len(key_a) == 34


def test_different_first_user_message_different_key():
    key_a = session_key({"messages": [{"role": "user", "content": "one"}]}, None)
    key_b = session_key({"messages": [{"role": "user", "content": "two"}]}, None)
    assert key_a != key_b


def test_different_system_different_key():
    messages = [{"role": "user", "content": "hello"}]
    key_a = session_key({"system": "be terse", "messages": messages}, None)
    key_b = session_key({"system": "be verbose", "messages": messages}, None)
    assert key_a != key_b


def test_non_dict_element_is_part_of_head():
    user = {"role": "user", "content": "hello"}
    key_a = session_key({"messages": ["preamble", user]}, None)
    key_b = session_key({"messages": [user]}, None)
    assert key_a != key_b


def test_string_input_returns_none():
    assert session_key({"input": "hello"}, None) is None


def test_non_dict_body_returns_none():
    assert session_key(["not", "a", "body"], None) is None
    assert session_key(None, None) is None
    assert session_key("plain string", None) is None


def test_no_user_message_returns_none():
    assert session_key({"messages": [{"role": "system", "content": "x"}]}, None) is None
    assert session_key({"input": [{"role": "assistant", "content": "x"}]}, None) is None
    assert session_key({"messages": []}, None) is None
