import AppKit
import SquadKit
import SwiftUI

/// Bouton Quitter façon élément de menu : texte à gauche, raccourci ⌘Q en couleur secondaire à droite.
struct QuitRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(Copy.quitApp)
                Spacer()
                Text("⌘Q")
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("q", modifiers: .command)
    }
}

/// Bouton de copie : icône de copie, coche pendant 1,5 s. Copie `value` dans le presse-papiers ; désactivé si vide.
struct CopyButton: View {
    let value: String
    let help: String
    @State private var copied = false

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(value, forType: .string)
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .disabled(value.isEmpty)
        .help(help)
        .task(id: copied) {
            guard copied else {
                return
            }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// Endpoint, avec une icône de copie alignée sur sa ligne.
struct EndpointRow: View {
    let text: String
    let endpoint: String

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            InfoRow(label: Copy.endpoint, value: text, monospaced: true)
            CopyButton(value: endpoint, help: Copy.copyEndpoint)
        }
    }
}
