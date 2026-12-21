"""A burst of clients reaches the queue: no connection is lost before it is accepted."""

import socket

from squad.router import RouterConfig, make_server


def test_a_burst_of_connections_waits_to_be_accepted():
    # Nothing accepts here: every connection has to fit in the listen backlog.
    server, _pool, _poll = make_server(RouterConfig(nodes=["http://127.0.0.1:1"], host="127.0.0.1", port=0))
    clients = []
    try:
        for _ in range(100):
            clients.append(socket.create_connection(server.server_address, timeout=0.5))
    finally:
        for client in clients:
            client.close()
        server.server_close()
    assert len(clients) == 100


def test_the_engine_uses_the_same_server(tmp_path):
    from squad.config import Config
    from squad.engine import Engine
    from squad.router import Server
    from squad.splash import SplashProcess

    cfg = Config(port=18899, splash_port=18898)
    engine = Engine(cfg, tmp_path / "config.json", SplashProcess(lambda: None, port=18898), tmp_path, host="127.0.0.1")
    try:
        assert isinstance(engine.server, Server)
        assert engine.server.request_queue_size == 128
    finally:
        engine.server.server_close()
