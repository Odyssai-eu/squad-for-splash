import SquadKit
import SwiftUI

/// Valeurs affichées par la section « Réglages ». Aucune référence à un objet observable.
public struct SettingsPanel: Sendable, Equatable {
    public var launchAtLogin: LoginItemStatus
    /// `error` ou `wait`, tel que le moteur le rend.
    public var whenDown: String
    /// Nil quand le réglage n'a pas de sens ici (replica, pas de recette).
    public var batch: BatchSetting?
    public var lastError: String?
    /// Le serveur ne répond pas à la dernière lecture.
    public var isUnreachable: Bool

    public init(
        launchAtLogin: LoginItemStatus = .disabled,
        whenDown: String = "error",
        batch: BatchSetting? = nil,
        lastError: String? = nil,
        isUnreachable: Bool = false
    ) {
        self.launchAtLogin = launchAtLogin
        self.whenDown = whenDown
        self.batch = batch
        self.lastError = lastError
        self.isUnreachable = isUnreachable
    }
}

/// Section « Réglages » du tableau de bord, toujours visible. Chaque réglage reflète la valeur reçue, jamais un
/// état local.
struct SettingsSection: View {
    let panel: SettingsPanel
    /// Choix de langue affiché, et son changement : c'est un réglage de l'app, pas du moteur.
    let language: Language
    let onLanguage: (Language) -> Void
    let onLaunchAtLogin: (Bool) -> Void
    let onWhenDown: (String) -> Void
    /// Une commande vers le moteur est en cours : le niveau de batch attend.
    let busy: Bool
    let onBatchLevel: (Int) -> Void
    let licensesAvailable: Bool
    let onOpenLicenses: () -> Void
    let onOpenSource: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            languageRow
            launchRow
            whenDownRow
            if let batch = panel.batch {
                batchRow(batch)
            }
            if let error = panel.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if panel.isUnreachable {
                Text(Copy.engineUnreachable)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LegalRow(
                licensesAvailable: licensesAvailable,
                onOpenLicenses: onOpenLicenses,
                onOpenSource: onOpenSource
            )
            .padding(.top, 4)
        }
    }

    /// Choix de la langue de l'interface : « Système », « Français » ou « English ».
    private var languageRow: some View {
        HStack(spacing: 8) {
            Text(Copy.languageTitle)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker(Copy.languageTitle, selection: Binding(get: { language }, set: { onLanguage($0) })) {
                Text(Copy.languageSystem).tag(Language.system)
                Text(Copy.languageFrench).tag(Language.fr)
                Text(Copy.languageEnglish).tag(Language.en)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
    }

    private var launchRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingToggle(
                title: Copy.launchAtLogin,
                isOn: panel.launchAtLogin == .enabled,
                enabled: panel.launchAtLogin != .unavailable,
                onChange: onLaunchAtLogin
            )
            if let help = Self.loginText(panel.launchAtLogin) {
                Text(help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// « Si Splash est indisponible » : afficher une erreur ou attendre. Le moteur demande un redémarrage :
    /// il est fait par l'appelant.
    private var whenDownRow: some View {
        HStack(spacing: 8) {
            Text(Copy.whenDown)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker(Copy.whenDown, selection: Binding(get: { panel.whenDown }, set: { onWhenDown($0) })) {
                Text(Copy.whenDownError).tag("error")
                Text(Copy.whenDownWait).tag("wait")
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
    }

    /// Niveau de batch continu, et ce que Splash fait vraiment tourner quand la mémoire en permet moins.
    private func batchRow(_ batch: BatchSetting) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(Copy.batchTitle)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Picker(Copy.batchTitle, selection: Binding(get: { batch.level }, set: { onBatchLevel($0) })) {
                    ForEach(Recipe.batchLevels, id: \.self) { level in
                        Text(Copy.batchLevel(level)).tag(level)
                    }
                    if !Recipe.batchLevels.contains(batch.level) {
                        Text(String(batch.level)).tag(batch.level)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                .disabled(busy)
            }
            Text(batch.isLimited ? Copy.batchLimited(batch.running ?? 1) : Copy.batchHelp)
                .font(.caption)
                .foregroundStyle(batch.isLimited ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Texte d'aide du lancement au démarrage, selon le statut rendu par le système.
    static func loginText(_ status: LoginItemStatus) -> String? {
        switch status {
        case .requiresApproval: Copy.loginNeedsApproval
        case .unavailable: Copy.availableInInstalledApp
        case .enabled, .disabled: nil
        }
    }
}

/// Tout en bas de « Réglages » : liens vers les licences (Squad en Apache 2.0, puis Python) et le code source.
/// « Licences » est désactivé tant que le fichier LICENSES.txt n'est pas dans l'app.
struct LegalRow: View {
    let licensesAvailable: Bool
    let onOpenLicenses: () -> Void
    let onOpenSource: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(Copy.licensesAndSources)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(Copy.licenses, action: onOpenLicenses)
                    .buttonStyle(.link)
                    .disabled(!licensesAvailable)
                    .help(licensesAvailable ? Copy.openLicenses : Copy.availableInInstalledApp)
                Button(Copy.sourceCode, action: onOpenSource)
                    .buttonStyle(.link)
                    .help(Copy.openRepository)
            }
            .controlSize(.small)
            Text(Copy.projectLicense)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Une ligne « libellé — interrupteur natif », interrupteur aligné à droite. Reflète `isOn`.
struct SettingToggle: View {
    let title: String
    let isOn: Bool
    var enabled = true
    let onChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout)
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(title, isOn: Binding(get: { isOn }, set: { onChange($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!enabled)
        }
    }
}
