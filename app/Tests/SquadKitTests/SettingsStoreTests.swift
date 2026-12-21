import Foundation
import Testing
@testable import SquadKit

@MainActor
private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now >= deadline {
            return false
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// Lancement au démarrage factice : enregistre les demandes, peut lever, et rend un statut choisi.
private final class FakeLoginItem: LoginItem, @unchecked Sendable {
    var current: LoginItemStatus
    var requested: [Bool] = []
    var failure: Error?
    /// Statut rendu après un réglage réussi ; nil : celui qui correspond à la demande.
    var outcome: LoginItemStatus?

    init(_ current: LoginItemStatus) {
        self.current = current
    }

    func status() -> LoginItemStatus {
        current
    }

    func setEnabled(_ enabled: Bool) throws {
        requested.append(enabled)
        if let failure {
            throw failure
        }
        current = outcome ?? (enabled ? .enabled : .disabled)
    }
}

private struct Boom: LocalizedError {
    var errorDescription: String? {
        "Trousseau verrouillé"
    }
}

/// Compteur de redémarrages, partagé avec la fermeture (qui est `@Sendable`).
private final class RestartProbe: @unchecked Sendable {
    var count = 0
}

/// Configuration rendue par le faux serveur.
private func configBody(role: String = "master", cluster: String = "squad", whenDown: String = "error",
                       model: String? = nil) -> [String: Any] {
    var body: [String: Any] = [
        "role": role, "cluster": cluster, "when_down": whenDown, "port": 8800, "splash_port": 8810,
    ]
    if let model {
        body["recipe"] = ["model": model, "serve": ["--host", "0.0.0.0"]]
    } else {
        body["recipe"] = NSNull()
    }
    return body
}

/// Réponse de `POST /admin/config`.
private func configResultBody(whenDown: String = "error", restartNeeded: Bool = false) -> [String: Any] {
    ["config": configBody(whenDown: whenDown), "restart_needed": restartNeeded]
}

/// Routes de lecture d'un serveur joignable : configuration.
private func settingsRoutes(whenDown: String = "error") -> [String: ReplicaTestServer.Route] {
    ["GET /admin/config": .init(status: 200, body: configBody(whenDown: whenDown))]
}

private func failure(_ message: String, status: Int = 400) -> ReplicaTestServer.Route {
    .init(status: status, body: ["error": ["type": "invalid_request_error", "message": message]] as [String: Any])
}

/// Démarre le faux serveur, puis installe les routes par `setRoutes` (synchrone : pas de passage entre acteurs).
@MainActor
private func startServer(_ routes: [String: ReplicaTestServer.Route]) async throws -> ReplicaTestServer {
    let server = try await ReplicaTestServer.start(routes: [:])
    try server.setRoutes(routes)
    return server
}

@MainActor
private func makeStore(
    _ server: ReplicaTestServer?,
    loginItem: LoginItem = FakeLoginItem(.disabled),
    errorDuration: TimeInterval = 5,
    restart: @escaping @Sendable () async -> Void = {}
) -> SettingsStore {
    let url = server?.baseURL ?? URL(string: "http://127.0.0.1:1")!
    return SettingsStore(
        client: EngineClient(baseURL: url, timeout: 2),
        loginItem: loginItem,
        errorDuration: errorDuration,
        restart: restart
    )
}

@MainActor
@Suite("Réglages contre un faux serveur", .serialized)
struct SettingsStoreTests {
    @Test("refresh remplit when_down et le statut du lancement au démarrage")
    func refreshFillsEverything() async throws {
        let server = try await startServer(settingsRoutes(whenDown: "wait"))
        defer { server.stop() }
        let store = makeStore(server, loginItem: FakeLoginItem(.enabled))

        await store.refresh()

        #expect(store.whenDown == "wait")
        #expect(store.launchAtLogin == .enabled)
        #expect(!store.isUnreachable)
    }

    @Test("serveur absent : isUnreachable, valeurs inchangées")
    func unreachable() async {
        let store = makeStore(nil)

        await store.refresh()

        #expect(store.isUnreachable)
        #expect(store.whenDown == "error")
        #expect(store.lastError == nil)
    }

    @Test("setLaunchAtLogin(true) appelle setEnabled et reflète le statut rendu")
    func launchAtLoginEnables() async throws {
        let item = FakeLoginItem(.disabled)
        let store = makeStore(nil, loginItem: item)

        store.setLaunchAtLogin(true)

        #expect(item.requested == [true])
        #expect(store.launchAtLogin == .enabled)
        #expect(store.lastError == nil)
    }

    @Test("erreur du lancement au démarrage : lastError, statut système inchangé")
    func launchAtLoginFailure() async throws {
        let item = FakeLoginItem(.disabled)
        item.failure = LoginItemError.outsideApp
        let store = makeStore(nil, loginItem: item)

        store.setLaunchAtLogin(true)

        #expect(store.launchAtLogin == .disabled)
        #expect(store.lastError == "Disponible seulement dans l'app installée")
    }

    @Test("requiresApproval rendu après la demande est conservé tel quel")
    func requiresApprovalKept() async throws {
        let item = FakeLoginItem(.disabled)
        item.outcome = .requiresApproval
        let store = makeStore(nil, loginItem: item)

        store.setLaunchAtLogin(true)

        #expect(store.launchAtLogin == .requiresApproval)
    }

    @Test("setWhenDown envoie le corps exact et reflète la réponse")
    func whenDownSendsAndReflects() async throws {
        let server = try await startServer(settingsRoutes().merging([
            "POST /admin/config": .init(status: 200, body: configResultBody(whenDown: "wait")),
        ]) { _, new in new })
        defer { server.stop() }
        let store = makeStore(server)
        await store.refresh()
        #expect(store.whenDown == "error")

        await store.setWhenDown("wait")

        let last = try #require(server.requests().last)
        #expect(last.line == "POST /admin/config")
        #expect(last.body["when_down"] as? String == "wait")
        #expect(last.body.keys.sorted() == ["when_down"])
        #expect(store.whenDown == "wait")
        #expect(store.lastError == nil)
    }

    @Test("setWhenDown sans redémarrage : la fermeture n'est pas appelée")
    func whenDownWithoutRestart() async throws {
        let probe = RestartProbe()
        let server = try await startServer(settingsRoutes().merging([
            "POST /admin/config": .init(status: 200, body: configResultBody(whenDown: "wait")),
        ]) { _, new in new })
        defer { server.stop() }
        let store = makeStore(server, restart: { probe.count += 1 })

        await store.setWhenDown("wait")

        #expect(probe.count == 0)
    }

    @Test("setWhenDown avec restart_needed : le moteur est redémarré une fois")
    func whenDownRestarts() async throws {
        let probe = RestartProbe()
        let server = try await startServer(settingsRoutes().merging([
            "POST /admin/config": .init(status: 200, body: configResultBody(whenDown: "wait", restartNeeded: true)),
        ]) { _, new in new })
        defer { server.stop() }
        let store = makeStore(server, restart: { probe.count += 1 })

        await store.setWhenDown("wait")

        #expect(probe.count == 1)
        #expect(store.whenDown == "wait")
        #expect(store.lastError == nil)
    }

    @Test("setWhenDown refusé : lastError, valeur inchangée, pas de redémarrage")
    func whenDownRefused() async throws {
        let probe = RestartProbe()
        let server = try await startServer(settingsRoutes().merging([
            "POST /admin/config": failure("when_down : « error » ou « wait »"),
        ]) { _, new in new })
        defer { server.stop() }
        let store = makeStore(server, restart: { probe.count += 1 })
        await store.refresh()

        await store.setWhenDown("wait")

        #expect(store.lastError == "when_down : « error » ou « wait »")
        #expect(store.whenDown == "error")
        #expect(probe.count == 0)
    }

    @Test("lastError s'efface après le délai")
    func errorClears() async throws {
        let server = try await startServer(settingsRoutes().merging([
            "POST /admin/config": failure("refusé"),
        ]) { _, new in new })
        defer { server.stop() }
        let store = makeStore(server, errorDuration: 0.1)

        await store.setWhenDown("wait")
        #expect(store.lastError == "refusé")

        #expect(await waitUntil { store.lastError == nil })
    }

    @Test("erreur de la fermeture de lancement : message local")
    func localErrorMessage() async throws {
        let item = FakeLoginItem(.disabled)
        item.failure = Boom()
        let store = makeStore(nil, loginItem: item)

        store.setLaunchAtLogin(true)

        #expect(store.lastError == "Trousseau verrouillé")
    }
}

/// Réponses du moteur, copiées telles quelles : le décodage tolérant ne doit jamais échouer sur une forme inconnue.
@Suite("Réglages : décodage des réponses réelles du moteur")
struct SettingsResponseTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test("GET /admin/config : configuration d'origine, sans recette")
    func configAtStart() throws {
        let config = try decode(EngineConfig.self, """
        {"role": "master", "cluster": "squad", "recipe": null, "when_down": "error",
         "port": 8800, "splash_port": 8810}
        """)
        #expect(config == EngineConfig(role: "master", cluster: "squad", recipe: nil, whenDown: "error",
                                       port: 8800, splashPort: 8810))
    }

    @Test("GET /admin/config : recette présente")
    func configWithRecipe() throws {
        let config = try decode(EngineConfig.self, """
        {"role": "replica", "cluster": "studio", "recipe": {"model": "Qwen3-8B", "serve": ["--port", "8810"]},
         "when_down": "wait", "port": 8800, "splash_port": 8810}
        """)
        #expect(config.recipe == Recipe(model: "Qwen3-8B", serve: ["--port", "8810"]))
        #expect(config.whenDown == "wait")
    }

    @Test("POST /admin/config : restart_needed absent vaut faux")
    func configResultWithoutFlag() throws {
        let result = try decode(ConfigResult.self,
                                #"{"config": {"role": "master", "cluster": "", "when_down": "error"}}"#)
        #expect(!result.restartNeeded)
        #expect(result.config.role == "master")
    }

    @Test("POST /admin/config : restart_needed vrai")
    func configResultWithFlag() throws {
        let result = try decode(ConfigResult.self,
                                #"{"config": {"role": "replica"}, "restart_needed": true}"#)
        #expect(result.restartNeeded)
    }

    @Test("GET /admin/state : recette absente vaut nil, blocs par défaut")
    func stateWithoutRecipe() throws {
        let state = try decode(ServerState.self, """
        {"version": "0.1.0", "role": "master", "cluster": "squad", "port": 8800, "splash_port": 8810,
         "when_down": "error", "splash": {"phase": "ready", "pid": 4242, "model": "Qwen3-8B"},
         "install": {"phase": "done", "version": "0.4.1"}, "pool": {"queue": 0, "sessions": 1, "nodes": []},
         "replicas": []}
        """)
        #expect(state.recipe == nil)
        #expect(state.splash.phase == "ready")
        #expect(state.pool.nodes.isEmpty)
        #expect(state.replicas.isEmpty)
    }
}
