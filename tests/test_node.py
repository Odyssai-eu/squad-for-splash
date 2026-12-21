"""Tests for squad.node: no network."""

from __future__ import annotations

import hashlib
import io
import json
import os
import plistlib
import subprocess
import tarfile
import urllib.request
from pathlib import Path

import pytest

from squad.node import (
    ASSET_RE,
    RELEASES_API,
    SUPPORT_DIR,
    NodeError,
    ensure_splash,
    resolve_release,
    serve_args,
)

TAG = "1.9.0"
TOP = f"splash-{TAG}-arm64-macos26"
ARCHIVE_NAME = f"{TOP}.tar.gz"
ARCHIVE_URL = f"https://github.com/incoai/splash/releases/download/{TAG}/{ARCHIVE_NAME}"
SHA_URL = ARCHIVE_URL + ".sha256"

# Real release JSON (trimmed) for 1.9.0.
RELEASE_JSON = """{"assets":[{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/appcast.xml","name":"appcast.xml"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/SHA256SUMS","name":"SHA256SUMS"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/splash-1.9.0-arm64-macos26.tar.gz","name":"splash-1.9.0-arm64-macos26.tar.gz"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/splash-1.9.0-arm64-macos26.tar.gz.sha256","name":"splash-1.9.0-arm64-macos26.tar.gz.sha256"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/splash-1.9.0.arm64_tahoe.bottle.tar.gz","name":"splash-1.9.0.arm64_tahoe.bottle.tar.gz"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/splash-1.9.0.arm64_tahoe.bottle.tar.gz.sha256","name":"splash-1.9.0.arm64_tahoe.bottle.tar.gz.sha256"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/Splash-1.9.0.dmg","name":"Splash-1.9.0.dmg"},{"browser_download_url":"https://github.com/incoai/splash/releases/download/1.9.0/Splash.dmg","name":"Splash.dmg"}],"tag_name":"1.9.0"}"""


class FakeOpener:
    """Serves in-memory bytes keyed by URL and counts the calls."""

    def __init__(self, files: dict[str, bytes]) -> None:
        self.files = dict(files)
        self.calls: list[str] = []
        self.requests: list[object] = []

    def __call__(self, target, timeout=None):
        url = getattr(target, "full_url", None) or str(target)
        self.calls.append(url)
        self.requests.append(target)
        if url not in self.files:
            raise AssertionError(f"unexpected URL: {url}")
        return io.BytesIO(self.files[url])


class FakeRun:
    """Records launchctl calls instead of running them."""

    def __init__(self, returncode: int = 0, stdout: str = "") -> None:
        self.calls: list[tuple[list[str], bool, bool]] = []
        self.returncode = returncode
        self.stdout = stdout

    def __call__(self, argv, check=False, capture_output=False, text=False, **kwargs):
        self.calls.append((list(argv), check, text))
        return subprocess.CompletedProcess(
            list(argv), self.returncode, stdout=self.stdout, stderr=""
        )


def _release(assets=None) -> bytes:
    data = json.loads(RELEASE_JSON)
    if assets is not None:
        data["assets"] = assets
    return json.dumps(data).encode()


def _make_tarball(path: Path, top: str, files: dict[str, bytes]) -> None:
    with tarfile.open(path, "w:gz") as tar:
        for name, body in files.items():
            info = tarfile.TarInfo(name)
            info.size = len(body)
            info.mode = 0o644
            tar.addfile(info, io.BytesIO(body))


def _splash_files(tmp_path: Path) -> dict[str, bytes]:
    archive = tmp_path / ARCHIVE_NAME
    _make_tarball(
        archive,
        TOP,
        {
            f"{TOP}/python/bin/python3": b"#!/bin/sh\n",
            f"{TOP}/install/launcher.py": b"# launcher\n",
        },
    )
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    return {
        RELEASES_API + "/latest": _release(),
        ARCHIVE_URL: archive.read_bytes(),
        SHA_URL: f"{digest}  {ARCHIVE_NAME}\n".encode(),
    }


# --- resolve_release -------------------------------------------------------


def test_resolve_release_picks_tarball_and_checksum():
    opener = FakeOpener({RELEASES_API + "/latest": _release()})
    tag, url, sha_url = resolve_release(None, opener)
    assert tag == "1.9.0"
    assert url == ARCHIVE_URL
    assert sha_url == SHA_URL
    assert opener.calls == [RELEASES_API + "/latest"]


def test_resolve_release_with_version_reads_tag_endpoint():
    opener = FakeOpener({RELEASES_API + "/tags/1.8.2": _release()})
    tag, url, sha_url = resolve_release("1.8.2", opener)
    assert (tag, url, sha_url) == ("1.9.0", ARCHIVE_URL, SHA_URL)
    assert opener.calls == [RELEASES_API + "/tags/1.8.2"]


def test_resolve_release_sends_github_accept_header():
    opener = FakeOpener({RELEASES_API + "/latest": _release()})
    resolve_release(None, opener)
    request = opener.requests[0]
    assert isinstance(request, urllib.request.Request)
    assert request.get_header("Accept") == "application/vnd.github+json"


