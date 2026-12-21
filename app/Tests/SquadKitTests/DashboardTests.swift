import Foundation
import Testing
import SquadKit

private func state(
    role: String = "",
    cluster: String = "",
    port: Int = 8800,
    recipe: Recipe? = nil,
    splash: SplashState = .stopped,
    install: InstallState = .idle,
    pool: PoolState = PoolState(),
    replicas: [ReplicaInfo] = []
) -> ServerState {
    ServerState(
        version: "0.2.0",
        role: role,
        cluster: cluster,
        port: port,
        splashPort: 8810,
        whenDown: "error",
        recipe: recipe,
        splash: splash,
        install: install,
        pool: pool,
        replicas: replicas
    )
}

@Suite("Dashboard : santé et textes")
struct DashboardHealthTests {
    @Test("serveur injoignable")
    func unreachable() {
        let dashboard = Dashboard(state: nil)
        #expect(dashboard.health == .unreachable)
        #expect(dashboard.statusText == "Moteur injoignable")
        #expect(dashboard.symbolName == "exclamationmark.triangle")
        #expect(dashboard.roleText == "—")
        #expect(dashboard.modelText == "—")
        #expect(dashboard.splashText == "—")
        #expect(dashboard.queueText == "File : —")
        #expect(dashboard.nodesText == "—")
        #expect(dashboard.errorText == nil)
        #expect(!dashboard.isMaster)
    }

    @Test("correspondance phase de Splash -> santé, texte et symbole")
    func splashMapping() {
        let cases: [(phase: String, health: EngineHealth, text: String, symbol: String)] = [
            ("absent", .stopped, "Splash arrêté", "pause.circle"),
            ("stopped", .stopped, "Splash arrêté", "pause.circle"),
            ("starting", .starting, "Démarrage de Splash…", "arrow.triangle.2.circlepath"),
            ("downloading", .downloading, "Téléchargement…", "arrow.down.circle"),
            ("ready", .ready, "Prêt", "checkmark.circle.fill"),
            ("error", .error, "Erreur", "xmark.octagon"),
            ("inconnu", .stopped, "Splash arrêté", "pause.circle"),
        ]
        for item in cases {
            let dashboard = Dashboard(state: state(role: "master", splash: SplashState(phase: item.phase)))
            #expect(dashboard.health == item.health, "phase \(item.phase)")
            #expect(dashboard.statusText == item.text, "phase \(item.phase)")
            #expect(dashboard.symbolName == item.symbol, "phase \(item.phase)")
        }
    }

    @Test("téléchargement avec avancement : pourcentage entier")
    func downloadingPercent() {
        let splash = SplashState(
            phase: "downloading",
            progress: SplashProgress(repo: "org/m", doneGB: 1.7, totalGB: 4.2, percent: 42)
        )
        #expect(Dashboard(state: state(splash: splash)).splashText == "Téléchargement 42 %")
    }

    @Test("erreur de Splash rendue, ou message générique")
    func splashError() {
        let withError = SplashState(phase: "error", error: "OOM")
        #expect(Dashboard(state: state(splash: withError)).splashText == "OOM")
        #expect(Dashboard(state: state(splash: SplashState(phase: "error"))).splashText == "Erreur")
    }

    @Test("rôle et grappe")
    func roles() {
        #expect(Dashboard(state: state(role: "master", cluster: "e2e")).roleText == "Master · Grappe e2e")
        #expect(Dashboard(state: state(role: "replica", cluster: "e2e")).roleText == "Replica · Grappe e2e")
        #expect(Dashboard(state: state(role: "master")).roleText == "Master")
        #expect(Dashboard(state: state(role: "witness", cluster: "e2e")).roleText == "witness · Grappe e2e")
        #expect(Dashboard(state: state()).roleText == "—")
    }

    @Test("modèle de la recette présent et absent")
    func model() {
        #expect(Dashboard(state: state(recipe: Recipe(model: "org/model-a"))).modelText == "org/model-a")
        #expect(Dashboard(state: state(recipe: Recipe())).modelText == "—")
        #expect(Dashboard(state: state()).modelText == "—")
    }

    @Test("file")
    func queue() {
        #expect(Dashboard(state: state(pool: PoolState(queue: 3))).queueText == "File : 3")
        #expect(Dashboard(state: state(pool: PoolState(queue: 3))).queueValue == "3")
        #expect(Dashboard(state: nil).queueValue == "—")
    }

    @Test("nœuds prêts")
    func nodes() {
        let nodes = [
            PoolNode(url: "http://127.0.0.1:8810", ready: true),
            PoolNode(url: "http://127.0.0.1:8811", ready: true),
        ]
        #expect(Dashboard(state: state(pool: PoolState(nodes: nodes))).nodesText == "2 nœuds prêts sur 2")
        #expect(Dashboard(state: state(pool: PoolState(nodes: [nodes[0], PoolNode(url: "x")]))).nodesText
            == "1 nœud prêt sur 2")
        #expect(Dashboard(state: state(pool: PoolState(nodes: []))).nodesText == "0 nœuds prêts sur 0")
    }

    @Test("endpoint OpenAI, hôte donné à l'init")
    func endpoint() {
        #expect(Dashboard(state: state(port: 18801), host: "studio.local").endpointText
            == "http://studio.local:18801/v1")
        #expect(Dashboard(state: nil, host: "studio.local").endpointText == "http://studio.local:8800/v1")
        #expect(Dashboard(state: nil).endpointText == "http://127.0.0.1:8800/v1")
    }

    @Test("erreur de Splash puis d'installation")
    func errorText() {
        #expect(Dashboard(state: state(splash: SplashState(phase: "error", error: "OOM"))).errorText == "OOM")
        #expect(Dashboard(state: state(install: InstallState(phase: "error", error: "disk"))).errorText == "disk")
        #expect(Dashboard(state: state(splash: SplashState(phase: "error", error: "OOM"),
                                       install: InstallState(phase: "error", error: "disk"))).errorText == "OOM")
        #expect(Dashboard(state: state()).errorText == nil)
        #expect(Dashboard(state: state(splash: SplashState(phase: "error", error: ""))).errorText == nil)
    }

    @Test("master et replica")
    func isMaster() {
        #expect(Dashboard(state: state(role: "master")).isMaster)
        #expect(!Dashboard(state: state(role: "replica")).isMaster)
        #expect(!Dashboard(state: nil).isMaster)
    }
}

@Suite("DashboardSection")
struct DashboardSectionTests {
    @Test("ordres, titres et symboles")
    func sections() {
        #expect(DashboardSection.allCases.map(\.rawValue) == ["overview", "splash", "cluster", "settings"])
        #expect(DashboardSection.overview.title == "Vue d'ensemble")
        #expect(DashboardSection.splash.title == "Splash")
        #expect(DashboardSection.cluster.title == "Grappe")
        #expect(DashboardSection.settings.title == "Réglages")
        #expect(DashboardSection.overview.symbol == "gauge.with.dots.needle.67percent")
        #expect(DashboardSection.splash.symbol == "shippingbox")
        #expect(DashboardSection.cluster.symbol == "point.3.connected.trianglepath.dotted")
        #expect(DashboardSection.settings.symbol == "gearshape")
    }
}
