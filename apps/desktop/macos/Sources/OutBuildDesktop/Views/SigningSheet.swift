import SwiftUI

extension View {
    /// Shows the owner action in progress. The window hosts the sheet, unless
    /// another sheet is open, which then hosts it.
    func signingSheet(_ workspace: Workspace, over sheet: Bool) -> some View {
        self.sheet(item: Binding(
            get: { (workspace.activeSheet != nil) == sheet ? workspace.elevatedRequest : nil },
            set: { if $0 == nil, let operation = workspace.elevatedRequest { workspace.closeElevated(operation) } }
        )) { SigningSheet(workspace: workspace, operation: $0) }
    }
}

/// Explains an owner action, then collects what the CLI asks for (RFC 0054).
struct SigningSheet: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var operation: SigningOperation
    @State private var answer = ""
    @FocusState private var focused: Bool

    private var request: SigningRequest { operation.request }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: request.destructive ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(request.destructive ? OutBuildTheme.halted : OutBuildTheme.caution)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(request.title)
                        .font(.system(size: 16, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Signing as \(operation.context.actor) · \(operation.client.project.lastPathComponent)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            content

            if let problem = operation.problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            buttons
        }
        .padding(OutBuildMetrics.sheet)
        .frame(width: 460)
        .interactiveDismissDisabled(workspace.activeSigning === operation)
        .onChange(of: operation.phase) {
            answer = ""
            focused = operation.canCancel
        }
        .onAppear { focused = operation.canCancel }
        .onDisappear { answer = "" }
    }

    @ViewBuilder private var content: some View {
        switch operation.phase {
        case .review:
            explanation
        case .working:
            explanation
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Working…").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        case .prompt(let event):
            if event.promptKind == .confirmProjectDelete {
                deletionDetails(event)
            } else {
                explanation
            }
            field(for: event)
        case .finished(.unknown(let message)):
            Label(message, systemImage: "questionmark.circle")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        case .finished:
            if let deletion = operation.deletion { deletionResult(deletion) }
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(request.summary).font(.system(size: 13))
            Text(request.impact).font(.system(size: 12.5)).foregroundStyle(.secondary)
            if let target = request.target {
                Text("ID: \(target)").font(.system(size: 12.5)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func deletionDetails(_ event: SigningEvent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                detail("Folder", event.path ?? "")
                detail("Project ID", event.project_id)
                if event.runtime_mode == "service" { detail("Authority", event.authority_url ?? "") }
            }
            if event.runtime_mode == "service" {
                Text("This deletes the shared project for everyone. Every other member loses access to it.")
                    .foregroundStyle(OutBuildTheme.halted)
            }
            Text(request.impact).foregroundStyle(.secondary)
        }
        .font(.system(size: 12.5))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }

    private func deletionResult(_ deletion: ProjectDeletion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(deletion.isPartial ? "The project was only partly deleted." : "The project was deleted.")
                .font(.system(size: 13, weight: .medium))
            if deletion.remote_deleted { Text("The shared project was deleted.") }
            Text(deletion.runtime_removed ? "OutBuild's data was removed from this folder." : "OutBuild's data is still in this folder.")
            ForEach(deletion.warnings ?? [], id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
        }
        .font(.system(size: 12.5))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func field(for event: SigningEvent) -> some View {
        let label = Self.label(for: event, folder: operation.client.project.lastPathComponent)
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12.5, weight: .medium))
            Group {
                if event.promptKind == .confirmProjectDelete {
                    TextField(label, text: $answer, prompt: Text(""))
                } else {
                    SecureField(label, text: $answer, prompt: Text(""))
                }
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit(submit)
            if !answer.isEmpty && !SigningProcess.accepts(answer) {
                Text("Use up to 1,000 bytes and no control characters.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func label(for event: SigningEvent, folder: String) -> String {
        switch event.promptKind {
        case .newPassphrase: "Choose a new passphrase"
        case .confirmPassphrase: "Type the new passphrase again"
        case .confirmProjectDelete: "Type the folder name, \(folder), to continue"
        case .passphrase where event.action == "agent.elevate-key": "Current elevated key passphrase"
        case .passphrase, nil: "Elevated key passphrase"
        }
    }

    private var canSubmit: Bool {
        guard case .prompt(let event) = operation.phase, SigningProcess.accepts(answer) else { return false }
        return event.promptKind != .confirmProjectDelete || answer == operation.client.project.lastPathComponent
    }

    private func submit() {
        guard canSubmit else { return }
        let text = answer
        answer = ""
        operation.answer(text)
    }

    @ViewBuilder private var buttons: some View {
        let tint = request.destructive ? OutBuildTheme.dangerTint : OutBuildTheme.signal
        HStack {
            switch operation.phase {
            case .review:
                Button(request.dismissLabel) { workspace.closeElevated(operation) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Continue") { Task { await workspace.confirmElevated(operation) } }
                    .outbuildGlassButton(prominent: true, tint: tint)
                    .disabled(!workspace.canMutate)
            case .working:
                Spacer()
            case .prompt(let event):
                Button("Cancel") { workspace.closeElevated(operation) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(Self.submitLabel(for: event), action: submit)
                    .outbuildGlassButton(prominent: true, tint: tint)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            case .finished:
                Spacer()
                Button("Close") { workspace.closeElevated(operation) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(minHeight: 28)
    }

    private static func submitLabel(for event: SigningEvent) -> String {
        switch event.promptKind {
        case .newPassphrase, .confirmPassphrase, .confirmProjectDelete: "Continue"
        case .passphrase where event.action == "project.delete": "Delete Project"
        case .passphrase, nil: "Sign"
        }
    }
}
