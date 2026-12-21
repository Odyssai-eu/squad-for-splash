"""Squad for Splash: the engine's configuration file, read and written atomically."""

from __future__ import annotations

import json
import os
import re
import tempfile
from dataclasses import asdict, dataclass, replace
from pathlib import Path

from .splash import Recipe

ROLES = ("master", "replica")
WHEN_DOWN = ("error", "wait")
CLUSTER_RE = re.compile(r"^[A-Za-z0-9_-]{1,63}$")
KEYS = tuple(f.name for f in dataclass(Config).fields) if False else ()  # placeholder, replaced below


class ConfigError(ValueError):
    """The configuration is not usable."""


@dataclass(frozen=True)
class Config:
    """What one Mac of the cluster is told to do."""

    role: str = "master"
    cluster: str = "squad"
    recipe: dict | None = None
    when_down: str = "error"
    port: int = 8800
    splash_port: int = 8000


KEYS = tuple(Config.__dataclass_fields__)


def validate(cfg: Config) -> Config:
    """Check a configuration and return it with the recipe normalized."""
    if not isinstance(cfg, Config):
        raise ConfigError("expected a Config")
    if cfg.role not in ROLES:
        raise ConfigError(f"role must be one of {', '.join(ROLES)}, got {cfg.role!r}")
    if not isinstance(cfg.cluster, str) or not CLUSTER_RE.match(cfg.cluster):
        raise ConfigError("cluster must match ^[A-Za-z0-9_-]{1,63}$")
    recipe = cfg.recipe
    if recipe is not None:
        if not isinstance(recipe, dict):
            raise ConfigError("recipe must be an object or null")
        try:
            recipe = Recipe.from_json(recipe).to_json()
        except ValueError as exc:
            raise ConfigError(f"recipe is invalid: {exc}") from exc
    if cfg.when_down not in WHEN_DOWN:
        raise ConfigError(f"when_down must be one of {', '.join(WHEN_DOWN)}, got {cfg.when_down!r}")
    for name in ("port", "splash_port"):
        value = getattr(cfg, name)
        if isinstance(value, bool) or not isinstance(value, int) or not 1 <= value <= 65535:
            raise ConfigError(f"{name} must be an integer between 1 and 65535")
    if cfg.port == cfg.splash_port:
        raise ConfigError("port and splash_port must differ")
    return replace(cfg, recipe=recipe)


def default_path(home: Path) -> Path:
    """Where the configuration of this Mac lives."""
    return Path(home) / "Library" / "Application Support" / "Squad for Splash" / "config.json"


def load(path: Path) -> Config:
    """Read a configuration; a missing file gives the defaults."""
    path = Path(path)
    try:
        raw = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        return Config()
    except OSError as exc:
        raise ConfigError(f"cannot read {path}: {exc}") from exc
    try:
        data = json.loads(raw)
    except Exception as exc:
        raise ConfigError(f"{path} is not valid JSON: {exc}") from exc
    if not isinstance(data, dict):
        raise ConfigError(f"{path} must hold a JSON object")
    unknown = sorted(set(data) - set(KEYS))
    if unknown:
        raise ConfigError(f"unknown key(s) in {path}: {', '.join(unknown)}")
    return validate(Config(**data))


def save(cfg: Config, path: Path) -> None:
    """Validate then write the configuration, atomically."""
    cfg = validate(cfg)
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(asdict(cfg), sort_keys=True, indent=2)
    handle, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=path.name + ".", suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def updated(cfg: Config, changes: dict) -> Config:
    """Apply a set of changes to a configuration and validate the result."""
    if not isinstance(changes, dict):
        raise ConfigError("changes must be a JSON object")
    unknown = sorted(set(changes) - set(KEYS))
    if unknown:
        raise ConfigError(f"unknown key(s): {', '.join(unknown)}")
    return validate(replace(cfg, **changes))
