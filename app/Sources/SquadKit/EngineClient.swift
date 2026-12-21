import Foundation
import Observation

/// Erreur HTTP du serveur. `type` et `message` viennent de `error` dans le corps JSON, s'ils sont lisibles ;
/// `body` est le corps brut, pour les champs propres à chaque erreur (`code`, `install`, `splash`…).
public enum EngineClientError: Error, Sendable, Equatable {
    case http(status: Int, type: String?, message: String?, body: Data)
}

/// Client HTTP du serveur local. `baseURL` est l'origine (`http://127.0.0.1:8800`).
public struct EngineClient: Sendable {
    public let baseURL: URL
    private let session: URLSession
    private let timeout: TimeInterval

    public init(baseURL: URL, session: URLSession = .shared, timeout: TimeInterval = 2) {
        self.baseURL = baseURL
        self.session = session
        self.timeout = timeout
    }

    public func state() async throws -> ServerState {
        let data = try await get("/admin/state")
        return try JSONDecoder().decode(ServerState.self, from: data)
    }

    public func config() async throws -> EngineConfig {
        let data = try await get("/admin/config")
        return try JSONDecoder().decode(EngineConfig.self, from: data)
    }

    /// `POST /admin/config` avec un sous-ensemble des clés de la configuration.
    public func setConfig(_ changes: [String: any Sendable]) async throws -> ConfigResult {
        let body = changes.reduce(into: [String: Any]()) { $0[$1.key] = $1.value }
        let data = try await post("/admin/config", body: body)
        return try JSONDecoder().decode(ConfigResult.self, from: data)
    }

    /// `POST /admin/splash/install` ; `version` nil installe la dernière version. Répond 202, ou 409 « busy ».
    public func installSplash(version: String?) async throws -> Data {
        let body: [String: Any] = ["version": version.map { $0 as Any } ?? NSNull()]
        return try await post("/admin/splash/install", body: body)
    }

    /// `POST /admin/splash/start` ; 400 « no_recipe » sans recette configurée.
    public func startSplash() async throws -> Data {
        try await post("/admin/splash/start")
    }

    /// `POST /admin/splash/stop`.
    public func stopSplash() async throws -> Data {
        try await post("/admin/splash/stop")
    }

    public func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        var request = URLRequest(url: try url(path, query: query))
        request.timeoutInterval = timeout
        return try await perform(request)
    }

    public func post(_ path: String, body: [String: Any]? = nil) async throws -> Data {
        var request = URLRequest(url: try url(path, query: []))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return try await perform(request)
    }

    /// `POST` d'un corps JSON déjà sérialisé : `Data` traverse les tâches, un `[String: Any]` non.
    public func post(_ path: String, json: Data) async throws -> Data {
        var request = URLRequest(url: try url(path, query: []))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json
        return try await perform(request)
    }

    private func url(_ path: String, query: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        return url
    }

    /// Erreurs de transport relancées telles quelles ; statut hors 2xx -> `EngineClientError.http`.
    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let inner = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
            throw EngineClientError.http(status: status, type: inner?.type, message: inner?.message, body: data)
        }
        return data
    }

    private struct ErrorBody: Decodable {
        struct Inner: Decodable {
            let type: String?
            let message: String?
        }
        let error: Inner?
    }
}

/// Alimente le tableau de bord : état toutes les `stateInterval` secondes. Une erreur ne stoppe jamais la boucle.
@MainActor
@Observable
public final class DashboardModel {
    public private(set) var dashboard: Dashboard

    @ObservationIgnored private let client: EngineClient
    @ObservationIgnored private let stateInterval: TimeInterval
    @ObservationIgnored private var stateTask: Task<Void, Never>?

    public init(client: EngineClient, host: String = "127.0.0.1", stateInterval: TimeInterval = 1) {
        self.client = client
        self.host = host
        self.stateInterval = stateInterval
        self.dashboard = Dashboard(state: nil, host: host)
    }

    @ObservationIgnored private let host: String

    public func start() {
        guard stateTask == nil else {
            return
        }
        let interval = stateInterval
        stateTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let model = self else {
                    return
                }
                await model.refreshState()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    public func stop() {
        stateTask?.cancel()
        stateTask = nil
    }

    /// Relit l'état tout de suite, sans attendre la prochaine tranche (après une commande réussie).
    public func refreshNow() async {
        await refreshState()
    }

    private func refreshState() async {
        do {
            let state = try await client.state()
            guard !Task.isCancelled else {
                return
            }
            dashboard = Dashboard(state: state, host: host)
        } catch {
            guard !Task.isCancelled else {
                return
            }
            dashboard = Dashboard(state: nil, host: host)
        }
    }
}
