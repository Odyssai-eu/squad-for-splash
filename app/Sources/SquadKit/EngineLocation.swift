import Foundation

/// Où se trouvent l'interpréteur Python et le dossier du moteur. Résolution pure : les accès disque
/// passent par `fileExists`, injecté pour les tests.
public struct EngineLocation: Sendable, Equatable {
    /// Interpréteur qui lance `squad.engine`.
    public var python: URL
    /// Dossier qui contient `squad/` ; il devient `PYTHONPATH`.
    public var engine: URL

    public enum Failure: Error, Equatable {
        /// Nom de la variable manquante, ou chemin introuvable.
        case missing(String)
    }

    public init(python: URL, engine: URL) {
        self.python = python
        self.engine = engine
    }

    /// Dans un bundle : Contents/Resources/python/bin/python3.12 et Contents/Resources/engine.
    /// Hors bundle : variables SQUAD_PYTHON et SQUAD_ENGINE (obligatoires).
    public static func resolve(resourceURL: URL?, environment: [String: String],
                               fileExists: (String) -> Bool) -> Result<EngineLocation, Failure> {
        if let resourceURL {
            let python = resourceURL.appendingPathComponent("python/bin/python3.12")
            if fileExists(python.path) {
                let engine = resourceURL.appendingPathComponent("engine")
                guard fileExists(engine.path) else {
                    return .failure(.missing(engine.path))
                }
                return .success(EngineLocation(python: python, engine: engine))
            }
        }

        guard let pythonPath = nonEmpty(environment["SQUAD_PYTHON"]) else {
            return .failure(.missing("SQUAD_PYTHON"))
        }
        guard fileExists(pythonPath) else {
            return .failure(.missing(pythonPath))
        }
        guard let enginePath = nonEmpty(environment["SQUAD_ENGINE"]) else {
            return .failure(.missing("SQUAD_ENGINE"))
        }
        guard fileExists(enginePath) else {
            return .failure(.missing(enginePath))
        }
        return .success(EngineLocation(
            python: URL(fileURLWithPath: pythonPath),
            engine: URL(fileURLWithPath: enginePath)
        ))
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else {
            return nil
        }
        return value
    }
}
