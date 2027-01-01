import SwiftUI

/// Full-width governance approvals queue (`approval list`, `show`, `request`, `reject`, and elevated `approve`).
struct ApprovalsView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case pending = "Pending"
        case all = "All"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var rejecting: DetailedApproval?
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
            PageHeading("Approvals", "Check the requester and affected scope before signing.")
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
            }
            .outbuildBar()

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
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(approvals) { ap in
                                approvalRow(ap).id(ap.id)
                                Hairline().padding(.leading, OutBuildMetrics.gutter)
                            }
                        }
                    }
                    .outbuildScrollEdge()
                    .onChange(of: approvals.map(\.id), initial: true) {
                        if let id = workspace.selectedApprovalID { reader.scrollTo(id, anchor: .center) }
                    }
                    .onChange(of: workspace.selectedApprovalID) {
                        if let id = workspace.selectedApprovalID { reader.scrollTo(id, anchor: .center) }
                    }
                }
            }
        }
        .background(OutBuildTheme.windowCanvas)
        .onChange(of: workspace.selectedApprovalID, initial: true) {
            if let id = workspace.selectedApprovalID, workspace.allApprovals.contains(where: { $0.id == id && $0.status != "PENDING" }) { filter = .all }
        }
        .alert("Reject approval?", isPresented: Binding(get: { rejecting != nil }, set: { if !$0 { rejecting = nil } }), presenting: rejecting) { request in
            Button("Reject", role: .destructive) { Task { _ = await workspace.rejectApproval(id: request.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.action + " · " + $0.id) }
    }

    private func approvalRow(_ ap: DetailedApproval) -> some View {
        let selected = workspace.selectedApprovalID == ap.id
        return HStack(alignment: .center, spacing: 14) {
            ProviderMark(actor: ap.requester ?? "")
            StatusGlyph(status: ap.status, size: 13)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(ap.action)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ap.tier.capitalized)
                        .font(.system(size: 11))
                        .foregroundStyle(ap.tier == "HUMAN" ? OutBuildTheme.caution : .secondary)
                }

                Text(ap.reason ?? "Requested by \(ap.requester ?? "agent")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !ap.affectedList.isEmpty {
                    Text(ap.affectedList.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
                }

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
                AskAgentButton(workspace, about: .approval(ap))
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Ask OutBuild Agent about this request")
                VStack(spacing: 8) {
                    Button("Reject…") { rejecting = ap }
                    .controlSize(.small)
                    .disabled(!workspace.canMutate)

                    Button("Approve…") {
                        workspace.promptElevated(SigningRequest(
                            title: "Approve \(ap.action)",
                            summary: ap.reason ?? "Approve \(ap.tier) governance request \(ap.id).",
                            impact: "Authorizes \(ap.requester ?? "requester") to execute \(ap.action).",
                            command: ["approval", "approve", "--id", ap.id],
                            action: "approval.approve", target: ap.id
                        ))
                    }
                    .outbuildGlassButton(prominent: true)
                    .disabled(!workspace.canMutate)
                    .controlSize(.small)
                    .guideSpot(.approval(ap.id), in: workspace, edge: .leading)
                }
            } else {
                Text(ap.status.capitalized)
                    .font(.system(size: 12))
                    .foregroundStyle(OutBuildTheme.statusColor(ap.status))
            }
        }
        .padding(.horizontal, OutBuildMetrics.gutter)
        .padding(.vertical, 12)
        .background(selected ? OutBuildTheme.selectionFill : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selectedApprovalID = ap.id
            workspace.showInspector = true
        }
    }
}
