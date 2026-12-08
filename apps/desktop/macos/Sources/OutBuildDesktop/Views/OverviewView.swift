import SwiftUI

struct OverviewView: View {
    @ObservedObject var workspace: Workspace
    let status: ProjectStatus
    let onNavigate: (WorkspaceSection) -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBanner

                LazyVGrid(columns: columns, spacing: 12) {
                    metricCard(
                        title: "Open Actions",
                        value: workspace.pendingActionCount,
                        subtitle: "\(workspace.actions.count) total in view",
                        icon: "tray.full",
                        tint: workspace.pendingActionCount > 0 ? OutBuildTheme.signal : OutBuildTheme.verified,
                        destination: .actions
                    )
                    metricCard(
                        title: "Active Work",
                        value: workspace.activeWorkCount,
                        subtitle: "\(workspace.sortedTasks.count) unarchived tasks",
                        icon: "checklist",
                        tint: OutBuildTheme.signal,
                        destination: .work
                    )
                    metricCard(
                        title: "Pending Approvals",
                        value: workspace.pendingApprovals.count,
                        subtitle: workspace.pendingApprovals.isEmpty ? "All clear" : "Awaiting sign-off",
                        icon: "checkmark.shield",
                        tint: workspace.pendingApprovals.isEmpty ? OutBuildTheme.verified : OutBuildTheme.caution,
                        destination: .approvals
                    )
                    metricCard(
                        title: "Signed Events",
                        value: Int(status.integrity.event_count),
                        subtitle: status.integrity.verified ? "Chain verified" : "Verification needed",
                        icon: "link",
                        tint: status.integrity.verified ? OutBuildTheme.verified : OutBuildTheme.halted,
                        destination: .history
                    )
                }

                participantsSection

                quickActionsBar
            }
            .padding(24)
        }
        .background(OutBuildTheme.canvas)
        .outbuildScrollEdge()
    }

    private var headerBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                OutwardFrameMark(size: 32, animated: true, showTile: true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(workspace.project?.lastPathComponent ?? "OutBuild Project")
                        .font(.title2.weight(.semibold))
                    Text(status.acting_as.project_root)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                HStack(spacing: 8) {
                    StatusPill.forStatus(status.integrity.connectivity)
                    StatusPill(
                        label: status.integrity.verified ? "VERIFIED" : "UNVERIFIED",
                        icon: status.integrity.verified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        tint: status.integrity.verified ? OutBuildTheme.verified : OutBuildTheme.halted
                    )
                }
            }

            Divider().overlay(OutBuildTheme.hairline)

            HStack(spacing: 16) {
                Label {
                    if let profile = workspace.selectedProfile {
                        Text("Acting as **\(profile.actor)** (signed writes enabled)")
                    } else {
                        Text("Viewing as **\(status.acting_as.actor)** · Read-only (choose a profile in the toolbar to sign actions)")
                    }
                } icon: {
                    Image(systemName: workspace.isReadOnly ? "eye" : "key.fill")
                        .foregroundStyle(workspace.isReadOnly ? Color.secondary : OutBuildTheme.signal)
                }
                .font(.callout)

                Spacer()

                if let refreshed = workspace.lastRefreshedAt {
                    Text("Synced \(refreshed, style: .time)")
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .outbuildCard(padding: 16)
    }

    private func metricCard(
        title: String,
        value: Int,
        subtitle: String,
        icon: String,
        tint: Color,
        destination: WorkspaceSection
    ) -> some View {
        Button {
            onNavigate(destination)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.subheadline)
                        .foregroundStyle(tint)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text("\(value)")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .outbuildCard(padding: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(value), \(subtitle)")
    }

    private var participantsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("REGISTERED PARTICIPANTS")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(workspace.sortedAgents.count)")
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(Array(workspace.sortedAgents.enumerated()), id: \.element.id) { idx, agent in
                    Button {
                        workspace.inspectorSelection = .agent(agent.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: agent.id == status.acting_as.actor ? "person.crop.circle.fill" : "cpu")
                                .foregroundStyle(agent.status == "ACTIVE" ? OutBuildTheme.signal : .secondary)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(agent.displayName)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    if agent.id == status.acting_as.actor {
                                        Text("YOU")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(OutBuildTheme.signal)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(OutBuildTheme.signal.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(agent.id)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()
                            StatusPill.forStatus(agent.status)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < workspace.sortedAgents.count - 1 {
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
    }

    private var quickActionsBar: some View {
        HStack(spacing: 10) {
            Button {
                Task { await workspace.verify() }
            } label: {
                Label("Verify Signed History", systemImage: "checkmark.shield")
            }
            .outbuildGlassButton(prominent: false)
            .disabled(workspace.busy)

            Button {
                workspace.revealProjectInFinder()
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .outbuildGlassButton(prominent: false)

            Spacer()
        }
    }
}
