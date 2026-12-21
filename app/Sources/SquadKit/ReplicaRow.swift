import Foundation

/// Une ligne de la liste des replicas, telle que la vue l'affiche. Mise en forme pure : aucun accès réseau.
public struct ReplicaRow: Sendable, Equatable, Identifiable {
    /// Ton de la pastille de statut.
    public enum Tone: Sendable, Equatable {
        case ok
        case progress
        case warning
        case error
        case idle
    }

    public var id: String
    public var name: String
    public var statusText: String
    public var tone: Tone
    /// Modèle servi par le replica, ou vide.
    public var detailText: String

    public init(_ replica: ReplicaInfo) {
        id = replica.name
        name = replica.name
        detailText = replica.model ?? ""
        if replica.status == "unreachable" {
            statusText = Copy.replicaUnreachable
            tone = .error
            return
        }
        switch replica.splashPhase {
        case "ready":
            statusText = replica.recipeOk ? Copy.ready : Copy.loading
            tone = replica.recipeOk ? .ok : .progress
        case "starting":
            statusText = Copy.splashStarting
            tone = .progress
        case "downloading":
            statusText = Copy.splashDownloading
            tone = .progress
        case "stopped", "absent":
            statusText = Copy.splashStopped
            tone = .warning
        case "error":
            statusText = Self.errorStatus(replica.error)
            tone = .error
        default:
            statusText = Copy.unknownState
            tone = .idle
        }
    }

    /// « Erreur : <message> » ; « Erreur » seul quand le moteur n'en donne pas.
    static func errorStatus(_ error: String?) -> String {
        guard let error, !error.isEmpty else {
            return Copy.error
        }
        return Copy.errorWith(error)
    }
}
