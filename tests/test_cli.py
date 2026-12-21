"""Tests for the Squad for Splash command line interface."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import pytest

from squad import __version__, cli

REPO_ROOT = Path(__file__).resolve().parents[1]


def test_router_serve_requires_node():
    with pytest.raises(SystemExit) as excinfo:
        cli.build_parser().parse_args(["router", "serve"])
    assert excinfo.value.code == 2


def test_when_down_default_and_choices():
    args = cli.build_parser().parse_args(["router", "serve", "--node", "http://a:8000"])
    assert args.when_down == "error"
    args = cli.build_parser().parse_args(
        ["router", "serve", "--node", "http://a:8000", "--when-down", "wait"]
    )
    assert args.when_down == "wait"
    with pytest.raises(SystemExit) as excinfo:
        cli.build_parser().parse_args(
            ["router", "serve", "--node", "http://a:8000", "--when-down", "later"]
        )
    assert excinfo.value.code == 2


def test_version(capsys):
    with pytest.raises(SystemExit) as excinfo:
        cli.main(["--version"])
    assert excinfo.value.code == 0
    assert capsys.readouterr().out.strip() == f"squad {__version__}"


def test_no_subcommand_prints_help(capsys):
    assert cli.main([]) == 2
    assert "usage: squad" in capsys.readouterr().out


def test_router_serve(monkeypatch, capsys):
    seen: dict = {}
    monkeypatch.setattr(cli, "serve", lambda cfg: seen.update(cfg=cfg))
    rc = cli.main(["router", "serve", "--node", "http://a:8000", "--node", "http://b:8000"])
    assert rc == 0
    cfg = seen["cfg"]
    assert cfg.nodes == ["http://a:8000", "http://b:8000"]
    assert cfg.host == "0.0.0.0"
    assert cfg.port == 8800
    assert cfg.when_down == "error"
    assert (
        capsys.readouterr().out.strip()
        == "Squad for Splash router on http://0.0.0.0:8800 - 2 node(s), when-down=error"
    )


def test_no_private_network_references():
    proc = subprocess.run(
        ["grep", "-RnE", r"192\.168|\.lan\b", "squad"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert proc.returncode == 1, proc.stdout
