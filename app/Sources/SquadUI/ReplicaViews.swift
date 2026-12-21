import SquadKit
import SwiftUI

/// Valeurs affichées par l'onglet « Grappe ». Aucune référence à un objet observable : la vue ne lit que ceci.
public struct ClusterPanel: Sendable, Equatable {
    /// `master` ou `replica`.
    public var role: String
    /// Nom de la grappe ; vide quand il n'y en a pas.
    public var cluster: String
    /// Replicas vus par le master.
    public var rows: [ReplicaRow]
    /// Message de la dernière action échouée.
    public var lastError: String?

    public init(
        role: String = "",
        cluster: String = "",
        rows: [ReplicaRow] = [],
        lastError: String? = nil
    ) {
        self.role = role
        self.cluster = cluster
        self.rows = rows
        self.lastError = lastError
    }
}

/// Contenu de l'onglet « Grappe » : rôle, nom de la grappe, puis la liste des replicas sur un master,
/// ou la phrase de suivi sur un replica.
struct ClusterSection: View {
    let panel: ClusterPanel
    let onSave: (String, String) -> Void

    @State private var role: String
    @State private var cluster: String

    init(panel: ClusterPanel, onSave: @escaping (String, String) -> Void) {
        self.panel = panel
        self.onSave = onSave
        _role = State(initialValue: panel.role)
        _cluster = State(initialValue: panel.cluster)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            roleRow
            clusterRow
            HStack {
                Spacer()
                Button(Copy.save) {
                    onSave(role, cluster)
                }
                .controlSize(.small)
                .disabled(role == panel.role && cluster == panel.cluster)
            }
            if panel.role == "master" {
                replicasBlock
            } else if panel.role == "replica" {
                Text(Copy.replicaFollowsMaster)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = panel.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var roleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Copy.role)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Picker(Copy.role, selection: $role) {
                Text(Copy.master).tag("master")
                Text(Copy.replica).tag("replica")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
        }
    }

    private var clusterRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Copy.cluster)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            TextField(Copy.cluster, text: $cluster)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            Text(Copy.clusterHelp)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var replicasBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Copy.replicas)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            if panel.rows.isEmpty {
                Text(Copy.replicaNone)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(panel.rows) { row in
                    ReplicaRowView(row: row)
                }
            }
        }
    }
}

/// Bandeau orange « Redémarrage du moteur nécessaire » avec son bouton.
struct RestartBanner: View {
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(Copy.restartNeeded)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(Copy.restart, action: action)
                .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.15)))
    }
}

extension ReplicaRow.Tone {
    var color: Color {
        switch self {
        case .ok: .green
        case .progress: .orange
        case .warning: .yellow
        case .error: .red
        case .idle: .gray
        }
    }
}

/// Une ligne de replica : pastille, nom, statut, détail.
struct ReplicaRowView: View {
    let row: ReplicaRow

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(row.tone.color)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.caption.bold())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(row.statusText)
                    .font(.caption)
                    .foregroundStyle(row.tone == .error ? Color.red : Color.primary)
                    .lineLimit(2)
                if !row.detailText.isEmpty {
                    Text(row.detailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