def test_resolve_release_rejects_two_archives():
    assets = json.loads(RELEASE_JSON)["assets"] + [
        {
            "name": "splash-1.9.1-arm64-macos26.tar.gz",
            "browser_download_url": "https://example.invalid/splash-1.9.1-arm64-macos26.tar.gz",
        }
    ]
    opener = FakeOpener({RELEASES_API + "/latest": _release(assets)})
    with pytest.raises(NodeError) as excinfo:
        resolve_release(None, opener)
    message = str(excinfo.value)
    assert "splash-1.9.0-arm64-macos26.tar.gz" in message
    assert "splash-1.9.1-arm64-macos26.tar.gz" in message


def test_resolve_release_rejects_no_archive():
    assets = [a for a in json.loads(RELEASE_JSON)["assets"] if not ASSET_RE.match(a["name"])]
    opener = FakeOpener({RELEASES_API + "/latest": _release(assets)})
    with pytest.raises(NodeError) as excinfo:
        resolve_release(None, opener)
    message = str(excinfo.value)
    assert "Splash.dmg" in message
    assert "SHA256SUMS" in message


def test_resolve_release_requires_checksum():
    assets = [a for a in json.loads(RELEASE_JSON)["assets"] if not a["name"].endswith(".sha256")]
    opener = FakeOpener({RELEASES_API + "/latest": _release(assets)})
    with pytest.raises(NodeError) as excinfo:
        resolve_release(None, opener)
    assert ARCHIVE_NAME + ".sha256" in str(excinfo.value)


# --- ensure_splash ---------------------------------------------------------


def test_ensure_splash_extracts_root(tmp_path):
    home = tmp_path / "home"
    opener = FakeOpener(_splash_files(tmp_path))
    root = ensure_splash(None, home, opener)
    assert root == home / SUPPORT_DIR / TAG / TOP
    assert (root / "python/bin/python3").is_file()
    assert (root / "install/launcher.py").is_file()
    assert opener.calls == [RELEASES_API + "/latest", SHA_URL, ARCHIVE_URL]
    # the .part file is gone
    assert not list((home / SUPPORT_DIR / TAG).rglob("*.part"))


def test_ensure_splash_second_call_downloads_nothing(tmp_path):
    home = tmp_path / "home"
    opener = FakeOpener(_splash_files(tmp_path))
    first = ensure_splash(None, home, opener)
    before = len(opener.calls)
    assert ensure_splash(None, home, opener) == first
    # Without a version, the tag is unknown: one /latest lookup is allowed,
    # but nothing may be downloaded a second time.
    added = opener.calls[before:]
    assert added == [RELEASES_API + "/latest"]
    assert opener.calls.count(ARCHIVE_URL) == 1
    assert opener.calls.count(SHA_URL) == 1


def test_ensure_splash_with_version_skips_network_when_installed(tmp_path):
    home = tmp_path / "home"
    opener = FakeOpener(_splash_files(tmp_path))
    first = ensure_splash(None, home, opener)
    offline = FakeOpener({})
    assert ensure_splash(TAG, home, offline) == first
    assert offline.calls == []


def test_ensure_splash_bad_checksum_leaves_nothing(tmp_path):
    home = tmp_path / "home"
    files = _splash_files(tmp_path)
    files[SHA_URL] = ("0" * 64 + "  " + ARCHIVE_NAME + "\n").encode()
    opener = FakeOpener(files)
    with pytest.raises(NodeError) as excinfo:
        ensure_splash(None, home, opener)
    assert "checksum mismatch" in str(excinfo.value)
    assert not (home / SUPPORT_DIR / TAG).exists()
    assert not list(home.rglob("*.part"))


def test_ensure_splash_rejects_changed_layout(tmp_path):
    home = tmp_path / "home"
    archive = tmp_path / ARCHIVE_NAME
    _make_tarball(archive, TOP, {f"{TOP}/bin/splash": b"binary\n"})
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    opener = FakeOpener(
        {
            RELEASES_API + "/latest": _release(),
            ARCHIVE_URL: archive.read_bytes(),
            SHA_URL: f"{digest}  {ARCHIVE_NAME}\n".encode(),
        }
    )
    with pytest.raises(NodeError) as excinfo:
        ensure_splash(None, home, opener)
    assert "the layout of this Splash version changed" in str(excinfo.value)
    assert not (home / SUPPORT_DIR / TAG).exists()


# --- serve_args -----------------------------------------------------------


def test_serve_args_keeps_user_options_in_order():
    root = Path("/tmp/splash")
    args = serve_args(
        root,
        ["--model", "unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS", "--max-concurrent-requests", "1"],
        port=8123,
    )
    assert args == [
        "/tmp/splash/python/bin/python3",
        "-s",
        "-u",
        "/tmp/splash/install/launcher.py",
        "serve",
        "--model",
        "unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS",
        "--max-concurrent-requests",
        "1",
        "--host",
        "0.0.0.0",
        "--port",
        "8123",
    ]


def test_serve_args_adds_host_only_when_absent():
    root = Path("/tmp/splash")
    assert serve_args(root, [])[-4:] == ["--host", "0.0.0.0", "--port", "8000"]
    args = serve_args(root, ["--host", "127.0.0.1"])
    # The user's --host is kept, and no second --host is appended.
    assert args[5:] == ["--host", "127.0.0.1", "--port", "8000"]


def test_serve_args_does_not_add_host_when_inline():
    root = Path("/tmp/splash")
    args = serve_args(root, ["--host=127.0.0.1", "--port=9000"])
    assert args[5:] == ["--host=127.0.0.1", "--port=9000"]
