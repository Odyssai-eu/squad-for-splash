import SquadKit
import ServiceManagement

/// Lancement au démarrage du Mac, via `SMAppService.mainApp`. Hors bundle (binaire de build), le système ne
/// peut rien enregistrer : le statut est `unavailable` et l'enregistrement lève `LoginItemError.outsideApp`.
struct SystemLoginItem: LoginItem {
    func status() -> LoginItemStatus {
        guard Bundle.main.bundleIdentifier != nil else {
            return .unavailable
        }
        return LoginItemStatus(system: SMAppService.mainApp.status)
    }

    func setEnabled(_ enabled: Bool) throws {
        guard Bundle.main.bundleIdentifier != nil else {
            throw LoginItemError.outsideApp
        }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
