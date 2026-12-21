import Foundation
import ServiceManagement

/// Statut du lancement au démarrage du Mac, tel que le système le rapporte.
public enum LoginItemStatus: Sendable, Equatable {
    case enabled
    case disabled
    /// Enregistré, mais à autoriser dans Réglages Système.
    case requiresApproval
    /// Pas disponible : hors de l'app installée.
    case unavailable

    /// Traduit le statut de `SMAppService.mainApp`. macOS répond `.notFound` pour une app jamais enregistrée :
    /// c'est « désactivé », pas « indisponible », sinon l'interrupteur reste grisé et ne peut jamais servir.
    public init(system status: SMAppService.Status) {
        switch status {
        case .enabled: self = .enabled
        case .requiresApproval: self = .requiresApproval
        case .notRegistered, .notFound: self = .disabled
        @unknown default: self = .unavailable
        }
    }
}

/// Erreur du réglage de lancement au démarrage.
public enum LoginItemError: Error, LocalizedError, Sendable, Equatable {
    /// Lancé hors bundle (`swift run`, binaire de build) : le système refuse l'enregistrement.
    case outsideApp

    public var errorDescription: String? {
        switch self {
        case .outsideApp: Copy.availableOnlyInInstalledApp
        }
    }
}

/// Lancement au démarrage du Mac. L'implémentation réelle enveloppe `SMAppService` et vit dans la cible
/// `SquadForSplash` ; `SquadKit` n'en connaît que ce contrat.
public protocol LoginItem: Sendable {
    func status() -> LoginItemStatus
    func setEnabled(_ enabled: Bool) throws
}
