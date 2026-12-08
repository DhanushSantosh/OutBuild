import SwiftUI

struct ApprovalsView: View {
    @ObservedObject var workspace: Workspace

    private var approvals: [DetailedApproval] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return workspace.allApprovals }
        return workspace.allApprovals.filter {
            $0.action.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || ($0.reason?.localizedCaseInsensitiveContains(q) ?? false)
                || $0.status.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedApproval: DetailedApproval? {
        if let id = workspace.selectedApprovalID, let found = approvals.first(where: { $0.id == id }) {
            return found
        }
        return approvals.first
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 270, idealWidth: 320, maxWidth: 400)

            detailPane
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.readingCanvas)
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("GOVERNANCE GATES")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(approvals.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().overlay(OutBuildTheme.hairline)

            if approvals.isEmpty {
                ContentUnavailableView(
                    "No approvals recorded",
                    systemImage: "checkmark.shield",
                    description: Text("Sensitive operations paused for your approval appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(approvals) { item in
                            approvalRow(item, selected: selectedApproval?.id == item.id)
                        }
                    }
                    .padding(8)
                }
                .outbuildScrollEdge()
            }
        }
        .background(OutBuildTheme.listCanvas)
    }

    private func approvalRow(_ item: DetailedApproval, selected: Bool) -> some View {
        Button {
            workspace.selectedApprovalID = item.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(OutBuildTheme.statusColor(item.status))
                        .frame(width: 6.5, height: 6.5)
                    Text(item.tier)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(item.status)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(OutBuildTheme.statusColor(item.status))
                }
                Text(item.action)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(item.id)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? OutBuildTheme.selectionFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let approval = selectedApproval {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                ScopeChip(text: "\(approval.tier) TIER", icon: "lock.shield.fill", tint: OutBuildTheme.statusColor(approval.status))
                                StatusDotLabel(status: approval.status)
                                Spacer()
                                if let seq = approval.updated_sequence ?? approval.created_sequence {
                                    Text("#\(seq)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            Text(approval.action)
                                .font(.system(size: 21, weight: .semibold))
                                .textSelection(.enabled)
                        }

                        if let reason = approval.reason, !reason.isEmpty {
                            Text(reason)
                                .font(.system(size: 14))
                                .lineSpacing(4.5)
                                .foregroundStyle(.primary.opacity(0.9))
                                .textSelection(.enabled)
                        }

                        Divider().overlay(OutBuildTheme.hairline)

                        VStack(spacing: 2) {
                            MetadataFieldRow(label: "Approval ID", value: approval.id, monospaced: true, onCopy: workspace.copyToClipboard)
                            if let requester = approval.requester {
                                MetadataFieldRow(label: "Requested By", value: requester, monospaced: true)
                            }
                            if let approver = approval.approver {
                                MetadataFieldRow(label: "Decided By", value: approver, monospaced: true)
                            }
                            if !approval.affectedList.isEmpty {
                                MetadataFieldRow(label: "Affected", value: approval.affectedList.joined(separator: ", "), monospaced: true)
                            }
                            if let exp = approval.expiresDate {
                                MetadataFieldRow(label: "Expires", value: exp.formatted(date: .abbreviated, time: .shortened))
                            }
                        }

                        if approval.status == "PENDING" {
                            Divider().overlay(OutBuildTheme.hairline)
                            Text("Elevated approval decisions require your passphrase-protected key in the CLI or TUI. Use the quick actions below to copy the exact command.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: 700, alignment: .leading)
                    .padding(.horizontal, 32)
                    .padding(.top, 28)
                    .padding(.bottom, 88)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .outbuildScrollEdge()

                if approval.status == "PENDING" {
                    HStack(spacing: 10) {
                        Button {
                            workspace.copyToClipboard("ob approval approve --id \(approval.id)", label: "approve CLI command")
                        } label: {
                            Label("Copy Approve CLI", systemImage: "terminal")
                        }
                        .outbuildGlassButton(prominent: true)

                        Button {
                            workspace.copyToClipboard("ob approval reject --id \(approval.id)", label: "reject CLI command")
                        } label: {
                            Text("Copy Reject")
                        }
                        .outbuildGlassButton(prominent: false)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .outbuildGlassCapsule(interactive: true)
                    .padding(.bottom, 20)
                }
            }
            .background(OutBuildTheme.readingCanvas)
        } else {
            ContentUnavailableView("Select an approval", systemImage: "checkmark.shield")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OutBuildTheme.readingCanvas)
        }
    }
}
