import SwiftUI

struct InspectorView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch workspace.inspectorSelection {
                case .action(let id):
                    if let action = workspace.actions[id] {
                        actionInspector(id: id, action: action)
                    } else {
                        projectSummaryInspector
                    }
                case .work(let id):
                    if let task = workspace.status?.tasks[id] {
                        workInspector(task)
                    } else {
                        projectSummaryInspector
                    }
                case .approval(let id):
                    if let approval = workspace.status?.approvals[id] {
                        approvalInspector(approval)
                    } else {
                        projectSummaryInspector
                    }
                case .agent(let id):
                    if let agent = workspace.status?.agents[id] {
                        agentInspector(id: id, agent: agent)
                    } else {
                        projectSummaryInspector
                    }
                case nil:
                    projectSummaryInspector
                }
            }
            .padding(16)
        }
        .outbuildScrollEdge()
    }

    private func actionInspector(id: String, action: OpenAction) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            inspectorHeader(kicker: "ACTION OBLIGATION", title: action.subject, status: action.status)

            MonospaceCopyRow(title: "Action ID", value: id, onCopy: workspace.copyToClipboard)
            MonospaceCopyRow(title: "Sender", value: action.from, onCopy: workspace.copyToClipboard)

            Divider().overlay(OutBuildTheme.hairline)

            if action.status == "PENDING" {
                Button {
                    Task { await workspace.acknowledge(id) }
                } label: {
                    Label("Sign & Acknowledge", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .outbuildGlassButton(prominent: true)
                .disabled(!workspace.canAcknowledge)

                if !workspace.canAcknowledge {
                    Text("Select a verified local profile in the toolbar to sign this acknowledgement.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Label("This action has already been acknowledged.", systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(OutBuildTheme.verified)
            }
        }
    }

    private func workInspector(_ task: WorkItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            inspectorHeader(kicker: "WORK ITEM", title: task.title, status: task.status)

            MonospaceCopyRow(title: "Task ID", value: task.id, onCopy: workspace.copyToClipboard)
            MonospaceCopyRow(title: "Owner", value: task.owner ?? "Unassigned", onCopy: workspace.copyToClipboard)
            MonospaceCopyRow(
                title: "CLI Inspect Command",
                value: "ob task show --id \(task.id)",
                onCopy: workspace.copyToClipboard
            )
        }
    }

    private func approvalInspector(_ approval: Approval) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            inspectorHeader(kicker: "APPROVAL GATE", title: approval.action, status: approval.status)

            MonospaceCopyRow(title: "Approval ID", value: approval.id, onCopy: workspace.copyToClipboard)
            MonospaceCopyRow(title: "Required Tier", value: approval.tier, onCopy: workspace.copyToClipboard)

            if approval.status == "PENDING" {
                Divider().overlay(OutBuildTheme.hairline)
                MonospaceCopyRow(
                    title: "CLI Approve Command",
                    value: "ob approval approve --id \(approval.id)",
                    onCopy: workspace.copyToClipboard
                )
                Text("Elevated approvals use your passphrase-protected signing key in the CLI or TUI.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func agentInspector(id: String, agent: Agent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            inspectorHeader(kicker: "PARTICIPANT", title: agent.display_name, status: agent.status)

            MonospaceCopyRow(title: "Principal ID", value: id, onCopy: workspace.copyToClipboard)

            if let matchingProfile = workspace.profiles.first(where: { $0.actor == id }) {
                Divider().overlay(OutBuildTheme.hairline)
                Button {
                    Task { await workspace.selectProfile(matchingProfile.id) }
                } label: {
                    Label(
                        workspace.selectedProfile?.id == matchingProfile.id
                            ? "Active Signing Profile"
                            : "Switch to \(matchingProfile.actor)",
                        systemImage: "key.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .outbuildGlassButton(prominent: workspace.selectedProfile?.id != matchingProfile.id)
                .disabled(workspace.selectedProfile?.id == matchingProfile.id || workspace.busy)
            }
        }
    }

    private var projectSummaryInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("INSPECTOR")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(1.1)
                .foregroundStyle(.secondary)

            if let status = workspace.status {
                Text(workspace.project?.lastPathComponent ?? "OutBuild")
                    .font(.headline)

                StatusPill(
                    label: status.integrity.verified ? "VERIFIED · \(status.integrity.connectivity)" : status.integrity.connectivity,
                    icon: status.integrity.verified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                    tint: status.integrity.verified ? OutBuildTheme.verified : OutBuildTheme.caution
                )

                MonospaceCopyRow(title: "Active Identity", value: status.acting_as.actor, onCopy: workspace.copyToClipboard)
                MonospaceCopyRow(title: "Project Root", value: status.acting_as.project_root, onCopy: workspace.copyToClipboard)
                MonospaceCopyRow(title: "Events in View", value: "\(status.integrity.event_count)", onCopy: workspace.copyToClipboard)

                if let receipt = workspace.lastReceipt {
                    Divider().overlay(OutBuildTheme.hairline)
                    Text("LAST SIGNED RECEIPT")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(OutBuildTheme.verified)
                    Text("Signed by \(receipt.actor) at event #\(receipt.sequence)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider().overlay(OutBuildTheme.hairline)
                Text("Select any action, work item, approval, or participant to inspect details.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Open an OutBuild project to inspect workspace metadata, actions, and signed receipts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func inspectorHeader(kicker: String, title: String, status: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kicker)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.1)
                .foregroundStyle(OutBuildTheme.signal)
            Text(title)
                .font(.headline)
                .textSelection(.enabled)
            StatusPill.forStatus(status)
        }
    }
}
