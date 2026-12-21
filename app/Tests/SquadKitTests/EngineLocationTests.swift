import Foundation
import Testing
import SquadKit

@Suite("EngineLocation.resolve")
struct EngineLocationTests {
    private let resources = URL(fileURLWithPath: "/Applications/Squad for Splash.app/Contents/Resources")

    private func bundlePath(_ relative: String) -> String {
        resources.appendingPathComponent(relative).path
    }

    private func existing(_ paths: String...) -> (String) -> Bool {
        let known = Set(paths)
        return { known.contains($0) }
    }

    @Test("mode bundle : python3.12 embarqué et dossier engine")
    func bundleMode() {
        let result = EngineLocation.resolve(
            resourceURL: resources,
            environment: [:],
            fileExists: existing(bundlePath("python/bin/python3.12"), bundlePath("engine"))
        )
        guard case .success(let location) = result else {
            Issue.record("succès attendu, reçu \(result)")
            return
        }
        #expect(location.python.path == bundlePath("python/bin/python3.12"))
        #expect(location.engine.path == bundlePath("engine"))
    }

    @Test("bundle sans dossier engine : erreur")
    func bundleWithoutEngine() {
        let result = EngineLocation.resolve(
            resourceURL: resources,
            environment: [:],
            fileExists: existing(bundlePath("python/bin/python3.12"))
        )
        #expect(result == .failure(.missing(bundlePath("engine"))))
    }

    @Test("resourceURL nil : passe par les variables")
    func nilResourceURLUsesEnvironment() {
        let result = EngineLocation.resolve(
            resourceURL: nil,
            environment: [
                "SQUAD_PYTHON": "/opt/py/bin/python",
                "SQUAD_ENGINE": "/opt/engine",
            ],
            fileExists: existing("/opt/py/bin/python", "/opt/engine")
        )
        guard case .success(let location) = result else {
            Issue.record("succès attendu, reçu \(result)")
            return
        }
        #expect(location.python.path == "/opt/py/bin/python")
        #expect(location.engine.path == "/opt/engine")
    }

    @Test("SQUAD_PYTHON absente")
    func missingPythonVariable() {
        let result = EngineLocation.resolve(
            resourceURL: nil,
            environment: ["SQUAD_ENGINE": "/opt/engine"],
            fileExists: existing("/opt/engine")
        )
        #expect(result == .failure(.missing("SQUAD_PYTHON")))
    }

    @Test("SQUAD_PYTHON vide traitée comme absente")
    func emptyPythonVariable() {
        let result = EngineLocation.resolve(
            resourceURL: nil,
            environment: ["SQUAD_PYTHON": "", "SQUAD_ENGINE": "/opt/engine"],
            fileExists: existing("/opt/engine")
        )
        #expect(result == .failure(.missing("SQUAD_PYTHON")))
    }

    @Test("chemin de l'interpréteur inexistant")
    func missingPythonPath() {
        let result = EngineLocation.resolve(
            resourceURL: nil,
            environment: ["SQUAD_PYTHON": "/opt/py", "SQUAD_ENGINE": "/opt/engine"],
            fileExists: existing("/opt/engine")
        )
        #expect(result == .failure(.missing("/opt/py")))
    }

    @Test("SQUAD_ENGINE absente")
    func missingEngineVariable() {
        let result = EngineLocation.resolve(
            resourceURL: nil,
            environment: ["SQUAD_PYTHON": "/opt/py"],
            fileExists: existing("/opt/py")
        )
        #expect(result == .failure(.missing("SQUAD_ENGINE")))
    }

    @Test("chemin du moteur inexistant")
    func missingEnginePath() {
        let result = EngineLocation.resolve(
            resourceURL: nil,
            environment: ["SQUAD_PYTHON": "/opt/py", "SQUAD_ENGINE": "/opt/engine"],
            fileExists: existing("/opt/py")
        )
        #expect(result == .failure(.missing("/opt/engine")))
    }
}
