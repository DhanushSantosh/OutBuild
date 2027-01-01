import AppKit
import SwiftUI

/// All native macOS modal sheets for creating and mutating OutBuild entities.
/// Grouped forms use native sheet geometry and the shared scroll edge.
struct WorkspaceSheetRouter: View {
    @ObservedObject var workspace: Workspace
    let sheet: WorkspaceSheet

    var body: some View {
        VStack(spacing: 0) {
            if let error = workspace.error {
                ScrollView { ErrorStrip(message: error, dismiss: workspace.dismissError).padding(12) }
                    .frame(maxHeight: 96)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .interactiveDismissDisabled(workspace.busy || workspace.activeSigning != nil)
        .signingSheet(workspace, over: true)
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .composeMessage(let replyTo, let taskID):
            ComposeMessageSheet(workspace: workspace, initialRecipient: replyTo, initialTaskID: taskID)
        case .createTask:
            CreateTaskSheet(workspace: workspace)
        case .lockWorktree:
            LockWorktreeSheet(workspace: workspace)
        case .createDocument:
            DocumentEditorSheet(workspace: workspace, existing: nil)
        case .editDocument(let id):
            DocumentEditorSheet(workspace: workspace, existing: workspace.documents[id])
        case .saveDraft(let id):
            SaveDraftSheet(workspace: workspace, existing: workspace.drafts.first(where: { $0.id == id }))
        case .registerAgent:
            RegisterAgentSheet(workspace: workspace)
        case .inviteAgent(let draft):
            InviteAgentSheet(workspace: workspace, draft: draft)
        case .inviteFirstAgent:
            InviteAgentSheet(workspace: workspace, isFirst: true)
        case .addProvider:
            AddProviderSheet(workspace: workspace)
        case .renameAgent(let id):
            if let agent = workspace.detailedAgents[id] {
                RenameAgentSheet(workspace: workspace, agent: agent)
            }
        case .requestApproval:
            RequestApprovalSheet(workspace: workspace)
        case .addProject(let folder):
            AddProjectSheet(workspace: workspace, folder: folder)
        }
    }
}

// MARK: - Compose Message Sheet (`message post`)

private struct ComposeMessageSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var kind = "ACTION"
    @State private var recipientsText: String
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var taskID: String
    @State private var requestApproval = false
    @State private var approvalReason = ""

    private let kinds = ["FYI", "ACTION", "CONTRACT", "BLOCKER", "DECISION"]

