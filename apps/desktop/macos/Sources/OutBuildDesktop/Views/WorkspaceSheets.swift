import AppKit
import SwiftUI

/// All native macOS modal sheets for creating and mutating OutBuild entities.
/// Uses native `.formStyle(.grouped)` so macOS 26/27 Liquid Glass sheet geometry applies automatically.
struct WorkspaceSheetRouter: View {
    @ObservedObject var workspace: Workspace
    let sheet: WorkspaceSheet

    var body: some View {
        switch sheet {
        case .composeMessage(let replyTo, let taskID):
            ComposeMessageSheet(workspace: workspace, initialRecipient: replyTo, initialTaskID: taskID)
        case .createTask:
            CreateTaskSheet(workspace: workspace)
        case .lockWorktree:
            LockWorktreeSheet(workspace: workspace)
        case .requestInvocation(let target, let taskID):
            RequestInvocationSheet(workspace: workspace, initialTarget: target, initialTaskID: taskID)
        case .createDocument:
            DocumentEditorSheet(workspace: workspace, existing: nil)
        case .editDocument(let id):
            DocumentEditorSheet(workspace: workspace, existing: workspace.documents[id])
        case .saveDraft(let id):
            SaveDraftSheet(workspace: workspace, existing: workspace.drafts.first(where: { $0.id == id }))
        case .registerAgent:
            RegisterAgentSheet(workspace: workspace)
        case .registerRuntime:
            RuntimeEditorSheet(workspace: workspace, existing: nil)
        case .configureRuntime(let id):
            if let runtime = workspace.runtimes[id] {
                RuntimeEditorSheet(workspace: workspace, existing: runtime)
            }
        case .addProvider:
            AddProviderSheet(workspace: workspace)
        case .requestApproval:
            RequestApprovalSheet(workspace: workspace)
        case .setEnv(let key, let value):
            SetEnvSheet(workspace: workspace, initialKey: key, initialValue: value)
        case .initProject:
            InitProjectSheet(workspace: workspace)
        }
    }
}

// MARK: - Elevated Signer Confirmation Sheet (All 8 Privileged Commands)

struct ElevatedConfirmationSheet: View {
    @ObservedObject var workspace: Workspace
    let request: ElevatedOperationRequest
    @Environment(\.dismiss) private var dismiss

    private var commandString: String {
        guard let project = workspace.project else { return "ob " + request.command.joined(separator: " ") }
        return ManagedProcessController.shellCommandString(project: project, profile: workspace.selectedProfile, command: request.command)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: request.destructive ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(request.destructive ? OutBuildTheme.halted : OutBuildTheme.caution)
                VStack(alignment: .leading, spacing: 3) {
                    Text(request.title)
                        .font(.system(size: 16, weight: .semibold))
                    Text("Privileged governance operation")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            Text(request.summary)
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.9))

            VStack(alignment: .leading, spacing: 6) {
                Text("Impact")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(request.impact)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Signed CLI Command")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy") {
                        workspace.copyToClipboard(commandString, label: "command")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(OutBuildTheme.signal)
                }
                Text(commandString)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Text("Private keys and passphrases never enter OutBuild Desktop. If your elevated key requires interactive verification, use Sign in Terminal.")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Sign in Terminal") {
                    Task {
                        if await workspace.launchElevatedInTerminal(request) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: false)
                .disabled(!workspace.canMutate)

