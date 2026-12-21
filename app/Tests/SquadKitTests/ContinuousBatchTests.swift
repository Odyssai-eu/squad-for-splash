import Testing
import SquadKit

@Suite("Batch continu")
struct ContinuousBatchTests {
    private func state(role: String = "master", recipe: Recipe?, nodes: [PoolNode] = []) -> ServerState {
        ServerState(version: "0.2.1", role: role, cluster: "m6", port: 8800, splashPort: 8000, whenDown: "error",
                    recipe: recipe, splash: SplashState(phase: "ready"), install: .idle,
                    pool: PoolState(nodes: nodes), replicas: [])
    }

    @Test("niveau lu dans la recette : séparé, collé, absent, répété")
    func reads() {
        #expect(Recipe(model: "m", serve: ["--max-concurrent-requests", "1"]).batchLevel == 1)
        #expect(Recipe(model: "m", serve: ["--max-concurrent-requests=3"]).batchLevel == 3)
        #expect(Recipe(model: "m", serve: ["--no-webui"]).batchLevel == 4)
        #expect(Recipe(model: "m", serve: ["--max-concurrent-requests", "1", "--max-concurrent-requests=2"]).batchLevel == 2)
    }

    @Test("changer le niveau ne touche pas aux autres options, ni à leur ordre")
    func writes() {
        let recipe = Recipe(model: "m", serve: ["--max-context", "47K", "--max-concurrent-requests", "1", "--no-webui"])
        #expect(recipe.withBatchLevel(4).serve == ["--max-context", "47K", "--max-concurrent-requests", "4", "--no-webui"])
        #expect(Recipe(model: "m", serve: ["--no-webui"]).withBatchLevel(2).serve == ["--no-webui", "--max-concurrent-requests", "2"])
        let twice = Recipe(model: "m", serve: ["--max-concurrent-requests=1", "--no-webui", "--max-concurrent-requests", "3"])
        #expect(twice.withBatchLevel(2).serve == ["--max-concurrent-requests", "2", "--no-webui"])
        #expect(recipe.withBatchLevel(4).model == "m")
    }

    @Test("le réglage signale un Mac qui en fait tourner moins que demandé")
    func limited() throws {
        let recipe = Recipe(model: "m", serve: ["--max-concurrent-requests", "4"])
        let mixed = try #require(BatchSetting(state: state(recipe: recipe, nodes: [
            PoolNode(url: "a", ready: true, slots: 4), PoolNode(url: "b", ready: true, slots: 1),
        ])))
        #expect(mixed.level == 4)
        #expect(mixed.running == 1)
        #expect(mixed.isLimited)
        let down = try #require(BatchSetting(state: state(recipe: recipe, nodes: [
            PoolNode(url: "a", ready: true, slots: 4), PoolNode(url: "b", ready: false, slots: 1),
        ])))
        #expect(!down.isLimited)
        #expect(try #require(BatchSetting(state: state(recipe: recipe))).isLimited == false)
    }

    @Test("pas de réglage sur un replica ni sans recette")
    func absent() {
        #expect(BatchSetting(state: state(role: "replica", recipe: Recipe(model: "m"))) == nil)
        #expect(BatchSetting(state: state(recipe: nil)) == nil)
    }
}
