import SquadKit
import SwiftUI

/// Valeurs affichées par l'onglet « Splash ». Aucune référence à un objet observable : la vue ne lit que ceci.
public struct SplashPanel: Sendable, Equatable {
    /// Emplacement de Splash tel que le moteur le rend ; nil quand il est introuvable.
    public var origin: String?
    /// `absent`, `stopped`, `starting`, `downloading`, `ready` ou `error`.
    public var phase: String
    public var progress: SplashProgress?
    public var restarts: Int
    public var error: String?
    /// `idle`, `installing`, `done` ou `error`.
    public var installPhase: String
    public var installError: String?
    /// Modèle de la recette, vide quand il n'y en a pas.
    public var model: String
    /// Options de service de la recette.
    public var serve: [String]
    /// Le serveur ne répond pas à la dernière lecture.
    public var isUnreachable: Bool

    public init(
        origin: String? = nil,
        phase: String = "absent",
        progress: SplashProgress? = nil,
        restarts: Int = 0,
        error: String? = nil,
        installPhase: String = "idle",
        installError: String? = nil,
        model: String = "",
        serve: [String] = [],
        isUnreachable: Bool = false
    ) {
        self.origin = origin
        self.phase = phase
        self.progress = progress
        self.restarts = restarts
        self.error = error
        self.installPhase = installPhase
        self.installError = installError
        self.model = model
        self.serve = serve
        self.isUnreachable = isUnreachable
    }
}

/// Contenu de l'onglet « Splash » : où il se trouve, sa phase, les boutons d'installation et de marche,
/// puis la recette (modèle et options de service).
struct SplashSection: View {
    let panel: SplashPanel
    /// Une opération Splash ou un enregistrement est en cours : les boutons attendent.
    let busy: Bool
    let onInstall: (String?) -> Void
    let onModel: (ModelAction) -> Void
    let onSaveRecipe: (String, [String]) -> Void

    @State private var model: String
    @State private var serve: String

    init(panel: SplashPanel, busy: Bool, onInstall: @escaping (String?) -> Void,
         onModel: @escaping (ModelAction) -> Void,
         onSaveRecipe: @escaping (String, [String]) -> Void) {
        self.panel = panel
        self.busy = busy
        self.onInstall = onInstall
        self.onModel = onModel
        self.onSaveRecipe = onSaveRecipe
        _model = State(initialValue: panel.model)
        _serve = State(initialValue: panel.serve.joined(separator: "\n"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusBlock
            buttons
            recipeBlock
            if let error = panel.error, !error.isEmpty {
                errorLine(error)
            }
            if let error = panel.installError, !error.isEmpty {
                errorLine(error)
            }
            if panel.isUnreachable {
                Text(Copy.engineUnreachable)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - État

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            InfoRow(label: Copy.splashLocation, value: panel.origin ?? Copy.splashNotFound, monospaced: true)
            InfoRow(label: Copy.splashPhase, value: phaseText(panel.phase))
            if panel.phase == "downloading", let progress = panel.progress {
                ProgressView(value: fraction(progress.percent))
                    .progressViewStyle(.linear)
                Text(Copy.downloadingPercent(String(Int(progress.percent.rounded()))))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            InfoRow(label: Copy.splashRestarts, value: String(panel.restarts))
            InfoRow(label: Copy.install, value: installText(panel.installPhase))
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button(Copy.installSplash) { onInstall(nil) }
                .buttonStyle(.bordered)
                .disabled(busy)
            Button(Copy.updateSplash) { onInstall(nil) }
                .buttonStyle(.bordered)
                .disabled(busy)
            Spacer(minLength: 4)
            if !panel.model.isEmpty {
                let action = ModelAction(splashPhase: panel.phase)
                Button(action.title) { onModel(action) }
                    .buttonStyle(.bordered)
                    .disabled(busy)
            }
        }
        .controlSize(.small)
    }

    // MARK: - Recette

    private var recipeBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Copy.recipe)
                .font(.subheadline.bold())
            HStack(spacing: 8) {
                Text(Copy.model)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)
                TextField(Copy.model, text: $model)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }
            Text(Copy.serveOptions)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $serve)
                .font(.caption.monospaced())
                .frame(height: 120)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                )
            Text(Copy.serveHelp)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(Copy.save) {
                    onSaveRecipe(model, Self.options(serve))
                }
                .controlSize(.small)
                .disabled(busy)
            }
        }
    }

    /// Une option par ligne, ou séparées par des espaces : tout mot isolé est une option.
    static func options(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private func fraction(_ percent: Double) -> Double {
        min(max(percent / 100, 0), 1)
    }

    private func phaseText(_ phase: String) -> String {
        switch phase {
        case "starting": Copy.splashStarting
        case "downloading": Copy.splashDownloading
        case "ready": Copy.ready
        case "error": Copy.error
        case "stopped": Copy.splashStopped
        default: Copy.splashNotFound
        }
    }

    private func installText(_ phase: String) -> String {
        switch phase {
        case "installing": Copy.installing
        case "done": Copy.installed
        case "error": Copy.error
        default: Copy.install
        }
    }

    private func errorLine(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.red)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
