import Foundation

/// Santé du moteur, telle que le tableau de bord la présente.
public enum EngineHealth: Sendable, Equatable {
    case unreachable
    case stopped
    case starting
    case downloading
    case ready
    case error
}

/// Ce que le bouton du modèle fait sur ce Mac.
public enum ModelAction: Sendable, Equatable {
    case load
    case unload

    /// Splash qui tourne, démarre, télécharge ou échoue en boucle : décharger. Sinon : charger.
    public init(splashPhase: String) {
        switch splashPhase {
        case "starting", "downloading", "ready", "error": self = .unload
        default: self = .load
        }
    }

    public var title: String {
        switch self {
        case .load: Copy.loadModel
        case .unload: Copy.unloadModel
        }
    }
}

/// Présentation pure de l'état du serveur. Aucun accès au réseau ni au système.
/// `state` nil signifie : serveur injoignable. `host` est le nom de la machine, pour l'endpoint OpenAI.
public struct Dashboard: Sendable, Equatable {
    public let state: ServerState?
    public let host: String

    public init(state: ServerState?, host: String = "127.0.0.1") {
        self.state = state
        self.host = host
    }

    public var health: EngineHealth {
        guard let state else {
            return .unreachable
        }
        switch state.splash.phase {
        case "starting": return .starting
        case "downloading": return .downloading
        case "ready": return .ready
        case "error": return .error
        default: return .stopped
        }
    }

    /// Nil sans moteur ou sans recette : il n'y a alors rien à charger ni à décharger.
    public var modelAction: ModelAction? {
        guard let state, let model = state.recipe?.model, !model.isEmpty else {
            return nil
        }
        return ModelAction(splashPhase: state.splash.phase)
    }

    public var statusText: String {
        switch health {
        case .unreachable: Copy.engineUnreachable
        case .stopped: Copy.splashStopped
        case .starting: Copy.splashStarting
        case .downloading: Copy.splashDownloading
        case .ready: Copy.ready
        case .error: Copy.error
        }
    }

    /// Nom SF Symbol de l'icône de la barre de menus.
    public var symbolName: String {
        switch health {
        case .unreachable: "exclamationmark.triangle"
        case .stopped: "pause.circle"
        case .starting: "arrow.triangle.2.circlepath"
        case .downloading: "arrow.down.circle"
        case .ready: "checkmark.circle.fill"
        case .error: "xmark.octagon"
        }
    }

    /// « Master · Grappe e2e » ; « — » sans état.
    public var roleText: String {
        guard let state else {
            return "—"
        }
        let role: String
        switch state.role {
        case "master": role = Copy.master
        case "replica": role = Copy.replica
        default: role = state.role.isEmpty ? "—" : state.role
        }
        guard !state.cluster.isEmpty else {
            return role
        }
        return "\(role) · \(Copy.clusterName(state.cluster))"
    }

    /// Modèle de la recette, « — » sans recette.
    public var modelText: String {
        guard let model = state?.recipe?.model, !model.isEmpty else {
            return "—"
        }
        return model
    }

    /// Phase de Splash en mots ; « Téléchargement 42 % » pendant un téléchargement, le message d'erreur sinon.
    public var splashText: String {
        guard let splash = state?.splash else {
            return "—"
        }
        switch splash.phase {
        case "starting":
            return Copy.splashStarting
        case "downloading":
            guard let progress = splash.progress else {
                return Copy.splashDownloading
            }
            return Copy.downloadingPercent(NumberText.atMostOneDecimal(progress.percent))
        case "ready":
            return Copy.ready
        case "error":
            guard let error = splash.error, !error.isEmpty else {
                return Copy.error
            }
            return error
        default:
            return Copy.splashStopped
        }
    }

    /// Nombre de requêtes en file, seul ; « — » si le serveur est injoignable.
    public var queueValue: String {
        state.map { String($0.pool.queue) } ?? "—"
    }

    public var queueText: String {
        Copy.queueText(queueValue)
    }

    /// « 2 nœuds prêts sur 2 ».
    public var nodesText: String {
        guard let pool = state?.pool else {
            return "—"
        }
        return Copy.readyNodes(pool.nodes.filter(\.ready).count, pool.nodes.count)
    }

    /// « http://studio.local:8800/v1 », l'endpoint OpenAI de ce Mac.
    public var endpointText: String {
        let port = state?.port ?? EngineProcess.defaultPort
        return "http://\(host):\(port)/v1"
    }

    /// Erreur de Splash ou d'installation, s'il y en a une.
    public var errorText: String? {
        if let error = state?.splash.error, !error.isEmpty {
            return error
        }
        if let error = state?.install.error, !error.isEmpty {
            return error
        }
        return nil
    }

    /// Vrai sur un master : il route les requêtes OpenAI vers les autres Macs.
    public var isMaster: Bool {
        state?.role == "master"
    }
}
