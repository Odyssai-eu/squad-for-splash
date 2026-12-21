"""Download, verify and extract an official Splash release, outside the app (decision 3)."""

from __future__ import annotations

import hashlib
import json
import re
import shutil
import tarfile
import urllib.request
from pathlib import Path

RELEASES_API = "https://api.github.com/repos/incoai/splash/releases"
ASSET_RE = re.compile(r"^splash-(?P<v>[^-]+)-arm64-macos\d+\.tar\.gz$")

SUPPORT_DIR = Path("Library/Application Support/Squad for Splash/splash")

CHUNK_SIZE = 1 << 20
API_TIMEOUT = 30
DOWNLOAD_TIMEOUT = 300
_HEX64 = re.compile(r"^[0-9a-fA-F]{64}$")


class NodeError(Exception):
    """Raised when a Splash install cannot be completed."""


def _open_json(url: str, opener) -> dict:
    request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json"})
    with opener(request, timeout=API_TIMEOUT) as response:
        return json.loads(response.read().decode("utf-8"))


def resolve_release(version: str | None, opener=urllib.request.urlopen) -> tuple[str, str, str]:
    """Return (tag, archive url, checksum url) for a Splash release."""
    url = RELEASES_API + "/latest" if version is None else RELEASES_API + "/tags/" + version
    data = _open_json(url, opener)
    tag = str(data.get("tag_name") or version or "")
    assets = data.get("assets") or []
    names = [str(asset.get("name", "")) for asset in assets]

    archives = [asset for asset in assets if ASSET_RE.match(str(asset.get("name", "")))]
    if not archives:
        found = ", ".join(names) if names else "none"
        raise NodeError(f"no Splash arm64 tarball in release {tag}; assets found: {found}")
    if len(archives) > 1:
        found = ", ".join(sorted(str(asset.get("name", "")) for asset in archives))
        raise NodeError(f"ambiguous Splash archive listing for release {tag}: {found}")

    archive = archives[0]
    name = str(archive.get("name", ""))
    archive_url = str(archive.get("browser_download_url", ""))
    digest_url = None
    for asset in assets:
        if str(asset.get("name", "")) == name + ".sha256":
            digest_url = str(asset.get("browser_download_url", ""))
    if not digest_url:
        raise NodeError(f"missing checksum file {name}.sha256 for release {tag}")
    return tag, archive_url, digest_url


def _extracted_root(tag_dir: Path) -> Path | None:
    """Return the single top-level directory of an extracted Splash, if usable."""
    if not tag_dir.is_dir():
        return None
    subdirs = sorted(path for path in tag_dir.iterdir() if path.is_dir())
    if len(subdirs) != 1:
        return None
    root = subdirs[0]
    if (root / "python/bin/python3").is_file() and (root / "install/launcher.py").is_file():
        return root
    return None


def _read_digest(url: str, opener) -> str:
    with opener(url, timeout=DOWNLOAD_TIMEOUT) as response:
        text = response.read().decode("utf-8", "replace")
    words = text.split()
    if not words or not _HEX64.match(words[0]):
        raise NodeError(f"cannot read a sha256 digest from {url}")
    return words[0].lower()


def _download(url: str, dest: Path, opener, digest: str) -> None:
    hasher = hashlib.sha256()
    with opener(url, timeout=DOWNLOAD_TIMEOUT) as response, dest.open("wb") as handle:
        while True:
            chunk = response.read(CHUNK_SIZE)
            if not chunk:
                break
            hasher.update(chunk)
            handle.write(chunk)
    got = hasher.hexdigest()
    if got != digest:
        raise NodeError(f"checksum mismatch for {dest.name}: expected {digest}, got {got}")


def ensure_splash(version: str | None, home: Path, opener=urllib.request.urlopen) -> Path:
    """Return the extracted Splash root, downloading and verifying it if needed."""
    tag = version
    archive_url: str | None = None
    digest_url: str | None = None
    if version is None:
        tag, archive_url, digest_url = resolve_release(None, opener)

    tag_dir = home / SUPPORT_DIR / tag
    root = _extracted_root(tag_dir)
    if root is not None:
        return root

    if archive_url is None:
        # Not installed yet: ask the API for the archive of this version.
        tag, archive_url, digest_url = resolve_release(version, opener)
        tag_dir = home / SUPPORT_DIR / tag

    shutil.rmtree(tag_dir, ignore_errors=True)
    tag_dir.mkdir(parents=True, exist_ok=True)

    asset = archive_url.rsplit("/", 1)[-1]
    part = tag_dir / (asset + ".part")
    try:
        digest = _read_digest(digest_url, opener)
        _download(archive_url, part, opener, digest)
        with tarfile.open(part) as tar:
            tar.extractall(tag_dir, filter="data")
    except BaseException:
        part.unlink(missing_ok=True)
        shutil.rmtree(tag_dir, ignore_errors=True)
        raise
    part.unlink(missing_ok=True)

    root = _extracted_root(tag_dir)
    if root is None:
        shutil.rmtree(tag_dir, ignore_errors=True)
        raise NodeError(
            "the layout of this Splash version changed: "
            "missing python/bin/python3 or install/launcher.py"
        )
    return root


def serve_args(root: Path, splash_args: list[str], port: int = 8000) -> list[str]:
    """Build the Splash serve command line, keeping user options untouched."""
    args = [
        str(root / "python/bin/python3"),
        "-s",
        "-u",
        str(root / "install/launcher.py"),
        "serve",
        *splash_args,
    ]
    if not any(a == "--host" or a.startswith("--host=") for a in splash_args):
        args += ["--host", "0.0.0.0"]
    if not any(a == "--port" or a.startswith("--port=") for a in splash_args):
        args += ["--port", str(port)]
    return args
