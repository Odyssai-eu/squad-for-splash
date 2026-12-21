import SquadKit
import SwiftUI

/// Menu de la barre des menus : l'essentiel (nom, état, rôle, modèle, Splash, file, endpoint), le texte d'erreur,
/// le bouton du tableau de bord et Quitter. Tout le reste vit dans la fenêtre « Tableau de bord ».
/// La vue ne lit aucun objet observable : les données arrivent par paramètres, les actions repartent par fermetures.
public struct MenuView: View {
    /// Processus du serveur (démarrage, marche, panne…).
    public var engine: EngineState
    /// Tableau de bord, présent quand le serveur tourne (même si injoignable : `state` est alors nil).
    public var dashboard: Dashboard?
    public var version: String
    /// Ouvre la fenêtre « Tableau de bord ».
    public var onOpenDashboard: () -> Void
    /// Une commande vers le moteur est en cours.
    public var busy: Bool
    /// Message de la dernière action échouée.
    public var actionError: String?
    /// Charge ou décharge le modèle sur ce Mac.
    public var onModel: (ModelAction) -> Void
    /// Relance le serveur (bouton de la panne).
    public var onRestart: () -> Void
    public var onQuit: () -> Void

    public init(
        engine: EngineState,
        dashboard: Dashboard?,
        version: String,
        onOpenDashboard: @escaping () -> Void,
        busy: Bool = false,
        actionError: String? = nil,
        onModel: @escaping (ModelAction) -> Void,
        onRestart: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.engine = engine
        self.dashboard = dashboard
        self.version = version
        self.onOpenDashboard = onOpenDashboard
        self.busy = busy
        self.actionError = actionError
        self.onModel = onModel
        self.onRestart = onRestart
        self.onQuit = onQuit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let dashboard {
                VStack(alignment: .leading, spacing: 6) {
                    InfoRow(label: Copy.role, value: dashboard.roleText)
                    InfoRow(label: Copy.model, value: dashboard.modelText)
                    InfoRow(label: Copy.splash, value: dashboard.splashText)
                    InfoRow(label: Copy.queue, value: dashboard.queueValue)
                    EndpointRow(text: dashboard.endpointText, endpoint: dashboard.endpointText)
                }
                if let action = dashboard.modelAction {
                    Button { onModel(action) } label: {
                        Text(action.title)
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .disabled(busy)
                }
                if let error = actionError ?? dashboard.errorText {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                EngineStatusView(state: engine, onRestart: onRestart)
            }
            Button(action: onOpenDashboard) {
                Text(Copy.openDashboard)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Divider()
            QuitRow(action: onQuit)
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Copy.appName)
                    .font(.headline)
                Spacer()
                Text(version)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if dashboard != nil {
                    PulsingDot(tint: status.tint)
                } else {
                    Image(systemName: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(status.tint)
                }
                Text(status.text)
                    .font(.caption)
            }
        }
    }

    /// Pastille et libellé : ceux du tableau de bord quand il est présent, sinon ceux du processus.
    private var status: (text: String, tint: Color) {
        if let dashboard {
            return (dashboard.statusText, dashboard.health.tint)
        }
        return (engine.label, engine.tint)
    }
}
