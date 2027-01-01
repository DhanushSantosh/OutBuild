import SwiftUI

/// Native macOS right-hand Inspector drawer (`⌘I`).
/// Keeps every main canvas serene by housing IDs, Ed25519 keys, declared lease scopes,
/// delivery evidence, and signed authority receipts here on demand.
struct InspectorPanelView: View {
    @ObservedObject var workspace: Workspace

    /// Changes only when the page shows something else.
    private var shownItem: String {
        let item: String? = switch workspace.page {
        case .documents, .decisions: workspace.shownDocument?.id
        case .drafts: workspace.shownDraft?.id
        case .artifacts: workspace.shownArtifact?.id
        default: workspace.selectedItemID
        }
        return workspace.page.rawValue + ":" + (item ?? "")
    }

    var body: some View {
        ScrollView {
            PanelSwap(selection: shownItem) {
                VStack(alignment: .leading, spacing: 18) {
                    switch workspace.section {
                    case .inbox:
                        inboxInspector
                    case .work:
                        taskInspector
                    case .documents:
                        switch workspace.documentMode {
                        case .docs, .decisions: documentInspector
                        case .drafts: draftInspector
                        case .artifacts: artifactInspector
                        }
                    case .activity:
                        historyInspector
                    case .agents:
                        if workspace.teamTab == .team {
                            agentsInspector
                        } else {
                            emptyInspector("\(workspace.page.rawValue) have no further details.")
                        }
                    case .approvals:
                        approvalInspector
                    case .agent:
                        AgentInspector(workspace: workspace, center: workspace.agent)
                    case .overview, .project:
                        projectInspector
                    }
                }
            }
            .padding(OutBuildMetrics.columnGutter)
        }
        .outbuildScrollEdge(canvas: OutBuildTheme.windowCanvas)
    }

    // MARK: - Inbox Inspector

    @ViewBuilder
    private var inboxInspector: some View {
        let source = workspace.inboxFilter == .waiting ? workspace.awaitingReplies : workspace.allInboxEntries
        if let entry = source.first(where: { $0.id == workspace.selectedInboxID }) {
            inspectorSection("Message Details") {
                InspectorRow(label: "Kind", value: entry.kind)
                InspectorRow(label: "Status", value: entry.status)
                InspectorRow(label: workspace.inboxFilter == .waiting ? "Waiting on" : "From", value: entry.sender)
                if let date = entry.date {
                    InspectorRow(label: "Posted", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let taskID = entry.taskID, !taskID.isEmpty {
                    InspectorRow(label: "Task", value: taskID, monospaced: true, onCopy: workspace.copyToClipboard)
                }
            }

            switch entry.target {
            case .review(let id):
                Button("Open Task") { workspace.jump(to: .task(id)) }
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
        if let task = workspace.allTasks.first(where: { $0.id == workspace.selectedTaskID }) {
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

    // MARK: - Document / Draft / Artifact Inspector

    @ViewBuilder
    private var documentInspector: some View {
        if let doc = workspace.shownDocument {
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

    @ViewBuilder
    private var draftInspector: some View {
        if let draft = workspace.shownDraft {
            inspectorSection("Local Draft") {
                InspectorRow(label: "ID", value: draft.id, monospaced: true, onCopy: workspace.copyToClipboard)
                InspectorRow(label: "Kind", value: draft.kind)
                if let date = draft.updatedDate {
                    InspectorRow(label: "Updated", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
        } else {
            emptyInspector("Select a draft to see its details.")
        }
    }

    @ViewBuilder
    private var artifactInspector: some View {
        if let artifact = workspace.shownArtifact {
            inspectorSection("Artifact") {
                InspectorRow(label: "Name", value: artifact.name)
                InspectorRow(label: "Type", value: artifact.media_type)
                InspectorRow(label: "Size", value: artifact.formattedSize)
                InspectorRow(label: "SHA-256", value: artifact.sha256, monospaced: true, onCopy: workspace.copyToClipboard)
                if let date = artifact.createdDate {
                    InspectorRow(label: "Added", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
        } else {
            emptyInspector("Select an artifact to see its details.")
        }
    }

    // MARK: - Activity / History Inspector

    @ViewBuilder
    private var historyInspector: some View {
        if let entry = workspace.historyEntries.first(where: { $0.id == workspace.selectedHistoryID }) {
            inspectorSection("Signed Event") {
                InspectorRow(label: "Sequence", value: "#\(entry.event.sequence)", monospaced: true)
                InspectorRow(label: "Type", value: entry.event.type, monospaced: true)
                Button { workspace.jump(to: .agent(entry.event.actor)) } label: {
                    HStack { ProviderMark(actor: entry.event.actor); Text(entry.event.actor) }
                }.buttonStyle(.plain)
                if let id = entry.event.entity_id {
                    if entry.event.type.hasPrefix("task."), workspace.detailedTasks[id] != nil { Button("Open Task") { workspace.jump(to: .task(id)) } }
                    if entry.event.type.hasPrefix("document."), workspace.documents[id] != nil { Button("Read Document") { workspace.jump(to: .document(id)) } }
                }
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

    // MARK: - Agents Inspector

    @ViewBuilder
    private var agentsInspector: some View {
        if let agent = workspace.allAgents.first(where: { $0.id == workspace.selectedAgentID }) {
            HStack { ProviderMark(actor: agent.id, size: 26, human: agent.isHuman); Text(agent.displayLabel).font(.title3.bold()) }
            Button("Message…") {
                workspace.showInspector = false
                workspace.activeSheet = .composeMessage(replyTo: agent.id)
            }
            let owned = workspace.allTasks.filter { $0.owner == agent.id && !$0.isArchived }
            if !owned.isEmpty {
                inspectorSection("Assigned work") {
                    ForEach(owned) { task in
                        Button { workspace.jump(to: .task(task.id)) } label: {
                            Label(task.title, systemImage: "checklist")
                        }.buttonStyle(.plain).foregroundStyle(OutBuildTheme.signal)
                    }
                }
            }
            inspectorSection("Principal") {
                InspectorRow(label: "ID", value: agent.id, monospaced: true, onCopy: workspace.copyToClipboard)
                InspectorRow(label: "Name", value: agent.displayLabel)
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
            emptyInspector("Select an agent to inspect keys and scopes.")
        }
    }

    // MARK: - Approvals Inspector

    @ViewBuilder
    private var approvalInspector: some View {
        if let ap = workspace.allApprovals.first(where: { $0.id == workspace.selectedApprovalID }) {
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
        inspectorSection("Project") {
            InspectorRow(label: "Path", value: workspace.project?.path ?? "—", monospaced: true, onCopy: workspace.copyToClipboard)
            if let head = workspace.detailedIntegrity?.head, !head.isEmpty {
                InspectorRow(label: "Head Hash", value: String(head.prefix(18)) + "…", monospaced: true, onCopy: { _, l in workspace.copyToClipboard(head, label: l) })
            }
            if let cli = workspace.cliVersion {
                InspectorRow(label: "CLI Version", value: cli.version, monospaced: true)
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
            Hairline().padding(.top, 6)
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
