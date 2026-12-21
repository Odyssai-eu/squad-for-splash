import SquadKit
import SwiftUI

/// Fenêtre « Squad for Splash » : tableau de bord complet, barre laterale et quatre onglets.
/// Vue pure : elle reçoit des valeurs et des fermetures, comme `MenuView`, et ne lit aucun objet observable.
public struct DashboardWindowView: View {
    /// Couleur d'accent de la fenêtre : le bleu de l'icône.
    static let accent = Color(red: 89 / 255, green: 196 / 255, blue: 230 / 255)

    public var engine: EngineState
    public var dashboard: Dashboard?
    public var version: String
    /// Icône de l'app, en tête de la barre laterale.
    public var appIcon: Image?
    /// Message de la dernière action échouée, effacé après quelques secondes.
    public var actionError: String?
    /// Message confirmé (redémarrage du moteur après un changement de grappe).
    public var notice: String?
    /// Onglet Splash ; nil tant que le moteur n'a pas répondu.
    public var splash: SplashPanel?
    /// Onglet Grappe ; nil tant que le moteur n'a pas répondu.
    public var cluster: ClusterPanel?
    /// Valeurs des réglages ; nil tant que le store n'existe pas.
    public var settings: SettingsPanel?
    /// Le fichier LICENSES.txt existe dans l'app installée.
    public var licensesAvailable: Bool
    /// Choix de langue (« Système », « Français », « English ») affiché dans les réglages.
    public var language: Language
    public var onLanguage: (Language) -> Void
    /// Une commande vers le moteur est en cours : les boutons de Splash attendent.
    public var busy: Bool
    public var onRestart: () -> Void
    public var onInstallSplash: (String?) -> Void
    public var onModel: (ModelAction) -> Void
    public var onSaveRecipe: (String, [String]) -> Void
    public var onSaveCluster: (String, String) -> Void
    public var onWhenDown: (String) -> Void
    public var onBatchLevel: (Int) -> Void
    public var onLaunchAtLogin: (Bool) -> Void
    public var onOpenLicenses: () -> Void
    public var onOpenSource: () -> Void

    /// Onglet affiché ; choisi dans la barre laterale.
    @State private var section: DashboardSection

    public init(
        section: DashboardSection = .overview,
        engine: EngineState,
        dashboard: Dashboard?,
        version: String,
        appIcon: Image? = nil,
        actionError: String? = nil,
        notice: String? = nil,
        splash: SplashPanel? = nil,
        cluster: ClusterPanel? = nil,
        settings: SettingsPanel? = nil,
        licensesAvailable: Bool = false,
        language: Language = .system,
        onLanguage: @escaping (Language) -> Void = { _ in },
        busy: Bool = false,
        onRestart: @escaping () -> Void = {},
        onInstallSplash: @escaping (String?) -> Void = { _ in },
        onModel: @escaping (ModelAction) -> Void = { _ in },
        onSaveRecipe: @escaping (String, [String]) -> Void = { _, _ in },
        onSaveCluster: @escaping (String, String) -> Void = { _, _ in },
        onWhenDown: @escaping (String) -> Void = { _ in },
        onBatchLevel: @escaping (Int) -> Void = { _ in },
        onLaunchAtLogin: @escaping (Bool) -> Void = { _ in },
        onOpenLicenses: @escaping () -> Void = {},
        onOpenSource: @escaping () -> Void = {}
    ) {
        self.engine = engine
        self.dashboard = dashboard
        self.version = version
        self.appIcon = appIcon
        self.actionError = actionError
        self.notice = notice
        self.splash = splash
        self.cluster = cluster
        self.settings = settings
        self.licensesAvailable = licensesAvailable
        self.language = language
        self.onLanguage = onLanguage
        self.busy = busy
        self.onRestart = onRestart
        self.onInstallSplash = onInstallSplash
        self.onModel = onModel
        self.onSaveRecipe = onSaveRecipe
        self.onSaveCluster = onSaveCluster
        self.onWhenDown = onWhenDown
        self.onBatchLevel = onBatchLevel
        self.onLaunchAtLogin = onLaunchAtLogin
        self.onOpenLicenses = onOpenLicenses
        self.onOpenSource = onOpenSource
        _section = State(initialValue: section)
    }