                Button(request.destructive ? "Confirm & Execute" : "Execute Now") {
                    Task {
                        let ok = await workspace.executeElevatedDirect(request)
                        if ok { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true, tint: request.destructive ? OutBuildTheme.halted : OutBuildTheme.signal)
                .disabled(!workspace.canMutate)
            }

            if let error = workspace.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(22)
        .frame(width: 500)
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
            SheetHeader(title: "Compose Message", subtitle: "Signed as \(workspace.currentActor)")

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
            .formStyle(.grouped)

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
            .formStyle(.grouped)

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
            .formStyle(.grouped)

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

// MARK: - Request Invocation Sheet (`invocation request`)

private struct RequestInvocationSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var target: String
    @State private var instruction = ""
    @State private var expectedResult = ""
    @State private var priority = "NORMAL"
    @State private var consumerMode = ""
    @State private var taskID: String
    @State private var runtimeID = ""
    @State private var scopes = ""
    @State private var expiresIn = "1h"

    init(workspace: Workspace, initialTarget: String?, initialTaskID: String?) {
        self.workspace = workspace
        let defaultTarget = initialTarget ?? workspace.allAgents.first(where: { !$0.isHuman })?.id ?? ""
        _target = State(initialValue: defaultTarget)
        _taskID = State(initialValue: initialTaskID ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Request Invocation", subtitle: "Dispatch a bounded instruction to a registered agent")

            Form {
                Section("Target") {
                    Picker("Target Agent", selection: $target) {
                        ForEach(workspace.allAgents) { agent in
                            Text("\(agent.display_name) (\(agent.id))").tag(agent.id)
                        }
                    }
                    Picker("Priority", selection: $priority) {
                        ForEach(["LOW", "NORMAL", "HIGH", "URGENT"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Consumer Mode", selection: $consumerMode) {
                        Text("Policy Default").tag("")
                        Text("Either").tag("EITHER")
                        Text("Interactive Only").tag("INTERACTIVE_ONLY")
                        Text("Worker Only").tag("WORKER_ONLY")
                    }
                    TextField("Preferred Runtime ID (optional)", text: $runtimeID)
                }

                Section("Instruction") {
                    TextEditor(text: $instruction)
                        .font(.system(size: 13))
                        .frame(minHeight: 100)
                    TextField("Expected result (optional)", text: $expectedResult)
                    TextField("Linked Task ID (optional)", text: $taskID)
                    TextField("Scopes (comma-separated, optional)", text: $scopes)
                    TextField("Expires in (e.g. 1h, 30m)", text: $expiresIn)
                }
            }
            .formStyle(.grouped)

            SheetFooter(
                primaryLabel: "Dispatch Invocation",
                disabled: target.isEmpty || instruction.trimmingCharacters(in: .whitespaces).isEmpty || workspace.busy,
                onCancel: { dismiss() }
            ) {
                let scopeList = scopes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                Task {
                    let ok = await workspace.requestInvocation(
                        to: target,
                        instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                        expectedResult: expectedResult,
                        priority: priority,
                        consumerMode: consumerMode,
                        taskID: taskID,
                        runtimeID: runtimeID,
                        scopes: scopeList,
                        expiresIn: expiresIn
                    )
                    if ok { dismiss() }
                }
            }
        }
        .frame(width: 540, height: 530)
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

    init(workspace: Workspace, existing: GovernedDocument?) {
        self.workspace = workspace
        self.existing = existing
        _id = State(initialValue: existing?.id ?? "")
        _title = State(initialValue: existing?.title ?? "")
        _bodyText = State(initialValue: existing?.cleanBody ?? "")
        _tags = State(initialValue: existing?.tagList.joined(separator: ", ") ?? "")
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
                        TextField("Notify actors for acknowledgement (optional)", text: $notifyText)
                    }
                }
                Section("Markdown Content") {
                    TextEditor(text: $bodyText)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(minHeight: 220)
                }
            }
            .formStyle(.grouped)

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
                            notify: notifyList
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
            .formStyle(.grouped)

            SheetFooter(primaryLabel: "Save Draft", disabled: id.isEmpty || bodyText.isEmpty || workspace.busy, onCancel: { dismiss() }) {
                Task {
                    if await workspace.saveDraft(id: id, kind: kind, body: bodyText) { dismiss() }
                }
            }
        }
        .frame(width: 500, height: 420)
    }
}

// MARK: - Register Agent / Runtime / Provider / Approval / Env / Init Sheets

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
                        TextField("Provider (e.g. codex, claude, antigravity)", text: $provider)
                    }
                }
                Text("A project administrator can activate the registered identity separately.")
            }
            .formStyle(.grouped)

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

private struct RuntimeEditorSheet: View {
    @ObservedObject var workspace: Workspace
    let existing: DetailedRuntime?
    @Environment(\.dismiss) private var dismiss

    @State private var id = ""
    @State private var agentID = ""
    @State private var kind = "WORKER"
    @State private var connector = "MANUAL"
    @State private var maxConcurrent = 1
    @State private var reference = ""
    @State private var scopes = ""
    @State private var capabilities = ""

