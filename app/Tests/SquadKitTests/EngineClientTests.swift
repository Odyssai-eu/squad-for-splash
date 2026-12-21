import Foundation
import Testing
import SquadKit

/// État d'un master, tel que le renvoie le moteur, pour les routes du faux serveur.
private var masterState: [String: Any] {
    [
    "version": "0.2.0",
    "role": "master",
    "cluster": "e2e",
    "port": 18801,
    "splash_port": 18811,
    "when_down": "error",
    "recipe": ["model": "org/model-a", "serve": [] as [String]] as [String: Any],
    "splash": [
        "phase": "ready", "pid": 70805, "model": "org/model-a", "recipe": "aa3b7601f5ce8ea1",
        "progress": NSNull(), "error": NSNull(), "origin": "/tmp/splash", "restarts": 0,
    ] as [String: Any],
    "install": ["phase": "idle", "version": NSNull(), "root": NSNull(), "error": NSNull()] as [String: Any],
    "pool": [
        "queue": 0, "sessions": 0,
        "nodes": [
            ["url": "http://127.0.0.1:18811", "ready": true, "slots": 1, "inflight": 0,
             "served": 0, "failed": 0, "model": "fake/model"] as [String: Any],
            ["url": "http://127.0.0.1:18812", "ready": false, "slots": 1, "inflight": 0,
             "served": 0, "failed": 0, "model": "fake/model"] as [String: Any],
        ],
    ] as [String: Any],
    "replicas": [
        ["name": "replica-e2e", "host": "127.0.0.1", "port": 18802, "status": "ok",
         "splash_phase": "ready", "model": "org/model-a", "recipe_ok": true,
         "url": "http://127.0.0.1:18812", "error": NSNull()] as [String: Any],
    ],
]
}

private var engineConfig: [String: Any] {
    [
    "role": "master", "cluster": "e2e",
    "recipe": ["model": "org/model-a", "serve": [] as [String]] as [String: Any],
    "when_down": "error", "port": 18801, "splash_port": 18811,
]
}

private func stateRoute(_ state: [String: Any]) -> ReplicaTestServer.Route {
    ReplicaTestServer.Route(status: 200, body: state)
}

@Suite("EngineClient contre un serveur local", .serialized)
struct EngineClientTests {
    @Test("state() décode la réponse")
    func stateDecodes() async throws {
        let server = try await ReplicaTestServer.start(routes: ["GET /admin/state": stateRoute(masterState)])
        defer { server.stop() }
        let state = try await EngineClient(baseURL: server.baseURL, timeout: 1).state()
        #expect(state.role == "master")
        #expect(state.cluster == "e2e")
        #expect(state.port == 18801)
        #expect(state.splash.phase == "ready")
        #expect(state.pool.nodes.count == 2)
        #expect(state.replicas.map(\.name) == ["replica-e2e"])
    }

    @Test("config() décode la réponse")
    func configDecodes() async throws {
        let server = try await ReplicaTestServer.start(routes: ["GET /admin/config": ReplicaTestServer.Route(status: 200, body: engineConfig)])
        defer { server.stop() }
        let config = try await EngineClient(baseURL: server.baseURL, timeout: 1).config()
        #expect(config.role == "master")
        #expect(config.recipe?.model == "org/model-a")
        #expect(config.splashPort == 18811)
    }

    @Test("setConfig envoie le sous-ensemble de clés et rend config et restart_needed")
    func setConfig() async throws {
        let server = try await ReplicaTestServer.start(routes: [
            "POST /admin/config": ReplicaTestServer.Route(
                status: 200,
                body: ["config": engineConfig, "restart_needed": true] as [String: Any]
            ),
        ])
        defer { server.stop() }
        let result = try await EngineClient(baseURL: server.baseURL, timeout: 1)
            .setConfig(["cluster": "e2e", "when_down": "wait"])
        #expect(result.restartNeeded)
        #expect(result.config.cluster == "e2e")
        #expect(result.config.whenDown == "error")
        let sent = try #require(server.requests().last(where: { $0.path == "/admin/config" }))
        #expect(sent.body["cluster"] as? String == "e2e")
        #expect(sent.body["when_down"] as? String == "wait")
        #expect(sent.body["role"] == nil)
    }

    @Test("installSplash envoie la version, ou null")
    func installSplash() async throws {
        let server = try await ReplicaTestServer.start(routes: [
            "POST /admin/splash/install": ReplicaTestServer.Route(
                status: 202,
                body: ["install": ["phase": "installing", "version": "1.9.0", "root": NSNull(), "error": NSNull()] as [String: Any]]
            ),
        ])
        defer { server.stop() }
        let client = EngineClient(baseURL: server.baseURL, timeout: 1)
        _ = try await client.installSplash(version: "1.9.0")
        _ = try await client.installSplash(version: nil)
        let bodies = server.requests().filter { $0.path == "/admin/splash/install" }.map(\.body)
        #expect(bodies.count == 2)
        #expect(bodies[0]["version"] as? String == "1.9.0")
        #expect(bodies[1]["version"] is NSNull)
    }

