import Foundation

/// Batch continu : combien de requêtes chaque Mac traite en même temps. Le niveau n'est pas un réglage à part :
/// il se lit et s'écrit dans l'option `--max-concurrent-requests` de la recette, seule source de vérité.
public extension Recipe {
    /// Niveaux proposés ; 1 désactive le batch.
    static let batchLevels = 1...4
    /// Valeur de Splash quand la recette n'en donne pas.
    static let defaultBatchLevel = 4

    private static let batchOption = "--max-concurrent-requests"

    /// Niveau demandé par la recette ; la dernière occurrence l'emporte, comme pour Splash.
    var batchLevel: Int {
        var level = Self.defaultBatchLevel
        for (index, item) in serve.enumerated() {
            if item == Self.batchOption, index + 1 < serve.count, let value = Int(serve[index + 1]) {
                level = value
            } else if item.hasPrefix(Self.batchOption + "="), let value = Int(item.dropFirst(Self.batchOption.count + 1)) {
                level = value
            }
        }
        return level
    }

    /// La même recette à un autre niveau : l'option garde sa place, les doublons partent.
    func withBatchLevel(_ level: Int) -> Recipe {
        var result: [String] = []
        var written = false
        var index = 0
        while index < serve.count {
            let item = serve[index]
            let isSplit = item == Self.batchOption
            if isSplit || item.hasPrefix(Self.batchOption + "=") {
                if !written {
                    result += [Self.batchOption, String(level)]
                    written = true
                }
                index += isSplit ? 2 : 1
            } else {
                result.append(item)
                index += 1
            }
        }
        if !written {
            result += [Self.batchOption, String(level)]
        }
        return Recipe(model: model, serve: result)
    }
}

/// Ce que l'onglet « Réglages » affiche du batch continu.
public struct BatchSetting: Sendable, Equatable {
    public let level: Int
    /// Le plus petit nombre de requêtes que les Macs prêts font vraiment tourner ; nil quand aucun n'est prêt.
    public let running: Int?

    /// Nil sans recette, et sur un replica : il suit la recette de son master.
    public init?(state: ServerState) {
        guard state.role != "replica", let recipe = state.recipe, !recipe.model.isEmpty else {
            return nil
        }
        level = recipe.batchLevel
        running = state.pool.nodes.filter(\.ready).map(\.slots).min()
    }

    /// Faute de mémoire, Splash en fait tourner moins que demandé.
    public var isLimited: Bool {
        running.map { $0 < level } ?? false
    }
}
