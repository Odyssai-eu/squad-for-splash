import Foundation

/// Licences et sources de l'app. Résolution pure : l'existence d'un fichier passe par `fileExists`, injecté pour les tests.
public enum Legal {
    /// Dépôt des sources de Squad for Splash (licence Apache-2.0).
    public static let sourceURL = URL(string: "https://github.com/Odyssai-eu/squad-for-splash")!

    /// `<resourceURL>/LICENSES.txt` (Apache 2.0 de Squad, puis Python) s'il existe ; nil hors bundle ou quand le fichier manque.
    public static func licensesURL(resourceURL: URL?, fileExists: (String) -> Bool) -> URL? {
        guard let resourceURL else {
            return nil
        }
        let url = resourceURL.appendingPathComponent("LICENSES.txt")
        return fileExists(url.path) ? url : nil
    }
}
