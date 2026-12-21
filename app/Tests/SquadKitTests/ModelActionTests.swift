import ServiceManagement
import Testing
import SquadKit

@Suite("Bouton du modèle et lancement au démarrage")
struct ModelActionTests {
    private func dashboard(phase: String, recipe: Recipe?) -> Dashboard {
        Dashboard(state: ServerState(
            version: "0.2.0", role: "master", cluster: "squad", port: 8800, splashPort: 8000,
            whenDown: "error", recipe: recipe, splash: SplashState(phase: phase),
            install: .idle, pool: PoolState(), replicas: []
        ))
    }

    @Test("un modèle chargé, en route ou en échec se décharge ; sinon il se charge")
    func action() {
        let recipe = Recipe(model: "org/m", serve: [])
        for phase in ["starting", "downloading", "ready", "error"] {
            #expect(dashboard(phase: phase, recipe: recipe).modelAction == .unload, "phase \(phase)")
        }
        for phase in ["stopped", "absent"] {
            #expect(dashboard(phase: phase, recipe: recipe).modelAction == .load, "phase \(phase)")
        }
    }

    @Test("pas de bouton sans recette ni sans moteur")
    func noAction() {
        #expect(dashboard(phase: "stopped", recipe: nil).modelAction == nil)
        #expect(Dashboard(state: nil).modelAction == nil)
    }

    @Test("une app jamais enregistrée (.notFound) est désactivée, pas indisponible")
    func loginStatus() {
        #expect(LoginItemStatus(system: .notFound) == .disabled)
        #expect(LoginItemStatus(system: .notRegistered) == .disabled)
        #expect(LoginItemStatus(system: .enabled) == .enabled)
        #expect(LoginItemStatus(system: .requiresApproval) == .requiresApproval)
    }
}
