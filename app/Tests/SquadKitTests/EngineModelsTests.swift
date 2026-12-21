import Foundation
import Testing
import SquadKit

/// Réponse réelle de GET /admin/state d'un master avec un replica, copiée telle quelle.
private let masterStateJSON = #"""
{
    "version": "0.2.0",
    "role": "master",
    "cluster": "e2e",
    "port": 18801,
    "splash_port": 18811,
    "when_down": "error",
    "recipe": {
        "model": "org/model-a",
        "serve": []
    },
    "splash": {
        "phase": "ready",
        "pid": 70805,
        "model": "org/model-a",
        "recipe": "aa3b7601f5ce8ea1",
        "progress": null,
        "error": null,
        "origin": "/private/tmp/claude-503/s/699769765361/scratchpad/e2e/splash",
        "restarts": 0
    },
    "install": {
        "phase": "idle",
        "version": null,
        "root": null,
        "error": null
    },
    "pool": {
        "queue": 0,
        "sessions": 0,
        "nodes": [
            {
                "url": "http://127.0.0.1:18811",
                "ready": true,
                "slots": 1,
                "inflight": 0,
                "served": 0,
                "failed": 0,
                "model": "fake/model"
            },
            {
                "url": "http://127.0.0.1:18812",
                "ready": true,
                "slots": 1,
                "inflight": 0,
                "served": 0,
                "failed": 0,
                "model": "fake/model"
            }
        ]
    },
    "replicas": [
        {
            "name": "replica-e2e",
            "host": "127.0.0.1",
            "port": 18802,
            "status": "ok",
            "splash_phase": "ready",
            "model": "org/model-a",
            "recipe_ok": true,
            "url": "http://127.0.0.1:18812",
            "error": null
        }
    ]
}
"""#

/// Réponse réelle de GET /admin/state d'un replica, copiée telle quelle.
private let replicaStateJSON = #"""
{
    "version": "0.2.0",
    "role": "replica",
    "cluster": "e2e",
    "port": 18802,
    "splash_port": 18812,
    "when_down": "error",
    "recipe": {
        "model": "org/model-a",
        "serve": []
    },
    "splash": {
        "phase": "ready",
        "pid": 70806,
        "model": "org/model-a",
        "recipe": "aa3b7601f5ce8ea1",
        "progress": null,
        "error": null,
        "origin": "/private/tmp/claude-503/s/699769765361/scratchpad/e2e/splash",
        "restarts": 0
    },
    "install": {
        "phase": "idle",
        "version": null,
        "root": null,
        "error": null
    },
    "pool": {
        "queue": 0,
        "sessions": 0,
        "nodes": [
            {
                "url": "http://127.0.0.1:18812",
                "ready": true,
                "slots": 1,
                "inflight": 0,
                "served": 0,
                "failed": 0,
                "model": "fake/model"
            }
        ]
    },
    "replicas": []
}
"""#

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
}

@Suite("Décodage de ServerState")
struct ServerStateDecodingTests {
    @Test("capture réelle d'un master")
    func masterCapture() throws {
        let state = try decode(ServerState.self, masterStateJSON)
        #expect(state.version == "0.2.0")
        #expect(state.role == "master")
        #expect(state.cluster == "e2e")
        #expect(state.port == 18801)
        #expect(state.splashPort == 18811)
        #expect(state.whenDown == "error")
        #expect(state.recipe == Recipe(model: "org/model-a", serve: []))
        #expect(state.splash.phase == "ready")
        #expect(state.splash.pid == 70805)
        #expect(state.splash.model == "org/model-a")
        #expect(state.splash.recipe == "aa3b7601f5ce8ea1")
        #expect(state.splash.progress == nil)
        #expect(state.splash.error == nil)
        #expect(state.splash.origin == "/private/tmp/claude-503/s/699769765361/scratchpad/e2e/splash")
        #expect(state.splash.restarts == 0)
        #expect(state.install.phase == "idle")
        #expect(state.install.version == nil)
        #expect(state.install.root == nil)
        #expect(state.install.error == nil)
        #expect(state.pool.queue == 0)
        #expect(state.pool.sessions == 0)
        #expect(state.pool.nodes.count == 2)
        #expect(state.pool.nodes[0].url == "http://127.0.0.1:18811")
        #expect(state.pool.nodes[0].ready)
        #expect(state.pool.nodes[0].slots == 1)
        #expect(state.pool.nodes[1].model == "fake/model")
        #expect(state.replicas.count == 1)
        #expect(state.replicas[0] == ReplicaInfo(
            name: "replica-e2e", host: "127.0.0.1", port: 18802, status: "ok",
            splashPhase: "ready", model: "org/model-a", recipeOk: true,
            url: "http://127.0.0.1:18812", error: nil
        ))
        #expect(state.replicas[0].id == "replica-e2e")
    }

    @Test("capture réelle d'un replica")
    func replicaCapture() throws {
        let state = try decode(ServerState.self, replicaStateJSON)
        #expect(state.role == "replica")
        #expect(state.port == 18802)
        #expect(state.splashPort == 18812)
        #expect(state.splash.pid == 70806)
        #expect(state.pool.nodes.count == 1)
        #expect(state.pool.nodes[0].url == "http://127.0.0.1:18812")
        #expect(state.replicas.isEmpty)
    }

    @Test("null et champs absents : valeurs par défaut, champs inconnus ignorés")
    func nullsAndMissing() throws {
        let json = #"""
        {"version": "0.2.0", "role": null, "cluster": null, "port": null, "splash_port": null,
         "when_down": null, "recipe": null, "splash": null, "install": null, "pool": null,
         "replicas": null, "futur": {"x": [1, 2]}, "nouveau": true}
        """#
        let state = try decode(ServerState.self, json)
        #expect(state.version == "0.2.0")
        #expect(state.role == "")
        #expect(state.cluster == "")
        #expect(state.port == 0)
        #expect(state.splashPort == 0)
        #expect(state.whenDown == "error")
        #expect(state.recipe == nil)
        #expect(state.splash == .stopped)
        #expect(state.install == .idle)
        #expect(state.pool == PoolState())
        #expect(state.replicas.isEmpty)
    }

    @Test("bloc d'une forme inconnue : valeur par défaut, pas une erreur")
    func malformedBlocks() throws {
        let state = try decode(ServerState.self, #"{"splash": 7, "install": "x", "pool": [1], "replicas": "y"}"#)
        #expect(state.splash == .stopped)
        #expect(state.install == .idle)
        #expect(state.pool == PoolState())
        #expect(state.replicas.isEmpty)
    }

    @Test("valeurs inconnues de phase, de rôle et de status conservées sans échec")
    func unknownValues() throws {
        let state = try decode(ServerState.self, #"{"role": "witness", "splash": {"phase": "warming"}, "replicas": [{"name": "r", "status": "weird"}]}"#)
        #expect(state.role == "witness")
        #expect(state.splash.phase == "warming")
        #expect(state.replicas[0].status == "weird")
        #expect(state.replicas[0].recipeOk == false)
    }

    @Test("téléchargement en cours : avancement lu sous ses clés snake_case")
    func downloading() throws {
        let json = #"{"splash": {"phase": "downloading", "progress": {"repo": "org/m", "done_gb": 1.5, "total_gb": 4.2, "percent": 35.7}}}"#
        let state = try decode(ServerState.self, json)
        #expect(state.splash.progress == SplashProgress(repo: "org/m", doneGB: 1.5, totalGB: 4.2, percent: 35.7))
    }

    @Test("recette avec des cibles de service")
    func recipeServe() throws {
        let state = try decode(ServerState.self, #"{"recipe": {"model": "org/m", "serve": ["a", "b"]}}"#)
        #expect(state.recipe == Recipe(model: "org/m", serve: ["a", "b"]))
    }
}

@Suite("Décodage de EngineConfig et ConfigResult")
struct ConfigDecodingTests {
    @Test("GET /admin/config")
    func config() throws {
        let json = #"""
        {"role": "master", "cluster": "e2e", "recipe": {"model": "org/model-a", "serve": []},
         "when_down": "wait", "port": 18801, "splash_port": 18811}
        """#
        let config = try decode(EngineConfig.self, json)
        #expect(config == EngineConfig(
            role: "master", cluster: "e2e", recipe: Recipe(model: "org/model-a"),
            whenDown: "wait", port: 18801, splashPort: 18811
        ))
    }

    @Test("config sans recette")
    func configWithoutRecipe() throws {
        let config = try decode(EngineConfig.self, #"{"role": "replica", "recipe": null}"#)
        #expect(config.recipe == nil)
        #expect(config.whenDown == "error")
        #expect(config.port == 0)
    }

    @Test("POST /admin/config : config et restart_needed")
    func configResult() throws {
        let json = #"{"config": {"role": "master", "cluster": "e2e", "port": 8800, "splash_port": 8810}, "restart_needed": true}"#
        let result = try decode(ConfigResult.self, json)
        #expect(result.restartNeeded)
        #expect(result.config.port == 8800)
        #expect(result.config.splashPort == 8810)
    }

    @Test("restart_needed absent vaut false")
    func configResultWithoutFlag() throws {
        let result = try decode(ConfigResult.self, #"{"config": {"role": "replica"}}"#)
        #expect(result.restartNeeded == false)
    }
}
