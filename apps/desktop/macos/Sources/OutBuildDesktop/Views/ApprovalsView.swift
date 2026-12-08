import SwiftUI

struct ApprovalsView: View {
    @ObservedObject var workspace: Workspace

    private var pending: [Approval] {
        filterList(workspace.pendingApprovals)
    }

    private var resolved: [Approval] {
        filterList(workspace.sortedApprovals.filter { $0.status != "PENDING" })
    }

    private func filterList(_ items: [Approval]) -> [Approval] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.action.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || $0.tier.localizedCaseInsensitiveContains(q)
                || $0.status.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        if pending.isEmpty && resolved.isEmpty {
            ContentUnavailableView(
                "No approvals recorded",
                systemImage: "checkmark.shield",
                description: Text("Elevated operations that stop for your approval appear here.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OutBuildTheme.canvas)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    governanceNotice

                    if !pending.isEmpty {
                        approvalGroup(title: "PENDING SIGN-OFF", items: pending)
                    }

                    if !resolved.isEmpty {
                        approvalGroup(title: "RESOLVED DECISIONS", items: resolved)
                    }
                }
                .padding(24)
            }
            .background(OutBuildTheme.canvas)
            .outbuildScrollEdge()
        }
    }

    private var governanceNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(OutBuildTheme.signal)
                .padding(.top, 1)
            Text("Elevated approvals stay bound to your passphrase-protected signing key in the CLI or TUI. Select any pending approval to inspect it or copy the exact approval command.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .outbuildCard(padding: 12)
    }

    private func approvalGroup(title: String, items: [Approval]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count)")
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, approval in
                    let isSelected = workspace.inspectorSelection == .approval(approval.id)
                    HStack(spacing: 12) {
                        Button {
                            workspace.inspectorSelection = .approval(approval.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(approval.action)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                HStack(spacing: 8) {
                                    Text(approval.id)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text("·")
                                        .foregroundStyle(.tertiary)
                                    Text("Tier: \(approval.tier)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        StatusPill.forStatus(approval.status)

                        if approval.status == "PENDING" {
                            Button {
                                workspace.copyToClipboard("ob approval approve --id \(approval.id)", label: "approval command")
                            } label: {
                                Label("Copy CLI", systemImage: "terminal")
                            }
                            .outbuildGlassButton(prominent: false)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(isSelected ? OutBuildTheme.hover : Color.clear)

                    if idx < items.count - 1 {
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
}