    @Test("startSplash et stopSplash postent sans corps")
    func splashCommands() async throws {
        let server = try await ReplicaTestServer.start(routes: [
            "POST /admin/splash/start": ReplicaTestServer.Route(
                status: 200,
                body: ["splash": ["phase": "starting", "pid": NSNull(), "model": NSNull(), "recipe": NSNull(),
                                 "progress": NSNull(), "error": NSNull(), "origin": NSNull(), "restarts": 0] as [String: Any]]
            ),
            "POST /admin/splash/stop": ReplicaTestServer.Route(
                status: 200,
                body: ["splash": ["phase": "stopped"] as [String: Any]]
            ),
        ])
        defer { server.stop() }
        let client = EngineClient(baseURL: server.baseURL, timeout: 1)
        let started = try JSONDecoder().decode([String: SplashState].self, from: try await client.startSplash())
        #expect(started["splash"]?.phase == "starting")
        let stopped = try JSONDecoder().decode([String: SplashState].self, from: try await client.stopSplash())
        #expect(stopped["splash"]?.phase == "stopped")
        #expect(server.requestLines().contains("POST /admin/splash/start"))
        #expect(server.requestLines().contains("POST /admin/splash/stop"))
    }

    @Test("409 busy : EngineClientError.http avec le statut et le message")
    func installBusy() async throws {
        let server = try await ReplicaTestServer.start(routes: [
            "POST /admin/splash/install": ReplicaTestServer.Route(
                status: 409,
                body: ["error": ["message": "busy", "type": "busy", "code": "busy"] as [String: Any]]
            ),
        ])
        defer { server.stop() }
        do {
            _ = try await EngineClient(baseURL: server.baseURL, timeout: 1).installSplash(version: nil)
            Issue.record("une erreur HTTP était attendue")
        } catch let error as EngineClientError {
            guard case .http(let status, let type, let message, let body) = error else {
                Issue.record("EngineClientError.http attendu")
                return
            }
            #expect(status == 409)
            #expect(type == "busy")
            #expect(message == "busy")
            #expect(String(decoding: body, as: UTF8.self).contains("busy"))
        }
    }

    @Test("400 no_recipe : message d'erreur du corps conservé")
    func noRecipe() async throws {
        let server = try await ReplicaTestServer.start(routes: [
            "POST /admin/splash/start": ReplicaTestServer.Route(
                status: 400,
                body: ["error": ["message": "no recipe", "type": "no_recipe", "code": "no_recipe"] as [String: Any]]
            ),
        ])
        defer { server.stop() }
        do {
            _ = try await EngineClient(baseURL: server.baseURL, timeout: 1).startSplash()
            Issue.record("une erreur HTTP était attendue")
        } catch let error as EngineClientError {
            guard case .http(let status, let type, let message, _) = error else {
                Issue.record("EngineClientError.http attendu")
                return
            }
            #expect(status == 400)
            #expect(type == "no_recipe")
            #expect(message == "no recipe")
        }
    }

    @Test("statut 404 : message d'erreur du corps conservé")
    func notFoundMessage() async throws {
        let server = try await ReplicaTestServer.start(routes: [:])
        defer { server.stop() }
        do {
            _ = try await EngineClient(baseURL: server.baseURL, timeout: 1).get("/admin/absent")
            Issue.record("une erreur HTTP était attendue")
        } catch let error as EngineClientError {
            guard case .http(let status, let type, let message, _) = error else {
                Issue.record("EngineClientError.http attendu")
                return
            }
            #expect(status == 404)
            #expect(type == "not_found")
            #expect(message == "not found")
        }
    }

    @Test("serveur absent : erreur de transport relancée")
    func absentServerIsTransportError() async throws {
        let client = EngineClient(baseURL: URL(string: "http://127.0.0.1:1")!, timeout: 1)
        await #expect(throws: URLError.self) {
            try await client.state()
        }
    }
}

@MainActor
@Suite("DashboardModel", .serialized)
struct DashboardModelTests {
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test("état rafraîchi en boucle, puis injoignable quand le serveur ne répond plus")
    func followsServerLifecycle() async throws {
        let server = try await ReplicaTestServer.start(routes: ["GET /admin/state": stateRoute(masterState)])
        defer { server.stop() }
        let model = DashboardModel(
            client: EngineClient(baseURL: server.baseURL, timeout: 1),
            host: "studio.local",
            stateInterval: 0.05
        )
        defer { model.stop() }

        model.start()
        #expect(await waitUntil { model.dashboard.health == .ready })
        #expect(model.dashboard.isMaster)
        #expect(model.dashboard.endpointText == "http://studio.local:18801/v1")

        try server.setRoutes([
            "GET /admin/state": ReplicaTestServer.Route(
                status: 500,
                body: ["error": ["message": "boom", "type": "internal"] as [String: Any]]
            ),
        ])
        #expect(await waitUntil { model.dashboard.health == .unreachable })
        #expect(model.dashboard.state == nil)
    }
}