    public var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
        } detail: {
            detail
        }
        .tint(Self.accent)
        .frame(minWidth: 820, minHeight: 560)
        // Les textes sont lus à la construction : un changement de langue recrée la vue, sans perdre l'onglet.
        .id(language)
    }

    // MARK: - Valeurs dérivées

    /// Valeurs affichées ; sans tableau de bord (moteur injoignable), tout vaut « — ».
    private var metrics: Dashboard {
        dashboard ?? Dashboard(state: nil)
    }

    /// Pastille et libellé : ceux du tableau de bord quand il est présent, sinon ceux du processus.
    private var status: (text: String, tint: Color) {
        if let dashboard {
            return (dashboard.statusText, dashboard.health.tint)
        }
        return (engine.label, engine.tint)
    }

    // MARK: - Barre laterale

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                icon
                    .frame(width: 48, height: 48)
                Text(Copy.appName)
                    .font(.headline)
                    .padding(.top, 6)
                Text(version)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            List(selection: selectionBinding) {
                ForEach(DashboardSection.allCases) { item in
                    Label(item.title, systemImage: item.symbol)
                        .tag(item)
                }
            }
            .listStyle(.sidebar)
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .font(.caption)
                    .foregroundStyle(status.tint)
                Text(status.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let appIcon {
            appIcon
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "circle.hexagongrid.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(Self.accent)
        }
    }

    private var selectionBinding: Binding<DashboardSection?> {
        Binding(
            get: { section },
            set: { value in
                if let value {
                    section = value
                }
            }
        )
    }

    // MARK: - Détail

    @ViewBuilder
    private var detail: some View {
        switch section {
        case .overview:
            page(DashboardSection.overview.title) {
                overview
            }
        case .splash:
            page(DashboardSection.splash.title) {
                splashContent
            }
        case .cluster:
            page(DashboardSection.cluster.title) {
                clusterContent
            }
        case .settings:
            page(DashboardSection.settings.title) {
                settingsContent
            }
        }
    }

    /// Page défilante : titre de l'onglet, contenu aligné en haut à gauche, largeur plafonnée à 760 points.
    private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.title2.weight(.semibold))
                content()
                if let actionError {
                    errorLine(actionError)
                }
                if let notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Vue d'ensemble

    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            stateCard
            TileGrid() {
                MetricTile(label: Copy.splash, value: metrics.splashText)
                MetricTile(label: Copy.model, value: metrics.modelText)
                MetricTile(label: Copy.queue, value: metrics.queueValue)
                MetricTile(
                    label: Copy.endpoint,
                    value: metrics.endpointText,
                    monospaced: true,
                    copyValue: metrics.endpointText,
                    copyHelp: Copy.copyEndpoint
                )
            }
            PoolNodesCard(nodes: metrics.state?.pool.nodes ?? [])
        }
    }

    /// Carte d'état : pastille et libellé, moteur, modèle, erreur ; le bouton de relance quand le processus est en panne.
    private var stateCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(status.tint)
                    Text(status.text)
                        .font(.title3)
                }
                if dashboard != nil {
                    InfoRow(label: Copy.engineStatus, value: engine.label, labelWidth: 96)
                    InfoRow(label: Copy.model, value: metrics.modelText, labelWidth: 96)
                    InfoRow(label: Copy.splash, value: metrics.splashText, labelWidth: 96)
                    if let errorText = metrics.errorText {
                        errorLine(errorText)
                    }
                } else {
                    EngineStatusView(state: engine, onRestart: onRestart)
                }
            }
        }
    }

    private func errorLine(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.red)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Splash

    @ViewBuilder
    private var splashContent: some View {
        if let splash {
            Card {
                SplashSection(
                    panel: splash,
                    busy: busy,
                    onInstall: onInstallSplash,
                    onModel: onModel,
                    onSaveRecipe: onSaveRecipe
                )
            }
        } else {
            Text(Copy.noState)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Grappe

    @ViewBuilder
    private var clusterContent: some View {
        if let cluster {
            Card {
                ClusterSection(panel: cluster, onSave: onSaveCluster)
            }
        } else {
            Text(Copy.noState)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Réglages

    @ViewBuilder
    private var settingsContent: some View {
        if let settings {
            Card {
                SettingsSection(
                    panel: settings,
                    language: language,
                    onLanguage: onLanguage,
                    onLaunchAtLogin: onLaunchAtLogin,
                    onWhenDown: onWhenDown,
                    busy: busy,
                    onBatchLevel: onBatchLevel,
                    licensesAvailable: licensesAvailable,
                    onOpenLicenses: onOpenLicenses,
                    onOpenSource: onOpenSource
                )
            }
        } else {
            Text(Copy.settingsUnavailable)
                .foregroundStyle(.secondary)
        }
    }
}