    private var action: String { existing == nil ? "Register Runtime" : "Configure Runtime" }
    private var interactive: Bool { kind == "INTERACTIVE" }
    private var referenceRequired: Bool { ["LOCAL_PROCESS", "WEBHOOK"].contains(connector) }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: action, subtitle: "Set the runtime connector and scopes")
            Form {
                Section("Runtime") {
                    if existing == nil {
                        TextField("Runtime ID", text: $id)
                        Picker("Agent", selection: $agentID) {
                            ForEach(workspace.allAgents.filter { !$0.isHuman && $0.status == "ACTIVE" }) {
                                Text($0.display_name).tag($0.id)
                            }
                        }
                    } else {
                        LabeledContent("Runtime ID", value: id)
                    }
                    Picker("Kind", selection: $kind) {
                        Text("Worker").tag("WORKER")
                        Text("Interactive").tag("INTERACTIVE")
                    }
                    if !interactive {
                        Picker("Connector", selection: $connector) {
                            ForEach(["MANUAL", "MCP", "LOCAL_PROCESS", "WEBHOOK", "QUEUE"], id: \.self) {
                                Text($0 == "LOCAL_PROCESS" ? "Local Process" : $0).tag($0)
                            }
                        }
                        TextField(referenceRequired ? "Configuration reference" : "Configuration reference (optional)",
                                  text: $reference)
                        Stepper("Maximum concurrent invocations: \(maxConcurrent)", value: $maxConcurrent, in: 1...100)
                    }
                    TextField("Scopes (comma separated)", text: $scopes)
                    TextField("Capabilities (comma separated)", text: $capabilities)
                }
            }
            .formStyle(.grouped)
            .onAppear {
                if let existing {
                    id = existing.id
                    kind = existing.kind
                    if !interactive { connector = existing.connector }
                    maxConcurrent = existing.max_concurrent ?? 1
                    reference = existing.config_reference ?? ""
                    scopes = (existing.scopes ?? []).joined(separator: ", ")
                    capabilities = (existing.capabilities ?? []).joined(separator: ", ")
                } else {
                    agentID = workspace.allAgents.first(where: { !$0.isHuman && $0.status == "ACTIVE" })?.id ?? ""
                }
            }

            SheetFooter(primaryLabel: action, disabled: cannotSubmit, onCancel: { dismiss() }) {
                Task {
                    if await workspace.saveRuntime(
                        id: id, agentID: existing == nil ? agentID : nil, kind: kind,
                        connector: interactive ? "INTERACTIVE" : connector, reference: interactive ? "" : reference,
                        maxConcurrent: interactive ? 1 : maxConcurrent,
                        scopes: entries(scopes), capabilities: entries(capabilities)
                    ) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 500, height: 525)
    }

    private var cannotSubmit: Bool {
        !workspace.canMutate || id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            (existing == nil && agentID.isEmpty) ||
            (!interactive && referenceRequired && reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func entries(_ values: String) -> [String] {
        values.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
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
            .formStyle(.grouped)

            SheetFooter(primaryLabel: "Add Provider", disabled: name.isEmpty || workspace.busy, onCancel: { dismiss() }) {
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
            .formStyle(.grouped)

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

private struct SetEnvSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var key: String
    @State private var value: String

    init(workspace: Workspace, initialKey: String?, initialValue: String?) {
        self.workspace = workspace
        _key = State(initialValue: initialKey ?? "")
        _value = State(initialValue: initialValue ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Environment Value", subtitle: "Governed project key-value configuration")
            Form {
                Section("Entry") {
                    TextField("Key", text: $key)
                    TextField("Value", text: $value)
                }
            }
            .formStyle(.grouped)

            SheetFooter(primaryLabel: "Save Variable", disabled: key.isEmpty || workspace.busy, onCancel: { dismiss() }) {
                Task {
                    if await workspace.setEnv(key: key.trimmingCharacters(in: .whitespaces), value: value) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 450, height: 260)
    }
}

private struct InitProjectSheet: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @State private var directory: URL?
    @State private var owner = NSUserName()
    @State private var mode = "personal"
    @State private var authorityURL = ""
    @State private var servicePublicKey = ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Initialize OutBuild Project", subtitle: "Create a new signed project directory")
            Form {
                Section("Location") {
                    LabeledContent("Folder") {
                        HStack {
                            Text(directory?.path ?? "Not selected")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(directory == nil ? .tertiary : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Choose…") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = true
                                panel.canChooseFiles = false
                                panel.canCreateDirectories = true
                                if panel.runModal() == .OK { directory = panel.url }
                            }
                        }
                    }
                    TextField("Owner actor name", text: $owner)
                    Picker("Authority Mode", selection: $mode) {
                        Text("Personal (Local SQLite)").tag("personal")
                        Text("Team Service (PostgreSQL)").tag("service")
                    }
                    if mode == "service" {
                        TextField("Authority URL", text: $authorityURL)
                        TextField("Authority signing public key", text: $servicePublicKey)
                    }
                }
            }
            .formStyle(.grouped)

            SheetFooter(primaryLabel: "Initialize Project", disabled: directory == nil || owner.isEmpty || workspace.busy
                || (mode == "service" && (authorityURL.isEmpty || servicePublicKey.isEmpty)), onCancel: { dismiss() }) {
                guard let dir = directory else { return }
                Task {
                    if await workspace.initNewProject(at: dir, owner: owner, mode: mode, authorityURL: authorityURL, servicePublicKey: servicePublicKey) {
                        dismiss()
                    }
                }
            }
        }
        .frame(width: 500, height: 340)
    }
}

// MARK: - Shared Sheet Chrome

private struct SheetHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15.5, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }
}

private struct SheetFooter: View {
    let primaryLabel: String
    let disabled: Bool
    let onCancel: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(primaryLabel, action: onSubmit)
                .outbuildGlassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
                .disabled(disabled)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
