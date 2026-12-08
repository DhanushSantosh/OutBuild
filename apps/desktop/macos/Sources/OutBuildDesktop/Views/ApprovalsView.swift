import SwiftUI

/// Full-width governance approvals queue (`approval list`, `show`, `request`, `reject`, and elevated `approve`).
struct ApprovalsView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case pending = "Pending"
        case all = "All"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var filter: Filter = .pending

    private var approvals: [DetailedApproval] {
        let base = filter == .pending ? workspace.pendingApprovals : workspace.allApprovals
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.action.localizedCaseInsensitiveContains(q)
                || ($0.reason ?? "").localizedCaseInsensitiveContains(q)
                || ($0.requester ?? "").localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                QuietFilterTabs(
                    options: Filter.allCases,
                    selection: $filter,
                    label: \.rawValue,
                    count: {
                        $0 == .pending ? workspace.pendingApprovals.count : workspace.allApprovals.count
                    }
                )
                Spacer()
                Button("Request Approval") {
                    workspace.activeSheet = .requestApproval
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 11)

            Divider().overlay(OutBuildTheme.hairline)

            if approvals.isEmpty {
                ContentUnavailableView {
                    Label(filter == .pending ? "No Pending Approvals" : "No Approval History", systemImage: "checkmark.shield")
                } description: {
                    Text("Elevated governance gates requested by agents appear here for explicit sign-off.")
                } actions: {
                    if filter == .pending && !workspace.allApprovals.isEmpty {
                        Button("View All (\(workspace.allApprovals.count))") {
                            filter = .all
                        }
                    }
                    Button("Request Approval") {
                        workspace.activeSheet = .requestApproval
                    }
                    .outbuildGlassButton(prominent: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(approvals) { ap in
                            approvalRow(ap)
                            Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                        }
                    }
                }
                .outbuildScrollEdge(.top)
            }
        }
        .background(OutBuildTheme.windowCanvas)
    }

    private func approvalRow(_ ap: DetailedApproval) -> some View {
        let selected = workspace.selectedApprovalID == ap.id
        return HStack(alignment: .center, spacing: 14) {
            StatusGlyph(status: ap.status, size: 13)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(ap.action)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(ap.tier.capitalized)
                        .font(.system(size: 11))
                        .foregroundStyle(ap.tier == "HUMAN" ? OutBuildTheme.caution : .secondary)
                }

                Text(ap.reason ?? "Requested by \(ap.requester ?? "agent")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(ap.id)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    if let req = ap.requester {
                        Text("· by \(req)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    if let exp = ap.expiresDate {
                        Text("· expires \(OutBuildDates.relative(exp))")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if ap.status == "PENDING" {
                HStack(spacing: 8) {
                    Button("Reject") {
                        Task { _ = await workspace.rejectApproval(id: ap.id, reason: "Rejected via OutBuild Desktop") }
                    }
                    .controlSize(.small)
                    .disabled(workspace.busy || workspace.isReadOnly)

                    Button("Approve…") {
                        workspace.promptElevated(
                            title: "Approve \(ap.action)",
                            summary: ap.reason ?? "Approve \(ap.tier) governance request \(ap.id).",
                            impact: "Authorizes \(ap.requester ?? "requester") to execute \(ap.action).",
                            command: ["approval", "approve", "--id", ap.id]
                        )
                    }
                    .outbuildGlassButton(prominent: true)
                    .controlSize(.small)
                }
            } else {
                Text(ap.status.capitalized)
                    .font(.system(size: 12))
                    .foregroundStyle(OutBuildTheme.statusColor(ap.status))
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .background(selected ? OutBuildTheme.selectionFill : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selectedApprovalID = ap.id
            workspace.showInspector = true
        }
    }
}
