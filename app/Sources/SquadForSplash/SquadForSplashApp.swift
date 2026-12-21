import AppKit
import Foundation
import Observation
import SquadKit
import SwiftUI

@main
struct SquadForSplashApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContainer(engine: appDelegate.engine, language: appDelegate.language)
        } label: {
            MenuBarLabel(engine: appDelegate.engine)
        }
        .menuBarExtraStyle(.window)

        Window("Squad for Splash", id: "dashboard") {
            DashboardContainer(engine: appDelegate.engine, language: appDelegate.language)
        }
        .defaultSize(width: 960, height: 640)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
    }
}

/// Pas de fenêtre principale ni d'icône de Dock : l'app vit uniquement dans la barre de menus.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = EngineHost()
    /// Langue de l'interface : écrite dans `Copy` à chaque changement, lue par les deux fenêtres.
    let language = LanguageStore(apply: { Copy.setLanguage($0) })
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        engine.start()
        installSignalHandlers()
    }

    /// Quitter passe par ici : le serveur s'arrête avant que l'app sorte. L'arrêt est bloquant : AppKit
    /// attend une réponse dans une boucle imbriquée où une tâche `@MainActor` ne serait jamais exécutée.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        engine.stopForQuit()
        return .terminateNow
    }

    /// `pkill` et Ctrl-C n'empruntent pas `applicationShouldTerminate` : on les ramène au même chemin.
    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            _ = signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    NSApplication.shared.terminate(nil)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

/// Propriétaire du processus serveur, observé par le menu. Garde aussi l'échec de résolution du moteur.
/// Le tableau de bord (`dashboardModel`) n'existe que tant que le processus est `running`.
@MainActor
@Observable
final class EngineHost {
    private(set) var process: EngineProcess?
    private(set) var launchFailure: String?
    private(set) var dashboardModel: DashboardModel?
    /// Réglages (lancement au démarrage, « si Splash est indisponible ») : existe tant que le processus existe.
    private(set) var settings: SettingsStore?
    /// Message de la dernière action échouée ; effacé après quelques secondes.
    private(set) var actionError: String?
    /// Message confirmé (redémarrage du moteur après un changement de grappe).
    private(set) var notice: String?
    /// Une commande vers le moteur est en cours.
    private(set) var isBusy = false
    @ObservationIgnored private var messageTask: Task<Void, Never>?

    init() {
        observeDashboard()
    }

    var state: EngineState {
        if let process {
            return process.state
        }
        if let launchFailure {
            return .failed(launchFailure)
        }
        return .stopped
    }

    func start(environment: [String: String] = ProcessInfo.processInfo.environment,
               resourceURL: URL? = Bundle.main.resourceURL) {
        guard process == nil else {
            return
        }
        let location: EngineLocation
        switch EngineLocation.resolve(resourceURL: resourceURL, environment: environment,
                                      fileExists: { FileManager.default.fileExists(atPath: $0) }) {
        case .success(let found):
            location = found
        case .failure(.missing(let what)):
            launchFailure = Copy.engineNotFound(what)
            return
        }
        let engine = EngineProcess(location: location, port: Self.port(from: environment))
        launchFailure = nil
        process = engine
        settings = SettingsStore(
            client: EngineClient(baseURL: engine.baseURL, timeout: 10),
            loginItem: SystemLoginItem(),
            restart: { await engine.restart() }
        )
        engine.start()
    }

