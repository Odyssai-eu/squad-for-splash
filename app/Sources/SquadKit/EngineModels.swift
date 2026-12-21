import Foundation

/// Recette du moteur : le modèle servi et les cibles où il est servi.
public struct Recipe: Decodable, Sendable, Equatable {
    public var model: String
    public var serve: [String]

    public init(model: String = "", serve: [String] = []) {
        self.model = model
        self.serve = serve
    }

    private enum CodingKeys: String, CodingKey {
        case model, serve
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
        serve = try container.decodeIfPresent([String].self, forKey: .serve) ?? []
    }
}

/// Avancement d'un téléchargement de modèle par Splash.
public struct SplashProgress: Decodable, Sendable, Equatable {
    public var repo: String
    public var doneGB: Double
    public var totalGB: Double
    public var percent: Double

    public init(repo: String = "", doneGB: Double = 0, totalGB: Double = 0, percent: Double = 0) {
        self.repo = repo
        self.doneGB = doneGB
        self.totalGB = totalGB
        self.percent = percent
    }

    private enum CodingKeys: String, CodingKey {
        case repo, percent
        case doneGB = "done_gb"
        case totalGB = "total_gb"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        repo = try container.decodeIfPresent(String.self, forKey: .repo) ?? ""
        doneGB = try container.decodeIfPresent(Double.self, forKey: .doneGB) ?? 0
        totalGB = try container.decodeIfPresent(Double.self, forKey: .totalGB) ?? 0
        percent = try container.decodeIfPresent(Double.self, forKey: .percent) ?? 0
    }
}

/// État de Splash sur ce Mac : `splash` de `GET /admin/state`.
public struct SplashState: Decodable, Sendable, Equatable {
    /// `absent`, `stopped`, `starting`, `downloading`, `ready` ou `error`.
    public var phase: String
    public var pid: Int?
    public var model: String?
    public var recipe: String?
    public var progress: SplashProgress?
    public var error: String?
    public var origin: String?
    /// Nombre de redémarrages automatiques de Splash.
    public var restarts: Int

    public static let stopped = SplashState(phase: "stopped")
    public static let absent = SplashState(phase: "absent")

    public init(phase: String = "absent", pid: Int? = nil, model: String? = nil, recipe: String? = nil,
                progress: SplashProgress? = nil, error: String? = nil, origin: String? = nil, restarts: Int = 0) {
        self.phase = phase
        self.pid = pid
        self.model = model
        self.recipe = recipe
        self.progress = progress
        self.error = error
        self.origin = origin
        self.restarts = restarts
    }

    private enum CodingKeys: String, CodingKey {
        case phase, pid, model, recipe, progress, error, origin, restarts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decodeIfPresent(String.self, forKey: .phase) ?? "absent"
        pid = try container.decodeIfPresent(Int.self, forKey: .pid)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        recipe = try container.decodeIfPresent(String.self, forKey: .recipe)
        progress = try container.decodeIfPresent(SplashProgress.self, forKey: .progress)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        origin = try container.decodeIfPresent(String.self, forKey: .origin)
        restarts = try container.decodeIfPresent(Int.self, forKey: .restarts) ?? 0
    }
}

/// État de l'installation de Splash : `install` de `GET /admin/state`.
public struct InstallState: Decodable, Sendable, Equatable {
    /// `idle`, `installing`, `done` ou `error`.
    public var phase: String
    public var version: String?
    public var root: String?
    public var error: String?

    public static let idle = InstallState(phase: "idle")

    public init(phase: String = "idle", version: String? = nil, root: String? = nil, error: String? = nil) {
        self.phase = phase
        self.version = version
        self.root = root
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case phase, version, root, error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decodeIfPresent(String.self, forKey: .phase) ?? "idle"
        version = try container.decodeIfPresent(String.self, forKey: .version)
        root = try container.decodeIfPresent(String.self, forKey: .root)
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }
}

/// Un nœud Splash auquel le master route les requêtes OpenAI.
public struct PoolNode: Decodable, Sendable, Equatable {
    public var url: String
    public var ready: Bool
    public var slots: Int
    public var inflight: Int
    public var served: Int
    public var failed: Int
    public var model: String?

