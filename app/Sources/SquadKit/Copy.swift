import Foundation
import os

/// Table des textes de l'interface. Chaque texte a sa paire (français, anglais) au même endroit ; `t` rend la
/// langue courante. Les textes à paramètre sont des fonctions. Les symboles purs (s, min, tok/s, %, ⌘Q) restent
/// en dur ailleurs : ils sont identiques dans les deux langues.
public enum Copy {
    /// Langue de l'app, écrite par `LanguageStore` et lue à chaque rendu. Protégée par un verrou : lue depuis
    /// n'importe quel fil (moteur), écrite depuis le menu.
    private static let appLanguage = OSAllocatedUnfairLock(initialState: Language.fr)

    /// Langue fixée pour la tâche courante, prioritaire sur celle de l'app. Réservée aux tests : une tâche de test
    /// qui la fixe ne voit pas les autres tests, même en parallèle.
    @TaskLocal public static var pinnedLanguage: Language?

    /// Langue effective, `fr` ou `en`.
    public static var language: Language {
        if let pinnedLanguage {
            return pinnedLanguage
        }
        return appLanguage.withLock { $0 }
    }

    /// Fixe la langue de l'app. Appelé par `LanguageStore`, jamais par une vue.
    public static func setLanguage(_ language: Language) {
        appLanguage.withLock { $0 = language }
    }

    /// Texte de la langue courante.
    public static func t(_ fr: String, _ en: String) -> String {
        language == .fr ? fr : en
    }

    // MARK: - Commun

    public static var appName: String { t("Squad for Splash", "Squad for Splash") }
    public static var ok: String { t("OK", "OK") }
    public static var cancel: String { t("Annuler", "Cancel") }
    public static var save: String { t("Enregistrer", "Save") }
    public static var none: String { t("Aucune", "None") }
    public static var role: String { t("Rôle", "Role") }
    public static var master: String { t("Master", "Master") }
    public static var replica: String { t("Replica", "Replica") }
    public static var replicas: String { t("Replicas", "Replicas") }
    public static var endpoint: String { t("Endpoint", "Endpoint") }
    public static var queue: String { t("File", "Queue") }
    public static var model: String { t("Modèle", "Model") }
    public static var cluster: String { t("Grappe", "Cluster") }
    public static var splash: String { t("Splash", "Splash") }
    public static var install: String { t("Installation", "Install") }
    public static var version: String { t("Version", "Version") }
    public static var port: String { t("Port", "Port") }
    public static var splashPort: String { t("Port Splash", "Splash port") }
    public static var copyEndpoint: String { t("Copier l'endpoint", "Copy endpoint") }
    public static var copyValue: String { t("Copier la valeur", "Copy value") }
    public static var loading: String { t("Chargement…", "Loading…") }
    public static var error: String { t("Erreur", "Error") }
    public static var ready: String { t("Prêt", "Ready") }
    public static var unknownState: String { t("État inconnu", "Unknown state") }
    /// Unité de taille, en gibioctets et en décimal : « Go », « GB ».
    public static var gigabyte: String { t("Go", "GB") }
    /// Séparateur décimal des nombres affichés : « 31,5 » ou « 31.5 ».
    public static var decimalSeparator: String { t(",", ".") }
    /// Séparateur de milliers : espace fine insécable en français, virgule en anglais.
    public static var thousandsSeparator: String { t("\u{202F}", ",") }

    // MARK: - Moteur et état

    public static var engineUnreachable: String { t("Moteur injoignable", "Engine unreachable") }
    public static var engineStopped: String { t("Arrêté", "Stopped") }
    public static var engineStarting: String { t("Démarrage…", "Starting…") }
    public static var engineRunning: String { t("En service", "Running") }
    public static var engineRestarting: String { t("Redémarrage…", "Restarting…") }
    public static var engineFailed: String { t("En panne", "Failed") }
    public static var stoppedWithoutMessage: String {
        t("Le serveur s'est arrêté sans message d'erreur.", "The engine stopped without an error message.")
    }
    public static var engineDidNotRestart: String {
        t("Le moteur ne répond pas après le redémarrage", "The engine does not respond after restart")
    }
    public static var restartEngine: String { t("Relancer le serveur", "Restart engine") }
    public static var restart: String { t("Redémarrer", "Restart") }
    public static var restartNeeded: String { t("Redémarrage du moteur nécessaire", "Engine restart required") }
    public static var engineRestarted: String { t("Le moteur a redémarré.", "The engine restarted.") }
    public static var noState: String {
        t("Le moteur n'a pas encore répondu.", "The engine has not responded yet.")
    }

