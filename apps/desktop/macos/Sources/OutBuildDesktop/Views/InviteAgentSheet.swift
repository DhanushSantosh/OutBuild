import SwiftUI

/// Invites a coding agent (RFC 0052). The invitation line is for the agent's
/// own terminal and exists only here, so the sheet stays open to show it.
struct InviteAgentSheet: View {
    @ObservedObject var workspace: Workspace
    /// Shown at the end of adding a project, where it can be skipped.
    var isFirst = false
    /// What OutBuild Agent suggested. The person can change any of it.
    var draft: AgentInviteDraft?
    @Environment(\.dismiss) private var dismiss

    @State private var provider = "claude"
    @State private var id = ""
    @State private var role = ""
    @State private var scopes = ""
    @State private var expiry = "30m"
    @State private var invitation: AgentInvitation?

    var body: some View {
        VStack(spacing: 0) {
            if let invitation {
                InvitationLine(workspace: workspace, invitation: invitation) { dismiss() }
            } else {
                form
            }
        }
        .frame(width: 500, height: 440)
        .interactiveDismissDisabled(invitation != nil)
        .onAppear {
            guard let draft else { return id = workspace.suggestedAgentID(for: provider) }
            (provider, id, role, scopes) = (draft.provider, draft.id, draft.role, draft.scopes.joined(separator: ", "))
        }
        .onChange(of: provider) { if provider != draft?.provider { id = workspace.suggestedAgentID(for: provider) } }
    }

    @ViewBuilder private var form: some View {
        SheetHeader(title: isFirst ? "Invite Your First Agent" : "Invite Agent",
                    subtitle: "The agent joins by itself, with the role and scopes you choose")
        Form {
            Section("Agent") {
                ProviderPicker(workspace: workspace, selection: $provider)
                TextField("Agent ID", text: $id)
                TextField("Role", text: $role, prompt: Text("Reviewer"))
                TextField("Scopes (comma-separated, optional)", text: $scopes)
            }
            Section("Invitation") {
                Picker("Expires after", selection: $expiry) {
                    Text("30 minutes").tag("30m")
                    Text("1 hour").tag("1h")
                    Text("4 hours").tag("4h")
                    Text("24 hours").tag("24h")
                }
            }
        }
        .formStyle(.grouped).outbuildScrollEdge()
        SheetFooter(
            primaryLabel: "Invite", disabled: trimmed(id).isEmpty || trimmed(role).isEmpty || !workspace.canMutate,
            cancelLabel: isFirst ? "Not Now" : "Cancel", onCancel: { dismiss() }
        ) {
            Task {
                invitation = await workspace.inviteAgent(
                    id: trimmed(id), role: trimmed(role),
                    scopes: scopes.split(separator: ",").map { trimmed(String($0)) }.filter { !$0.isEmpty },
                    expires: expiry
                )
            }
        }
    }

    private func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// The only place an invitation's line is ever shown.
struct InvitationLine: View {
    @ObservedObject var workspace: Workspace
    let invitation: AgentInvitation
    let onDone: () -> Void

    var body: some View {
        SheetHeader(title: "Invitation Ready", subtitle: "\(invitation.agent_id) can join once, as \(invitation.role.capitalized)")
        VStack(alignment: .leading, spacing: 12) {
            Text("Run this line in the agent's terminal, in its copy of the project, before you start the agent. Then ask the agent to join OutBuild.")
            ScrollView {
                Text(invitation.launchLine)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .outbuildScrollEdge()
            .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
            Label("Anyone with this line can join as \(invitation.agent_id). It is shown only once and expires \(OutBuildDates.relative(invitation.expiresDate)).", systemImage: "key")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, OutBuildMetrics.sheet)
        .frame(maxHeight: .infinity, alignment: .top)
        HStack {
            Button("Copy Line", systemImage: "doc.on.doc") {
                workspace.copySecret(invitation.launchLine, label: "the invitation")
            }
            Spacer()
            Button("Done", action: onDone)
                .outbuildGlassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, OutBuildMetrics.sheet)
        .padding(.vertical, 14)
    }
}

/// The providers an agent of this project can have.
struct ProviderPicker: View {
    @ObservedObject var workspace: Workspace
    @Binding var selection: String

    var body: some View {
        Picker("Provider", selection: $selection) {
            ForEach(["claude", "codex", "opencode"], id: \.self) { name in
                Text(name == "opencode" ? "OpenCode" : name.capitalized).tag(name)
            }
            ForEach(workspace.allProviders.filter { !$0.isBuiltIn && $0.status == "ACTIVE" }) { custom in
                Text(custom.display_name ?? custom.name).tag(custom.name)
            }
        }
    }
}