    init(workspace: Workspace, initialRecipient: String?, initialTaskID: String?) {
        self.workspace = workspace
        _recipientsText = State(initialValue: initialRecipient ?? "")
        _taskID = State(initialValue: initialTaskID ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "New Message", subtitle: workspace.canMutate ? "Signing as \(workspace.currentActor)" : "Connect and verify the project owner before sending.")

            Form {
                Section("Routing") {
                    Picker("Kind", selection: $kind) {
                        ForEach(kinds, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Recipients (comma-separated actor IDs)", text: $recipientsText)
                    if !workspace.allAgents.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(workspace.allAgents) { agent in
                                    Button("+ \(agent.id)") {
                                        let parts = recipientsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                                        if !parts.contains(agent.id) {
                                            recipientsText = (parts + [agent.id]).joined(separator: ", ")
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                    TextField("Linked Task ID (optional)", text: $taskID)
                }

                Section("Message") {
                    TextField("Subject", text: $subject)
                    TextEditor(text: $bodyText)
                        .font(.system(size: 13))
                        .frame(minHeight: 130)
                }

                Section("Governance") {
                    Toggle("Request approval instead of direct post", isOn: $requestApproval)
                    if requestApproval {
                        TextField("Approval reason", text: $approvalReason)
                    }
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(
                primaryLabel: requestApproval ? "Request Approval" : "Send Message",
                disabled: subject.trimmingCharacters(in: .whitespaces).isEmpty || recipientsText.trimmingCharacters(in: .whitespaces).isEmpty || workspace.busy,
                onCancel: { dismiss() }
            ) {
                let targets = recipientsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                Task {
                    let ok = await workspace.postMessage(
                        kind: kind,
                        to: targets,
                        subject: subject.trimmingCharacters(in: .whitespaces),
                        body: bodyText.trimmingCharacters(in: .whitespacesAndNewlines),
                        taskID: taskID.trimmingCharacters(in: .whitespaces),
                        requestApproval: requestApproval,
                        approvalReason: approvalReason
                    )
                    if ok { dismiss() }
                }
            }
        }
        .frame(width: 540, height: 500)
    }
}

// MARK: - Create Task Sheet (`task create`)

private struct CreateTaskSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var id = ""
    @State private var title = ""
    @State private var summary = ""
    @State private var branch = ""
    @State private var repository = ""
    @State private var worktree = ""
    @State private var resources = ""
    @State private var risk = "LOW"
    @State private var externalRef = ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "New Task", subtitle: "Create a governed work item and declared resource scope")

            Form {
                Section("Details") {
                    TextField("Title", text: $title)
                    TextField("Task ID (optional, auto-generated)", text: $id)
                    Picker("Risk", selection: $risk) {
                        ForEach(["LOW", "MEDIUM", "HIGH"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    TextEditor(text: $summary)
                        .font(.system(size: 13))
                        .frame(minHeight: 80)
                }

                Section("Workspace Scope") {
                    TextField("Git branch", text: $branch)
                    TextField("Repository (optional)", text: $repository)
                    TextField("Worktree path (optional)", text: $worktree)
                    TextField("Declared resources (comma-separated paths)", text: $resources)
                    TextField("External ref (optional)", text: $externalRef)
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(
                primaryLabel: "Create Task",
                disabled: title.trimmingCharacters(in: .whitespaces).isEmpty || workspace.busy,
                onCancel: { dismiss() }
            ) {
                let resList = resources.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                Task {
                    let ok = await workspace.createTask(
                        id: id.trimmingCharacters(in: .whitespaces).isEmpty ? nil : id.trimmingCharacters(in: .whitespaces),
                        title: title.trimmingCharacters(in: .whitespaces),
                        summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
                        branch: branch.trimmingCharacters(in: .whitespaces),
                        repository: repository.trimmingCharacters(in: .whitespaces),
                        worktree: worktree.trimmingCharacters(in: .whitespaces),
                        resources: resList,
                        risk: risk,
                        externalRef: externalRef.trimmingCharacters(in: .whitespaces)
                    )
                    if ok { dismiss() }
                }
            }
        }
        .frame(width: 540, height: 520)
    }
}

// MARK: - Lock Worktree Sheet (`task lock`)

private struct LockWorktreeSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var worktree = ""
    @State private var note = ""
    @State private var duration = "2h"

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Lock Worktree", subtitle: "Acquire an ad-hoc worktree lease")
            Form {
                Section("Lease") {
                    TextField("Worktree path", text: $worktree)
                    TextField("Note", text: $note)
                    TextField("Duration (e.g. 2h, 30m)", text: $duration)
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(primaryLabel: "Acquire Lock", disabled: worktree.isEmpty || workspace.busy, onCancel: { dismiss() }) {
                Task {
                    if await workspace.lockWorktree(worktree: worktree, note: note, duration: duration) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 440, height: 290)
    }
}


// MARK: - Create / Edit Governed Document Sheet (`document create` / `document update`)

private struct DocumentEditorSheet: View {
    @ObservedObject var workspace: Workspace
    let existing: GovernedDocument?
    @Environment(\.dismiss) private var dismiss

    @State private var id: String
    @State private var title: String
    @State private var bodyText: String
    @State private var tags: String
    @State private var notifyText = ""
    @State private var isDecision: Bool

    init(workspace: Workspace, existing: GovernedDocument?) {
        self.workspace = workspace
        self.existing = existing
        _id = State(initialValue: existing?.id ?? "")
        _title = State(initialValue: existing?.title ?? "")
        _bodyText = State(initialValue: existing?.cleanBody ?? "")
        _tags = State(initialValue: existing?.tagList.joined(separator: ", ") ?? "")
        _isDecision = State(initialValue: workspace.documentMode == .decisions)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: existing == nil ? "New Governed Document" : "Edit \(existing!.title)",
                subtitle: existing == nil ? "Author a signed, versioned project document" : "Base version v\(existing!.version ?? 1)"
            )

            Form {
                Section("Document") {
                    if existing == nil {
                        TextField("Document ID (slug, optional)", text: $id)
                    }
                    TextField("Title", text: $title)
                    TextField("Tags (comma-separated)", text: $tags)
                    if existing == nil {
                        Toggle("Record as a decision", isOn: $isDecision)
                        TextField("Notify actors for acknowledgement (optional)", text: $notifyText)
                    }
                }
                Section("Markdown Content") {
                    TextEditor(text: $bodyText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(minHeight: 220)
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(
                primaryLabel: existing == nil ? "Publish Document" : "Save New Version",
                disabled: title.trimmingCharacters(in: .whitespaces).isEmpty || workspace.busy,
                onCancel: { dismiss() }
            ) {
                let tagList = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                let notifyList = notifyText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                Task {
                    let ok: Bool
                    if let existing {
                        ok = await workspace.updateDocument(
                            id: existing.id,
                            title: title.trimmingCharacters(in: .whitespaces),
                            body: bodyText,
                            baseVersion: existing.version ?? 1,
                            tags: tagList
                        )
                    } else {
                        ok = await workspace.createDocument(
                            id: id.trimmingCharacters(in: .whitespaces),
                            title: title.trimmingCharacters(in: .whitespaces),
                            body: bodyText,
                            tags: tagList,
                            notify: notifyList,
                            decision: isDecision
                        )
                    }
                    if ok { dismiss() }
                }
            }
        }
        .frame(width: 600, height: 560)
    }
}

// MARK: - Save Local Draft Sheet (`draft save`)

private struct SaveDraftSheet: View {
    @ObservedObject var workspace: Workspace
    let existing: LocalDraft?
    @Environment(\.dismiss) private var dismiss

    @State private var id: String
    @State private var kind: String
    @State private var bodyText: String

    init(workspace: Workspace, existing: LocalDraft?) {
        self.workspace = workspace
        self.existing = existing
        _id = State(initialValue: existing?.id ?? "draft-\(Int(Date().timeIntervalSince1970) % 10000)")
        _kind = State(initialValue: existing?.kind ?? "document")
        _bodyText = State(initialValue: existing?.editableText ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: existing == nil ? "New Local Draft" : "Edit Draft", subtitle: "Non-authoritative local scratchpad")
            Form {
                Section("Draft") {
                    TextField("Draft ID", text: $id)
                    Picker("Kind", selection: $kind) {
                        Text("Document").tag("document")
                        Text("Message").tag("message")
                        Text("Artifact").tag("artifact")
                    }
                    TextEditor(text: $bodyText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(minHeight: 160)
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(primaryLabel: "Save Draft", disabled: id.isEmpty || bodyText.isEmpty || workspace.busy, onCancel: { dismiss() }) {
                Task {
                    if await workspace.saveDraft(id: id, kind: kind, body: bodyText) { dismiss() }
                }
            }
        }
        .frame(width: 500, height: 420)
    }
}

// MARK: - Register Agent / Provider / Approval Sheets

private struct RegisterAgentSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var id = ""
    @State private var displayName = ""
    @State private var principalType = "AGENT"
    @State private var provider = "codex"

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Register Principal", subtitle: "Add a human owner or coding agent to the project")
            Form {
                Section("Identity") {
                    TextField("Actor ID (e.g. claude-review)", text: $id)
                    TextField("Display Name", text: $displayName)
                    Picker("Type", selection: $principalType) {
                        Text("Agent").tag("AGENT")
                        Text("Human").tag("HUMAN")
                    }
                    if principalType == "AGENT" {
                        ProviderPicker(workspace: workspace, selection: $provider)
                        HStack {
                            ProviderMark(actor: provider)
                            Text("Start the actor ID with \(provider)-").foregroundStyle(.secondary)
                        }
                    }
                }
                Text("A project administrator can activate the registered identity separately.")
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(primaryLabel: "Register", disabled: id.isEmpty || displayName.isEmpty || workspace.busy, onCancel: { dismiss() }) {
                Task {
                    if await workspace.registerAgent(id: id, displayName: displayName, provider: principalType == "AGENT" ? provider : "", principalType: principalType) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 500, height: 460)
    }
}

private struct AddProviderSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var displayName = ""
    @State private var description = ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Add Provider", subtitle: "Register a custom agent provider for this project")
            Form {
                Section("Provider") {
                    TextField("Identifier (lowercase slug)", text: $name)
                    TextField("Display Name", text: $displayName)
                    TextField("Description (optional)", text: $description)
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(primaryLabel: "Add Provider", disabled: name.isEmpty || !workspace.canMutate, onCancel: { dismiss() }) {
                Task {
                    if await workspace.addProvider(name: name.lowercased(), displayName: displayName, description: description) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 460, height: 300)
    }
}

private struct RequestApprovalSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var action = ""
    @State private var tier = "HUMAN"
    @State private var reason = ""
    @State private var affected = ""
    @State private var expiresIn = "24h"

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Request Approval", subtitle: "Create an explicit governance sign-off gate")
            Form {
                Section("Request") {
                    TextField("Proposed action", text: $action)
                    Picker("Tier", selection: $tier) {
                        Text("Human Owner").tag("HUMAN")
                        Text("Orchestrator").tag("ORCHESTRATOR")
                    }
                    TextField("Reason", text: $reason)
                    TextField("Affected paths or actors (comma-separated)", text: $affected)
                    TextField("Expires in (e.g. 24h)", text: $expiresIn)
                }
            }
            .formStyle(.grouped).outbuildScrollEdge()

            SheetFooter(primaryLabel: "Submit Request", disabled: action.isEmpty || reason.isEmpty || workspace.busy, onCancel: { dismiss() }) {
                let affList = affected.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                Task {
                    if await workspace.requestApproval(action: action, tier: tier, reason: reason, affected: affList, expiresIn: expiresIn) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 500, height: 390)
    }
}

// MARK: - Shared Sheet Chrome

struct SheetHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, OutBuildMetrics.sheet)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }
}

struct SheetFooter: View {
    let primaryLabel: String
    let disabled: Bool
    var cancelLabel = "Cancel"
    let onCancel: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        HStack {
            Button(cancelLabel, action: onCancel)
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(primaryLabel, action: onSubmit)
                .outbuildGlassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
                .disabled(disabled)
        }
        .padding(.horizontal, OutBuildMetrics.sheet)
        .padding(.vertical, 14)
    }
}
