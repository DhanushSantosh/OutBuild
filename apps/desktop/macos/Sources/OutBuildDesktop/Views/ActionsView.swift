import SwiftUI

struct ActionsView: View {
    @ObservedObject var workspace: Workspace

    private var filteredActions: [IndexedAction] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return workspace.sortedActions }
        return workspace.sortedActions.filter {
            $0.subject.localizedCaseInsensitiveContains(q)
                || $0.from.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Group {
            if filteredActions.isEmpty {
                ContentUnavailableView(
                    workspace.searchQuery.isEmpty ? "No open actions" : "No matching actions",
                    systemImage: "tray",
                    description: Text(
                        workspace.searchQuery.isEmpty
                            ? "Unresolved ACTION obligations addressed to you appear here."
                            : "Try clearing the search filter."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OutBuildTheme.canvas)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if workspace.isReadOnly && workspace.pendingActionCount > 0 {
                            readOnlyBanner
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(filteredActions.enumerated()), id: \.element.id) { idx, action in
                                actionRow(action)
                                if idx < filteredActions.count - 1 {
                                    Divider().overlay(OutBuildTheme.hairline)
                                }
                            }
                        }
                        .background(OutBuildTheme.surface, in: RoundedRectangle(cornerRadius: OutBuildTheme.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: OutBuildTheme.cardRadius, style: .continuous)
                                .strokeBorder(OutBuildTheme.hairline, lineWidth: 1)
                        )
                    }
                    .padding(24)
                }
                .background(OutBuildTheme.canvas)
                .outbuildScrollEdge()
            }
        }
    }

    private var readOnlyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.horizontal")
                .foregroundStyle(OutBuildTheme.signal)
            Text("Select a local signing profile from the toolbar to acknowledge pending actions.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .outbuildCard(padding: 12)
    }

    private func actionRow(_ action: IndexedAction) -> some View {
        let isSelected = workspace.inspectorSelection == .action(action.id)
        return HStack(alignment: .center, spacing: 14) {
            Button {
                workspace.inspectorSelection = .action(action.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(action.subject)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 8) {
                        Text("from \(action.from)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(action.id)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            StatusPill.forStatus(action.status)

            if action.status == "PENDING" {
                Button("Acknowledge") {
                    Task { await workspace.acknowledge(action.id) }
                }
                .outbuildGlassButton(prominent: true)
                .controlSize(.small)
                .disabled(!workspace.canAcknowledge)
                .help(workspace.canAcknowledge
                    ? "Sign and acknowledge this action with your active profile"
                    : "Choose a verified local signing profile in the toolbar first")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isSelected ? OutBuildTheme.hover : Color.clear)
    }
}