    /// Réagit à chaque changement d'état du processus, puis se réarme (repris d'Odyssai-one).
    private func observeDashboard() {
        withObservationTracking {
            _ = state
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.syncDashboard()
                self?.observeDashboard()
            }
        }
    }

    /// Le tableau de bord existe tant que le moteur est `running` : il lit l'état du moteur chaque seconde.
    private func syncDashboard() {
        guard let process, process.state == .running else {
            dashboardModel?.stop()
            dashboardModel = nil
            return
        }
        guard dashboardModel == nil else {
            return
        }
        let model = DashboardModel(client: EngineClient(baseURL: process.baseURL),
                                   host: ProcessInfo.processInfo.hostName)
        model.start()
        dashboardModel = model
    }

    /// Relance le serveur. Sans processus (échec de résolution), retente la résolution.
    func restart() {
        guard let process else {
            start()
            return
        }
        Task { await process.restart() }
    }

    // MARK: - Commandes vers le moteur

    /// Installe ou met à jour Splash ; `version` nil installe la dernière version.
    func installSplash(version: String?) {
        run { client in
            _ = try await client.installSplash(version: version)
        }
    }

    /// Charge ou décharge le modèle sur ce Mac.
    func perform(_ action: ModelAction) {
        switch action {
        case .load: startSplash()
        case .unload: stopSplash()
        }
    }

    /// Démarre Splash ; le moteur répond 400 « no_recipe » sans recette configurée.
    func startSplash() {
        run { client in
            _ = try await client.startSplash()
        }
    }

    /// Arrête Splash.
    func stopSplash() {
        run { client in
            _ = try await client.stopSplash()
        }
    }

    /// Enregistre la recette : modèle et options de service. Un modèle vide retire la recette.
    func saveRecipe(model: String, serve: [String]) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let changes: [String: Any]
        if trimmed.isEmpty {
            changes = ["recipe": NSNull()]
        } else {
            changes = ["recipe": ["model": trimmed, "serve": serve]]
        }
        sendConfig(changes)
    }

    /// Change le niveau de batch continu dans la recette en service ; le master la renvoie à ses replicas.
    func saveBatchLevel(_ level: Int) {
        guard let recipe = dashboardModel?.dashboard.state?.recipe, recipe.batchLevel != level else {
            return
        }
        let changed = recipe.withBatchLevel(level)
        saveRecipe(model: changed.model, serve: changed.serve)
    }

    /// Enregistre le rôle et le nom de la grappe. Quand le moteur annonce un redémarrage nécessaire,
    /// il est fait ici même et l'app le dit.
    func saveCluster(role: String, cluster: String) {
        sendConfig(["role": role, "cluster": cluster], restartIfNeeded: true)
    }

    /// `POST /admin/config` : le corps peut contenir `null` (recette vidée), que `[String: any Sendable]`
    /// n'exprime pas ; on passe donc par `post` et on décode la réponse.
    private func sendConfig(_ changes: [String: Any], restartIfNeeded: Bool = false) {
        guard let process else {
            return
        }
        let baseURL = process.baseURL
        let json: Data
        do {
            json = try JSONSerialization.data(withJSONObject: changes)
        } catch {
            showActionError(EngineErrorText.message(for: error))
            return
        }
        isBusy = true
        Task { [weak self] in
            defer { self?.isBusy = false }
            do {
                let data = try await EngineClient(baseURL: baseURL, timeout: 10).post("/admin/config", json: json)
                let result = try JSONDecoder().decode(ConfigResult.self, from: data)
                if restartIfNeeded, result.restartNeeded {
                    await self?.process?.restart()
                    self?.showNotice(Copy.engineRestarted)
                }
            } catch {
                self?.showActionError(EngineErrorText.message(for: error))
            }
            await self?.dashboardModel?.refreshNow()
        }
    }

    /// Commande générique : une erreur s'affiche quelques secondes, l'état est relu dans tous les cas.
    private func run(_ action: @escaping @Sendable (EngineClient) async throws -> Void) {
        guard let process else {
            return
        }
        let baseURL = process.baseURL
        isBusy = true
        Task { [weak self] in
            defer { self?.isBusy = false }
            do {
                try await action(EngineClient(baseURL: baseURL, timeout: 10))
            } catch {
                self?.showActionError(EngineErrorText.message(for: error))
            }
            await self?.dashboardModel?.refreshNow()
        }
    }

    private func showActionError(_ message: String) {
        actionError = message
        notice = nil
        scheduleMessageClear()
    }

    private func showNotice(_ message: String) {
        notice = message
        actionError = nil
        scheduleMessageClear()
    }

    private func scheduleMessageClear() {
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else {
                return
            }
            self?.actionError = nil
            self?.notice = nil
            self?.messageTask = nil
        }
    }

    func stopForQuit() {
        messageTask?.cancel()
        messageTask = nil
        actionError = nil
        notice = nil
        dashboardModel?.stop()
        dashboardModel = nil
        settings = nil
        process?.stopForQuit()
    }

    /// Port du moteur : `SQUAD_PORT` s'il est un nombre valide, 8800 sinon.
    static func port(from environment: [String: String]) -> Int {
        EngineProcess.resolvedPort(environment: environment)
    }
}