    public init(url: String = "", ready: Bool = false, slots: Int = 0, inflight: Int = 0,
                served: Int = 0, failed: Int = 0, model: String? = nil) {
        self.url = url
        self.ready = ready
        self.slots = slots
        self.inflight = inflight
        self.served = served
        self.failed = failed
        self.model = model
    }

    private enum CodingKeys: String, CodingKey {
        case url, ready, slots, inflight, served, failed, model
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        ready = try container.decodeIfPresent(Bool.self, forKey: .ready) ?? false
        slots = try container.decodeIfPresent(Int.self, forKey: .slots) ?? 0
        inflight = try container.decodeIfPresent(Int.self, forKey: .inflight) ?? 0
        served = try container.decodeIfPresent(Int.self, forKey: .served) ?? 0
        failed = try container.decodeIfPresent(Int.self, forKey: .failed) ?? 0
        model = try container.decodeIfPresent(String.self, forKey: .model)
    }
}

/// File d'attente et nœuds du pool : `pool` de `GET /admin/state`.
public struct PoolState: Decodable, Sendable, Equatable {
    public var queue: Int
    public var sessions: Int
    public var nodes: [PoolNode]

    public init(queue: Int = 0, sessions: Int = 0, nodes: [PoolNode] = []) {
        self.queue = queue
        self.sessions = sessions
        self.nodes = nodes
    }

    private enum CodingKeys: String, CodingKey {
        case queue, sessions, nodes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        queue = try container.decodeIfPresent(Int.self, forKey: .queue) ?? 0
        sessions = try container.decodeIfPresent(Int.self, forKey: .sessions) ?? 0
        nodes = try container.decodeIfPresent([PoolNode].self, forKey: .nodes) ?? []
    }
}

/// Un replica de la grappe, tel que le master le décrit dans `replicas`.
public struct ReplicaInfo: Decodable, Sendable, Equatable, Identifiable {
    public var name: String
    public var host: String
    public var port: Int
    /// `ok` ou `unreachable`.
    public var status: String
    public var splashPhase: String?
    public var model: String?
    public var recipeOk: Bool
    public var url: String?
    public var error: String?

    public var id: String { name }

    public init(name: String = "", host: String = "", port: Int = 0, status: String = "ok",
                splashPhase: String? = nil, model: String? = nil, recipeOk: Bool = false,
                url: String? = nil, error: String? = nil) {
        self.name = name
        self.host = host
        self.port = port
        self.status = status
        self.splashPhase = splashPhase
        self.model = model
        self.recipeOk = recipeOk
        self.url = url
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case name, host, port, status, model, url, error
        case splashPhase = "splash_phase"
        case recipeOk = "recipe_ok"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 0
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "ok"
        splashPhase = try container.decodeIfPresent(String.self, forKey: .splashPhase)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        recipeOk = try container.decodeIfPresent(Bool.self, forKey: .recipeOk) ?? false
        url = try container.decodeIfPresent(String.self, forKey: .url)
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }
}

/// Réponse de `GET /admin/state`. Décodage tolérant : un champ absent ou null prend une valeur par défaut,
/// un champ inconnu est ignoré, et un bloc d'une forme inconnue vaut sa valeur par défaut au lieu de faire
/// échouer tout l'état. Les valeurs de `role`, `phase` et `status` restent des chaînes : une valeur inconnue
/// du serveur ne fait jamais échouer le décodage.
public struct ServerState: Decodable, Sendable, Equatable {
    public var version: String
    /// `master` ou `replica`.
    public var role: String
    public var cluster: String
    public var port: Int
    public var splashPort: Int
    /// `error` ou `wait`.
    public var whenDown: String
    public var recipe: Recipe?
    public var splash: SplashState
    public var install: InstallState
    public var pool: PoolState
    public var replicas: [ReplicaInfo]

    public init(version: String = "", role: String = "", cluster: String = "", port: Int = 0,
                splashPort: Int = 0, whenDown: String = "error", recipe: Recipe? = nil,
                splash: SplashState = .stopped, install: InstallState = .idle,
                pool: PoolState = PoolState(), replicas: [ReplicaInfo] = []) {
        self.version = version
        self.role = role
        self.cluster = cluster
        self.port = port
        self.splashPort = splashPort
        self.whenDown = whenDown
        self.recipe = recipe
        self.splash = splash
        self.install = install
        self.pool = pool
        self.replicas = replicas
    }

