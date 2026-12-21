"""Command line of Squad for Splash.

The product is the menu bar app, which runs the engine itself. This command line only serves development
and headless use: `squad router serve` runs the router in the foreground (from Terminal, which macOS lets
reach the local network).
"""

from __future__ import annotations

import argparse
import sys

from . import __version__
from .router import RouterConfig, serve


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="squad", description="Several Splash Macs as one OpenAI server.")
    parser.add_argument("--version", action="version", version=f"squad {__version__}")
    commands = parser.add_subparsers(dest="command")
    router = commands.add_parser("router", help="the router")
    router_commands = router.add_subparsers(dest="router_command")
    router_serve = router_commands.add_parser("serve", help="run the router in the foreground")
    router_serve.add_argument("--node", dest="nodes", action="append", required=True, metavar="URL",
                              help="a Splash node, e.g. http://192.0.2.10:8000 (repeatable)")
    router_serve.add_argument("--host", default="0.0.0.0")
    router_serve.add_argument("--port", type=int, default=8800)
    router_serve.add_argument("--when-down", choices=("error", "wait"), default="error",
                              help="no node ready: answer 503 at once (error) or keep the request queued (wait)")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    if args.command == "router" and args.router_command == "serve":
        cfg = RouterConfig(nodes=list(args.nodes), host=args.host, port=args.port, when_down=args.when_down)
        print(f"Squad for Splash router on http://{cfg.host}:{cfg.port} - {len(cfg.nodes)} node(s), "
              f"when-down={cfg.when_down}", flush=True)
        serve(cfg)
        return 0
    parser.print_help()
    return 2


if __name__ == "__main__":
    sys.exit(main())