    public static func queueText(_ value: String) -> String {
        t("File : \(value)", "Queue: \(value)")
    }

    public static func engineNotFound(_ what: String) -> String {
        t("Moteur introuvable : \(what)", "Engine not found: \(what)")
    }

    public static func couldNotStart(_ reason: String) -> String {
        t("Impossible de lancer le serveur : \(reason)", "Could not start the engine: \(reason)")
    }

    public static func httpError(_ status: Int) -> String {
        t("Erreur HTTP \(status)", "HTTP error \(status)")
    }

    public static func errorWith(_ message: String) -> String {
        t("Erreur : \(message)", "Error: \(message)")
    }

    // MARK: - Splash

    public static var splashStopped: String { t("Splash arrêté", "Splash stopped") }
    public static var splashStarting: String { t("Démarrage de Splash…", "Starting Splash…") }
    public static var splashDownloading: String { t("Téléchargement…", "Downloading…") }
    public static var installing: String { t("Installation…", "Installing…") }
    public static var installed: String { t("Installé", "Installed") }
    public static var installSplash: String { t("Installer Splash", "Install Splash") }
    public static var updateSplash: String { t("Mettre à jour Splash", "Update Splash") }
    public static var splashVersion: String { t("Version de Splash", "Splash version") }
    public static var loadModel: String { t("Charger le modèle", "Load model") }
    public static var unloadModel: String { t("Décharger le modèle", "Unload model") }
    public static var installBusy: String {
        t("Une opération Splash est déjà en cours.", "A Splash operation is already running.")
    }
    public static var noRecipe: String { t("Aucune recette configurée.", "No recipe configured.") }
    public static var noRecipeDetail: String {
        t("Choisissez un modèle avant de démarrer Splash.", "Choose a model before starting Splash.")
    }
    /// Emplacement de Splash : « Emplacement ».
    public static var splashLocation: String { t("Emplacement", "Location") }
    /// Phase de Splash : « Phase ».
    public static var splashPhase: String { t("Phase", "Phase") }
    /// Nombre de redémarrages automatiques : « Redémarrages ».
    public static var splashRestarts: String { t("Redémarrages", "Restarts") }
    /// Splash n'est pas installé : « Splash introuvable ».
    public static var splashNotFound: String { t("Splash introuvable", "Splash not found") }
    /// Bloc de la recette : « Recette ».
    public static var recipe: String { t("Recette", "Recipe") }
    /// Options passées à Splash : « Options de service ».
    public static var serveOptions: String { t("Options de service", "Serve options") }
    public static var serveHelp: String {
        t("Une option par ligne, ou séparées par des espaces.", "One option per line, or separated by spaces.")
    }

    public static func downloadingPercent(_ percent: String) -> String {
        t("Téléchargement \(percent) %", "Downloading \(percent) %")
    }

    // MARK: - Tableau de bord

    public static var sectionOverview: String { t("Vue d'ensemble", "Overview") }
    public static var sectionSplash: String { t("Splash", "Splash") }
    public static var sectionCluster: String { t("Grappe", "Cluster") }
    public static var sectionSettings: String { t("Réglages", "Settings") }
    public static var settingsUnavailable: String {
        t("Réglages indisponibles : le moteur n'a pas encore répondu.",
          "Settings unavailable: the engine has not responded yet.")
    }
    public static var quitApp: String { t("Quitter Squad for Splash", "Quit Squad for Splash") }
    public static var openDashboard: String { t("Tableau de bord…", "Dashboard…") }
    /// État du moteur, ligne de la vue d'ensemble.
    public static var engineStatus: String { t("Moteur", "Engine") }
    /// Liste des nœuds du pool : « Nœuds du pool ».
    public static var poolNodes: String { t("Nœuds du pool", "Pool nodes") }
    public static var noNodes: String { t("Aucun nœud", "No node") }
    public static var nodeSlots: String { t("Emplacements", "Slots") }
    public static var nodeInflight: String { t("En cours", "In flight") }
    public static var nodeServed: String { t("Servies", "Served") }
    public static var nodeFailed: String { t("Échouées", "Failed") }