    private enum CodingKeys: String, CodingKey {
        case version, role, cluster, port, recipe, splash, install, pool, replicas
        case splashPort = "splash_port"
        case whenDown = "when_down"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Un bloc illisible (forme inconnue, type trompeur) vaut sa valeur par défaut, jamais une erreur.
        func block<T: Decodable>(_ type: T.Type, _ key: CodingKeys, or fallback: T) -> T {
            let value = (try? container.decodeIfPresent(type, forKey: key)) ?? nil
            return value ?? fallback
        }
        version = try container.decodeIfPresent(String.self, forKey: .version) ?? ""
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? ""
        cluster = try container.decodeIfPresent(String.self, forKey: .cluster) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 0
        splashPort = try container.decodeIfPresent(Int.self, forKey: .splashPort) ?? 0
        whenDown = try container.decodeIfPresent(String.self, forKey: .whenDown) ?? "error"
        recipe = (try? container.decodeIfPresent(Recipe.self, forKey: .recipe)) ?? nil
        splash = block(SplashState.self, .splash, or: .stopped)
        install = block(InstallState.self, .install, or: .idle)
        pool = block(PoolState.self, .pool, or: PoolState())
        replicas = block([ReplicaInfo].self, .replicas, or: [])
    }
}

/// Réponse de `GET /admin/config`.
public struct EngineConfig: Decodable, Sendable, Equatable {
    public var role: String
    public var cluster: String
    public var recipe: Recipe?
    /// `error` ou `wait`.
    public var whenDown: String
    public var port: Int
    public var splashPort: Int

    public init(role: String = "", cluster: String = "", recipe: Recipe? = nil, whenDown: String = "error",
                port: Int = 0, splashPort: Int = 0) {
        self.role = role
        self.cluster = cluster
        self.recipe = recipe
        self.whenDown = whenDown
        self.port = port
        self.splashPort = splashPort
    }

    private enum CodingKeys: String, CodingKey {
        case role, cluster, recipe, port
        case whenDown = "when_down"
        case splashPort = "splash_port"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? ""
        cluster = try container.decodeIfPresent(String.self, forKey: .cluster) ?? ""
        recipe = (try? container.decodeIfPresent(Recipe.self, forKey: .recipe)) ?? nil
        whenDown = try container.decodeIfPresent(String.self, forKey: .whenDown) ?? "error"
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 0
        splashPort = try container.decodeIfPresent(Int.self, forKey: .splashPort) ?? 0
    }
}

/// Réponse de `POST /admin/config` : la configuration après changement et si un redémarrage est nécessaire.
public struct ConfigResult: Decodable, Sendable, Equatable {
    public var config: EngineConfig
    public var restartNeeded: Bool

    public init(config: EngineConfig, restartNeeded: Bool = false) {
        self.config = config
        self.restartNeeded = restartNeeded
    }

    private enum CodingKeys: String, CodingKey {
        case config
        case restartNeeded = "restart_needed"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        config = (try? container.decodeIfPresent(EngineConfig.self, forKey: .config)) ?? EngineConfig()
        restartNeeded = try container.decodeIfPresent(Bool.self, forKey: .restartNeeded) ?? false
    }
}

/// Nombres affichés selon la langue : virgule décimale en français, point en anglais.
enum NumberText {
    /// Entier avec séparateur de milliers : 1240 -> "1 240" (fr, espace fine insécable) ou "1,240" (en).
    static func grouped(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var result = ""
        for (index, character) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 {
                result += Copy.thousandsSeparator
            }
            result.append(character)
        }
        return value < 0 ? "-" + result : result
    }

    /// Une décimale, toujours : 31.5 -> "31,5" (fr) ou "31.5" (en), 31 -> "31,0".
    static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: Copy.decimalSeparator)
    }

    /// Une décimale au plus : 18.2 -> "18,2", 32 -> "32".
    static func atMostOneDecimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return oneDecimal(rounded)
    }
}
