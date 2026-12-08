import SwiftUI

/// Native macOS right-hand Inspector drawer (`⌘I`).
/// Keeps every main canvas serene by housing IDs, Ed25519 keys, declared lease scopes,
/// delivery evidence, and signed authority receipts here on demand.
struct InspectorPanelView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch workspace.section {
                case .inbox:
                    inboxInspector
                case .work:
                    taskInspector
                case .invocations:
                    invocationInspector
                case .documents:
                    documentInspector
                case .activity:
                    historyInspector
                case .agents:
                    agentsInspector
                case .approvals:
                    approvalInspector
                case .project:
                    projectInspector
                }
            }
            .padding(16)
        }
        .outbuildScrollEdge(.top)
    }

    // MARK: - Inbox Inspector

    @ViewBuilder
    private var inboxInspector: some View {
        if let entry = workspace.allInboxEntries.first(where: { $0.id == workspace.selectedInboxID }) ?? workspace.allInboxEntries.first {
            inspectorSection("Message Details") {
                InspectorRow(label: "Kind", value: entry.kind)
                InspectorRow(label: "Status", value: entry.status)
                InspectorRow(label: "From", value: entry.sender)
                if let date = entry.date {
                    InspectorRow(label: "Posted", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let taskID = entry.taskID, !taskID.isEmpty {
                    InspectorRow(label: "Task", value: taskID, monospaced: true, onCopy: workspace.copyToClipboard)
                }
            }

            switch entry.target {
            case .action(let id), .message(let id):
                if let msg = workspace.inboxMessages[id] ?? workspace.allMessagesMap[id] {
                    inspectorSection("Identifier") {
                        InspectorRow(label: "ID", value: msg.id, monospaced: true, onCopy: workspace.copyToClipboard)
                        if let seq = msg.created_sequence {
                            InspectorRow(label: "Sequence", value: "#\(seq)", monospaced: true)
                        }
                    }
                    if !msg.recipientList.isEmpty {
                        inspectorSection("Recipients") {
                            ForEach(msg.recipientList, id: \.principal) { r in
                                InspectorRow(label: r.principal, value: r.status)
                            }
                        }
                    }
                }
            case .approval(let id):
                if let ap = workspace.allApprovals.first(where: { $0.id == id }) {
                    approvalMetadata(ap)
                }
            }
        } else {
            emptyInspector("Select an inbox item to inspect metadata.")
        }
    }

    // MARK: - Work / Task Inspector

    @ViewBuilder
    private var taskInspector: some View {
        if let task = workspace.allTasks.first(where: { $0.id == workspace.selectedTaskID }) ?? workspace.allTasks.first {
            inspectorSection("Work Item") {
                InspectorRow(label: "ID", value: task.id, monospaced: true, onCopy: workspace.copyToClipboard)
                InspectorRow(label: "Status", value: task.status)
                InspectorRow(label: "Owner", value: task.owner ?? "Unassigned")
                if let risk = task.risk, !risk.isEmpty { InspectorRow(label: "Risk", value: risk) }
                if let handoff = task.handoff_to, !handoff.isEmpty { InspectorRow(label: "Handoff To", value: handoff) }
            }

            inspectorSection("Git & Lease") {
                if let branch = task.branch, !branch.isEmpty {
                    InspectorRow(label: "Branch", value: branch, monospaced: true, onCopy: workspace.copyToClipboard)
                }
                if let repo = task.repository, !repo.isEmpty {
                    InspectorRow(label: "Repository", value: repo, monospaced: true)
                }
                if let wt = task.worktree, !wt.isEmpty {
                    InspectorRow(label: "Worktree", value: wt, monospaced: true, onCopy: workspace.copyToClipboard)
                }
                if let lease = task.activeLeaseDate {
                    InspectorRow(label: "Lease Until", value: lease.formatted(date: .abbreviated, time: .shortened))
                }
                if let ref = task.external_ref, !ref.isEmpty {
                    InspectorRow(label: "External Ref", value: ref, monospaced: true)
                }
                if let seq = task.updated_sequence {
                    InspectorRow(label: "Updated Seq", value: "#\(seq)", monospaced: true)
                }
            }

            if !task.declaredResources.isEmpty {
                inspectorSection("Declared Scope") {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(task.declaredResources, id: \.self) { path in
                            Text(path)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.85))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        } else {
            emptyInspector("Select a task to inspect lease and scope.")
        }
    }

    // MARK: - Invocation Inspector

    @ViewBuilder
    private var invocationInspector: some View {
        if let inv = workspace.allInvocations.first(where: { $0.id == workspace.selectedInvocationID }) ?? workspace.allInvocations.first {
            inspectorSection("Invocation") {
                InspectorRow(label: "ID", value: inv.id, monospaced: true, onCopy: workspace.copyToClipboard)
                InspectorRow(label: "Status", value: inv.status)
                InspectorRow(label: "Target", value: inv.target)
                InspectorRow(label: "Requested By", value: inv.requested_by)
                InspectorRow(label: "Priority", value: inv.priority)
                if let mode = inv.consumer_mode { InspectorRow(label: "Consumer", value: mode) }
                if let rt = inv.runtime_id ?? inv.preferred_runtime_id {
                    InspectorRow(label: "Runtime", value: rt, monospaced: true)
                }
                if let taskID = inv.task_id { InspectorRow(label: "Task", value: taskID, monospaced: true) }
                if let deadline = inv.deadlineDate {
                    InspectorRow(label: "Deadline", value: deadline.formatted(date: .abbreviated, time: .shortened))
                }
            }

            let deliveries = workspace.deliveries(for: inv.id)
            if !deliveries.isEmpty {
                inspectorSection("Delivery Attempts (\(deliveries.count))") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(deliveries) { d in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("Attempt #\(d.attempt)")
                                        .font(.system(size: 12, weight: .medium))
                                    Spacer()
                                    Text(d.status)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(OutBuildTheme.statusColor(d.status))
                                }
                                if let transport = d.transport {
                                    Text("\(transport) · \(d.runtime_id ?? "—")")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                if let err = d.error, !err.isEmpty {
                                    Text(err)
                                        .font(.system(size: 11))
                                        .foregroundStyle(OutBuildTheme.halted)
                                }
                            }
                        }
                    }
                }
            }
        } else {
            emptyInspector("Select an invocation to inspect delivery evidence.")
        }
    }

    // MARK: - Document / Draft / Artifact Inspector

    @ViewBuilder
    private var documentInspector: some View {
        if let doc = workspace.allDocuments.first(where: { $0.id == workspace.selectedDocumentID }) ?? workspace.allDocuments.first {
            inspectorSection("Governed Document") {
                InspectorRow(label: "ID", value: doc.id, monospaced: true, onCopy: workspace.copyToClipboard)
                InspectorRow(label: "Version", value: "v\(doc.version ?? 1)", monospaced: true)
                InspectorRow(label: "Status", value: doc.status ?? "ACTIVE")
                InspectorRow(label: "Author", value: doc.author ?? "—")
                if let supersedes = doc.supersedes, !supersedes.isEmpty {
                    InspectorRow(label: "Supersedes", value: supersedes, monospaced: true)
                }
                if let date = doc.updatedDate {
                    InspectorRow(label: "Updated", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let seq = doc.updated_sequence {
                    InspectorRow(label: "Sequence", value: "#\(seq)", monospaced: true)
                }
            }
            if !doc.tagList.isEmpty {
                inspectorSection("Tags") {
                    Text(doc.tagList.joined(separator: ", "))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            emptyInspector("Select a document to inspect provenance.")
        }
    }

    // MARK: - Activity / History Inspector

    @ViewBuilder
    private var historyInspector: some View {
        if let entry = workspace.historyEntries.first(where: { $0.id == workspace.selectedHistoryID }) ?? workspace.historyEntries.first {
            inspectorSection("Signed Event") {
                InspectorRow(label: "Sequence", value: "#\(entry.event.sequence)", monospaced: true)
                InspectorRow(label: "Type", value: entry.event.type, monospaced: true)
                InspectorRow(label: "Actor", value: entry.event.actor)
                if let entity = entry.event.entity_id, !entity.isEmpty {
                    InspectorRow(label: "Entity", value: entity, monospaced: true, onCopy: workspace.copyToClipboard)
                }
                if let date = entry.date {
                    InspectorRow(label: "Time", value: date.formatted(date: .abbreviated, time: .standard))
                }
                if let hash = entry.event.hash, !hash.isEmpty {
                    InspectorRow(label: "Event Hash", value: String(hash.prefix(20)) + "…", monospaced: true, onCopy: { _, l in workspace.copyToClipboard(hash, label: l) })
                }
                if let fp = entry.event.actor_key_fingerprint, !fp.isEmpty {
                    InspectorRow(label: "Actor Key", value: fp, monospaced: true, onCopy: workspace.copyToClipboard)
                }
            }
            if let receipt = entry.receipt {
                inspectorSection("Authority Receipt") {
                    if let key = receipt.key_fingerprint {
                        InspectorRow(label: "Authority Key", value: key, monospaced: true, onCopy: workspace.copyToClipboard)
                    }
                    if let sig = receipt.signature, !sig.isEmpty {
                        InspectorRow(label: "Signature", value: String(sig.prefix(20)) + "…", monospaced: true, onCopy: { _, l in workspace.copyToClipboard(sig, label: l) })
                    }
                }
            }
            if let payload = entry.event.payload {
                inspectorSection("Payload") {
                    Text(payload.prettyPrinted)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        } else {
            emptyInspector("Select a signed event to inspect its cryptographic receipt.")
        }
    }

    // MARK: - Agents & Runtimes Inspector

    @ViewBuilder
    private var agentsInspector: some View {
        if let agent = workspace.allAgents.first(where: { $0.id == workspace.selectedAgentID }) ?? workspace.allAgents.first {
            inspectorSection("Principal") {
                InspectorRow(label: "ID", value: agent.id, monospaced: true, onCopy: workspace.copyToClipboard)
                InspectorRow(label: "Name", value: agent.display_name)
                InspectorRow(label: "Role", value: agent.roleLabel)
                InspectorRow(label: "Type", value: agent.principal_type ?? "AGENT")
                InspectorRow(label: "Status", value: agent.status)
                if let key = agent.key_fingerprint {
                    InspectorRow(label: "Signing Key", value: key, monospaced: true, onCopy: workspace.copyToClipboard)
                }
                if let eKey = agent.elevated_key_fingerprint {
                    InspectorRow(label: "Elevated Key", value: eKey, monospaced: true, onCopy: workspace.copyToClipboard)
                }
            }
            if !agent.scopeList.isEmpty {
                inspectorSection("Scopes") {
                    Text(agent.scopeList.joined(separator: "\n"))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        } else {
            emptyInspector("Select an agent or runtime to inspect keys and scopes.")
        }
    }

    // MARK: - Approvals Inspector

    @ViewBuilder
    private var approvalInspector: some View {
        if let ap = workspace.allApprovals.first(where: { $0.id == workspace.selectedApprovalID }) ?? workspace.allApprovals.first {
            approvalMetadata(ap)
        } else {
            emptyInspector("Select an approval request to inspect governance metadata.")
        }
    }

    @ViewBuilder
    private func approvalMetadata(_ ap: DetailedApproval) -> some View {
        inspectorSection("Governance Gate") {
            InspectorRow(label: "ID", value: ap.id, monospaced: true, onCopy: workspace.copyToClipboard)
            InspectorRow(label: "Tier", value: ap.tier)
            InspectorRow(label: "Status", value: ap.status)
            InspectorRow(label: "Requester", value: ap.requester ?? "—")
            if let approver = ap.approver, !approver.isEmpty {
                InspectorRow(label: "Approver", value: approver)
            }
            if let exp = ap.expiresDate {
                InspectorRow(label: "Expires", value: exp.formatted(date: .abbreviated, time: .shortened))
            }
            if let digest = ap.subject_digest, !digest.isEmpty {
                InspectorRow(label: "Digest", value: String(digest.prefix(18)) + "…", monospaced: true, onCopy: { _, l in workspace.copyToClipboard(digest, label: l) })
            }
        }
        if !ap.affectedList.isEmpty {
            inspectorSection("Affected") {
                Text(ap.affectedList.joined(separator: "\n"))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Project Inspector

    @ViewBuilder
    private var projectInspector: some View {
        inspectorSection("Project Integrity") {
            InspectorRow(label: "Path", value: workspace.project?.path ?? "—", monospaced: true, onCopy: workspace.copyToClipboard)
            if let st = workspace.status {
                InspectorRow(label: "Actor", value: st.acting_as.actor)
                InspectorRow(label: "Connectivity", value: st.integrity.connectivity)
                InspectorRow(label: "Events", value: "\(st.integrity.event_count)", monospaced: true)
                InspectorRow(label: "Verified", value: st.integrity.verified ? "Yes" : "No")
            }
            if let head = workspace.detailedIntegrity?.head, !head.isEmpty {
                InspectorRow(label: "Head Hash", value: String(head.prefix(18)) + "…", monospaced: true, onCopy: { _, l in workspace.copyToClipboard(head, label: l) })
            }
            if !workspace.cliVersionString.isEmpty {
                InspectorRow(label: "CLI Version", value: workspace.cliVersionString, monospaced: true)
            }
        }
    }

    // MARK: - Helpers

    private func inspectorSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
            Divider().overlay(OutBuildTheme.hairline).padding(.top, 6)
        }
    }

    private func emptyInspector(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
    }
}
