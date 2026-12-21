import AppKit
import SquadKit
import SquadUI
import SwiftUI

/// Lien entre l'état observable (`EngineHost`, stores) et `DashboardWindowView`, qui ne lit que des valeurs.
struct DashboardContainer: View {
    let engine: EngineHost
    let language: LanguageStore

    var body: some View {
        let licensesURL = Legal.licensesURL(resourceURL: Bundle.main.resourceURL, fileExists: {
            FileManager.default.fileExists(atPath: $0)
        })
        DashboardWindowView(
            engine: engine.state,
            dashboard: engine.dashboardModel?.dashboard,
            version: AppVersion.display(info: Bundle.main.infoDictionary),
            appIcon: Image(nsImage: NSApplication.shared.applicationIconImage),
            actionError: engine.actionError,
            notice: engine.notice,
            splash: splashPanel(engine.dashboardModel?.dashboard),
            cluster: clusterPanel(engine.dashboardModel?.dashboard),
            settings: settingsPanel(engine.settings, engine.dashboardModel?.dashboard),
            licensesAvailable: licensesURL != nil,
            language: language.choice,
            onLanguage: { language.setChoice($0) },
            busy: engine.isBusy,
            onRestart: { engine.restart() },
            onInstallSplash: { version in engine.installSplash(version: version) },
            onModel: { engine.perform($0) },
            onSaveRecipe: { model, serve in engine.saveRecipe(model: model, serve: serve) },
            onSaveCluster: { role, name in engine.saveCluster(role: role, cluster: name) },
            onWhenDown: { value in
                Task { await engine.settings?.setWhenDown(value) }
            },
            onBatchLevel: { engine.saveBatchLevel($0) },
            onLaunchAtLogin: { enabled in
                engine.settings?.setLaunchAtLogin(enabled)
                Task { await engine.settings?.refresh() }
            },
            onOpenLicenses: {
                if let licensesURL {
                    NSWorkspace.shared.open(licensesURL)
                }
            },
            onOpenSource: {
                NSWorkspace.shared.open(Legal.sourceURL)
            }
        )
        .onAppear {
            Task { await engine.settings?.refresh() }
        }
    }

    /// Valeurs de l'onglet Splash, tant que le moteur a répondu.
    private func splashPanel(_ dashboard: Dashboard?) -> SplashPanel? {
        guard let state = dashboard?.state else {
            return nil
        }
        return SplashPanel(
            origin: state.splash.origin,
            phase: state.splash.phase,
            progress: state.splash.progress,
            restarts: state.splash.restarts,
            error: state.splash.error,
            installPhase: state.install.phase,
            installError: state.install.error,
            model: state.recipe?.model ?? "",
            serve: state.recipe?.serve ?? []
        )
    }

    /// Valeurs de l'onglet Grappe, tant que le moteur a répondu.
    private func clusterPanel(_ dashboard: Dashboard?) -> ClusterPanel? {
        guard let state = dashboard?.state else {
            return nil
        }
        return ClusterPanel(
            role: state.role,
            cluster: state.cluster,
            rows: state.replicas.map(ReplicaRow.init)
        )
    }

    /// Valeurs de la section « Réglages », tant que le store existe.
    private func settingsPanel(_ store: SettingsStore?, _ dashboard: Dashboard?) -> SettingsPanel? {
        guard let store else {
            return nil
        }
        return SettingsPanel(
            launchAtLogin: store.launchAtLogin,
            whenDown: store.whenDown,
            batch: dashboard?.state.flatMap(BatchSetting.init),
            lastError: store.lastError,
            isUnreachable: store.isUnreachable
        )
    }
}