    /// « 2 nœuds prêts sur 2 » ; au singulier, « 1 nœud prêt sur 2 ».
    public static func readyNodes(_ ready: Int, _ total: Int) -> String {
        if ready == 1 {
            return t("1 nœud prêt sur \(total)", "1 ready node of \(total)")
        }
        return t("\(ready) nœuds prêts sur \(total)", "\(ready) ready nodes of \(total)")
    }

    // MARK: - Grappe

    public static var replicaNone: String { t("Aucun replica", "No replica") }
    public static var replicaUnreachable: String { t("Injoignable", "Unreachable") }
    public static var replicaOK: String { t("OK", "OK") }
    public static var replicaFollowsMaster: String {
        t("Ce Mac suit la recette de son master.", "This Mac follows its master's recipe.")
    }
    public static var clusterHelp: String {
        t("Les replicas de la même grappe se trouvent tout seuls par Bonjour.",
          "Replicas of the same cluster find each other with Bonjour.")
    }

    public static func clusterName(_ name: String) -> String {
        t("Grappe \(name)", "Cluster \(name)")
    }

    public static func replicaQueue(_ queue: Int) -> String {
        t("File \(queue)", "Queue \(queue)")
    }

    // MARK: - Réglages

    public static var languageTitle: String { t("Langue", "Language") }
    public static var languageSystem: String { t("Système", "System") }
    public static var languageFrench: String { t("Français", "Français") }
    public static var languageEnglish: String { t("English", "English") }
    public static var whenDown: String { t("Si Splash est indisponible", "When Splash is unavailable") }
    public static var whenDownError: String { t("Afficher une erreur", "Report an error") }
    public static var whenDownWait: String { t("Attendre", "Wait") }
    public static var batchTitle: String { t("Batch continu", "Continuous batching") }
    public static func batchLevel(_ level: Int) -> String {
        level == 1 ? t("1 (désactivé)", "1 (off)") : String(level)
    }
    public static var batchHelp: String {
        t("Requêtes traitées en même temps par chaque Mac. Le modèle se recharge à chaque changement.",
          "Requests each Mac runs at once. The model reloads on each change.")
    }
    public static func batchLimited(_ running: Int) -> String {
        t("Un Mac au moins n'en fait tourner que \(running) : Splash n'a pas la mémoire pour plus. Réduisez --max-context ou --expert-memory dans la recette.",
          "At least one Mac runs only \(running): Splash has no memory for more. Lower --max-context or --expert-memory in the recipe.")
    }
    public static var notSet: String { t("Non défini", "Not set") }
    public static var launchAtLogin: String { t("Lancer au démarrage du Mac", "Open at login") }
    public static var loginNeedsApproval: String {
        t("À autoriser dans Réglages Système › Général › Ouverture", "Allow in System Settings › General › Login Items")
    }
    public static var availableInInstalledApp: String {
        t("Disponible dans l'app installée", "Available in the installed app")
    }
    public static var availableOnlyInInstalledApp: String {
        t("Disponible seulement dans l'app installée", "Available only in the installed app")
    }
    public static var licensesAndSources: String { t("Licences et sources", "Licenses and sources") }
    public static var licenses: String { t("Licences", "Licenses") }
    public static var openLicenses: String {
        t("Ouvrir la licence de Squad et celle de Python", "Open the licenses of Squad and Python")
    }
    public static var sourceCode: String { t("Code source", "Source code") }
    public static var openRepository: String { t("Ouvrir le dépôt du projet", "Open the project repository") }
    public static var projectLicense: String { t("Licence Apache 2.0", "Apache 2.0 license") }
}
