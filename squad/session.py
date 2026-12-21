"""Conversation key resolution: map a request to a stable node key."""

from __future__ import annotations

import hashlib
import json

SESSION_HEADER = "X-Session-Id"


def session_key(body: object, headers) -> str | None:
    """Return the conversation key for ``body``, or None if it cannot be derived.

    Order: explicit ``session_id``, then the ``X-Session-Id`` header, then a
    hash of the conversation head (everything up to and including the first
    user message, plus the top-level ``system``).
    """
    if isinstance(body, dict):
        session_id = body.get("session_id")
        if isinstance(session_id, str) and session_id.strip():
            return session_id.strip()

    header = _header_value(headers, SESSION_HEADER)
    if header is not None:
        return header

    head = _head(body)
    if head is None:
        return None

    system = body.get("system") if isinstance(body, dict) else None
    payload = json.dumps(
        {"system": system, "head": head},
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
    )
    digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()
    return "h:" + digest[:32]


def _header_value(headers, name: str) -> str | None:
    """Read a header from any object exposing ``.get``; None when blank."""
    if headers is None:
        return None
    get = getattr(headers, "get", None)
    if get is None:
        return None
    value = get(name)
    if isinstance(value, str) and value.strip():
        return value.strip()
    return None


def _head(body: object) -> list | None:
    """Messages up to and including the first user message, or None."""
    if not isinstance(body, dict):
        return None
    messages = body.get("messages")
    if not isinstance(messages, list):
        # Responses API: only accept "input" when it is a list.
        messages = body.get("input")
        if not isinstance(messages, list):
            return None
    head: list = []
    for item in messages:
        head.append(item)
        if isinstance(item, dict) and item.get("role") == "user":
            return head
    return None
