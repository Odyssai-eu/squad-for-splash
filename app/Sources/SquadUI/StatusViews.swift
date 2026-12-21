import SquadKit
import SwiftUI

/// Icône de la barre de menus, dessinée à partir du nom SF Symbol.
public struct MenuBarIcon: View {
    public let symbolName: String

    public init(symbolName: String) {
        self.symbolName = symbolName
    }

    public var body: some View {
        Image(systemName: symbolName)
            .accessibilityLabel(Copy.appName)
    }
}

/// Pastille qui pulse pendant qu'une opération tourne. Une animation simple, sans état partagé.
struct PulsingDot: View {
    let tint: Color
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 8, height: 8)
            .opacity(dim ? 0.35 : 1)
            .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: dim)
            .onAppear { dim = true }
            .accessibilityHidden(true)
    }
}

/// Quand le processus ne tourne pas : sa sortie d'erreur et le bouton de relance, s'il est en panne.
public struct EngineStatusView: View {
    public let state: EngineState
    public let onRestart: () -> Void

    public init(state: EngineState, onRestart: @escaping () -> Void) {
        self.state = state
        self.onRestart = onRestart
    }

    public var body: some View {
        if case .failed(let stderr) = state {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.vertical) {
                    Text(stderr)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 120)
                HStack {
                    Button(Copy.restartEngine, action: onRestart)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    Spacer()
                }
            }
        }
    }
}

/// Une ligne « libellé — valeur ». La valeur est tronquée au milieu, avec son texte complet en info-bulle.
struct InfoRow: View {
    let label: String
    let value: String
    var monospaced = false
    /// Largeur de la colonne des libellés ; plus large pour les libellés longs.
    var labelWidth: CGFloat = 64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            Text(value)
                .font(monospaced ? .caption.monospaced() : .caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(value)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension EngineState {
    var label: String {
        switch self {
        case .stopped: Copy.engineStopped
        case .starting: Copy.engineStarting
        case .running: Copy.engineRunning
        case .restarting: Copy.engineRestarting
        case .failed: Copy.engineFailed
        }
    }

    var tint: Color {
        switch self {
        case .stopped: .gray
        case .starting, .restarting: .orange
        case .running: .green
        case .failed: .red
        }
    }
}

extension EngineHealth {
    var tint: Color {
        switch self {
        case .ready: .green
        case .starting, .downloading: .orange
        case .stopped: .gray
        case .unreachable, .error: .red
        }
    }
}
