"""Tests for squad.config."""

from __future__ import annotations

import json
from dataclasses import replace
from pathlib import Path

import pytest

from squad import config
from squad.config import Config, ConfigError


def test_default_path() -> None:
    assert config.default_path(Path("/tmp/home")) == Path(
        "/tmp/home/Library/Application Support/Squad for Splash/config.json")


def test_missing_file_gives_the_defaults(tmp_path: Path) -> None:
    assert config.load(tmp_path / "config.json") == Config()


def test_save_then_load_round_trip(tmp_path: Path) -> None:
    path = tmp_path / "deep" / "config.json"
    cfg = Config(role="replica", cluster="studio-1",
                recipe={"model": "llama3-8b", "serve": ["--ctx", "4096"]},
                when_down="wait", port=9000, splash_port=9001)
    config.save(cfg, path)
    text = path.read_text(encoding="utf-8")
    data = json.loads(text)
    assert list(data) == sorted(data)  # sorted keys
    assert data["role"] == "replica"
    assert data["cluster"] == "studio-1"
    assert data["when_down"] == "wait"
    assert data["port"] == 9000
    assert data["splash_port"] == 9001
    assert data["recipe"] == {"model": "llama3-8b", "serve": ["--ctx", "4096"]}
    assert text == json.dumps(data, sort_keys=True, indent=2)
    loaded = config.load(path)
    assert loaded == cfg
    assert loaded.recipe == cfg.recipe


def test_save_normalizes_the_recipe(tmp_path: Path) -> None:
    path = tmp_path / "config.json"
    config.save(Config(recipe={"model": "m", "serve": ["--ctx", "2048"]}), path)
    assert config.load(path).recipe == {"model": "m", "serve": ["--ctx", "2048"]}


@pytest.mark.parametrize("changes, fragment", [
    ({"role": "worker"}, "role"),
    ({"cluster": ""}, "cluster"),
    ({"cluster": "bad name"}, "cluster"),
    ({"recipe": {"model": "llama3-8b", "serve": ["--port", "9000"]}}, "recipe"),
    ({"recipe": "llama3-8b"}, "recipe"),
    ({"when_down": "drop"}, "when_down"),
    ({"port": 8000}, "differ"),
    ({"port": 0}, "port"),
    ({"splash_port": 70000}, "splash_port"),
])
def test_validate_refuses_bad_values(changes: dict, fragment: str) -> None:
    with pytest.raises(ConfigError) as excinfo:
        config.validate(replace(Config(), **changes))
    assert fragment in str(excinfo.value)


def test_unknown_keys_are_refused(tmp_path: Path) -> None:
    path = tmp_path / "config.json"
    path.write_text('{"role": "master", "nodes": ["http://x"]}', encoding="utf-8")
    with pytest.raises(ConfigError):
        config.load(path)
    with pytest.raises(ConfigError):
        config.updated(Config(), {"nodes": []})


def test_unreadable_json_is_refused(tmp_path: Path) -> None:
    path = tmp_path / "config.json"
    path.write_text("{oops", encoding="utf-8")
    with pytest.raises(ConfigError):
        config.load(path)


def test_updated_returns_a_validated_config() -> None:
    cfg = config.updated(Config(), {"role": "replica", "cluster": "studio"})
    assert cfg == Config(role="replica", cluster="studio")
    with pytest.raises(ConfigError):
        config.updated(Config(), {"port": 8000})


def test_save_is_atomic_and_leaves_no_temp_file(tmp_path: Path) -> None:
    path = tmp_path / "config.json"
    config.save(Config(), path)
    config.save(Config(role="replica"), path)
    assert [p.name for p in tmp_path.iterdir()] == ["config.json"]
    assert config.load(path).role == "replica"
