import Foundation
import Observation

/// Message lisible d'un échec du moteur : le message du serveur quand il en donne un, sinon le statut HTTP,
/// sinon la description locale de l'erreur.
public enum EngineErrorText {
    public static func message(for error: Error) -> String {
        if case EngineClientError.http(_, _, let message, _) = error, let message, !message.isEmpty {
            return message
        }
        if case EngineClientError.http(let status, _, _, _) = error {
            return Copy.httpError(status)
        }
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription, !description.isEmpty {
            return description
        }
        return error.localizedDescription
    }
}

/// Réglages de l'app : lancement au démarrage du Mac (système) et « si Splash est indisponible » (serveur).
/// Les valeurs affichées sont celles du serveur ou du système, jamais une copie optimiste. Les actions ne
/// relisent pas l'état : c'est l'appelant qui appelle `refresh()`, sauf le redémarrage, fait ici.
@MainActor
@Observable
public final class SettingsStore {
    /// Statut du lancement au démarrage, lu auprès du système.
    public private(set) var launchAtLogin: LoginItemStatus
    /// `error` ou `wait`, tel que le moteur le rend.
    public private(set) var whenDown: String
    /// Message de la dernière action échouée ; effacé après `errorDuration`.
    public private(set) var lastError: String?
    /// Le serveur ne répond pas à la dernière lecture.
    public private(set) var isUnreachable = false

    @ObservationIgnored private let client: EngineClient
    @ObservationIgnored private let loginItem: LoginItem
    @ObservationIgnored private let restart: @Sendable () async -> Void
    @ObservationIgnored private let errorDuration: TimeInterval
    @ObservationIgnored private var errorTask: Task<Void, Never>?

    public init(
        client: EngineClient,
        loginItem: LoginItem,
        errorDuration: TimeInterval = 5,
        restart: @escaping @Sendable () async -> Void
    ) {
        self.client = client
        self.loginItem = loginItem
        self.errorDuration = errorDuration
        self.restart = restart
        launchAtLogin = loginItem.status()
        whenDown = "error"
    }

    // MARK: - Lecture

    /// Relit la configuration et le statut système. Un serveur injoignable ne change que `isUnreachable` :
    /// les valeurs affichées restent celles de la dernière lecture réussie.
    public func refresh() async {
        launchAtLogin = loginItem.status()
        do {
            let config = try await client.config()
            whenDown = config.whenDown
            isUnreachable = false
        } catch {
            isUnreachable = true
        }
    }

    // MARK: - Actions

    /// Enregistre ou retire le lancement au démarrage, puis relit le statut du système (pas d'optimisme).
    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try loginItem.setEnabled(enabled)
        } catch {
            showError(error)
        }
        launchAtLogin = loginItem.status()
    }

    /// « Si Splash est indisponible » : `error` ou `wait`. Quand le moteur annonce un redémarrage nécessaire,
    /// il est fait ici même ; la valeur affichée est celle de la réponse.
    public func setWhenDown(_ value: String) async {
        do {
            let result = try await client.setConfig(["when_down": value])
            whenDown = result.config.whenDown
            if result.restartNeeded {
                await restart()
            }
        } catch {
            showError(error)
        }
    }

    // MARK: - Erreurs

    private func showError(_ error: Error) {
        showMessage(EngineErrorText.message(for: error))
    }

    private func showMessage(_ message: String) {
        lastError = message
        errorTask?.cancel()
        let duration = errorDuration
        errorTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else {
                return
            }
            self?.lastError = nil
            self?.errorTask = nil
        }
    }
}
