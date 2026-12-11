import SwiftUI

/// Team hub: principals, providers, and terminal launchers.
struct TeamView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case team = "Team"
        case providers = "Providers"
        case launchers = "Launchers"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var tab: Tab = .team
    @State private var renamingAgent: DetailedAgent?
    @State private var roleChange: AgentRoleChange?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                QuietFilterTabs(
                    options: Tab.allCases,
                    selection: $tab,
                    label: \.rawValue,
                    count: {
                        switch $0 {
                        case .team: return workspace.allAgents.count
                        case .providers: return workspace.allProviders.count
                        case .launchers: return nil
                        }
                    }
                )
                Spacer()
                tabPrimaryAction
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 11)

            Divider().overlay(OutBuildTheme.hairline)

            switch tab {
            case .team:
                teamList
            case .providers:
                providersList
            case .launchers:
                launchersView
            }
        }
        .background(OutBuildTheme.windowCanvas)
        .sheet(item: $renamingAgent) { agent in
            RenameAgentSheet(workspace: workspace, agent: agent)
        }
        .sheet(item: $roleChange) { change in
            SwitchRoleSheet(workspace: workspace, change: change)
        }
    }

    @ViewBuilder
    private var tabPrimaryAction: some View {
        switch tab {
        case .team:
            Button("Register Principal") { workspace.activeSheet = .registerAgent }
                .controlSize(.small)
        case .providers:
            Button("Add Provider") { workspace.activeSheet = .addProvider }
                .controlSize(.small)
        case .launchers:
            EmptyView()
        }
    }

    // MARK: - Team Principals (`agent *`)

    private var teamList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                let owners = workspace.allAgents.filter(\.isHuman)
                let agents = workspace.allAgents.filter { !$0.isHuman }

                if !owners.isEmpty {
                    GroupHeaderRow(title: "Owners & People", count: owners.count)
                        .padding(.horizontal, 16)
                    ForEach(owners) { agentRow($0) }
                }
                if !agents.isEmpty {
                    GroupHeaderRow(title: "Coding Agents", count: agents.count)
                        .padding(.horizontal, 16)
                    ForEach(agents) { agentRow($0) }
                }
            }
            .padding(.bottom, 28)
        }
        .outbuildScrollEdge(.top)
    }

    private func agentRow(_ agent: DetailedAgent) -> some View {
        let selected = workspace.selectedAgentID == agent.id
        let localProfile = workspace.profiles.first { $0.actor == agent.id }
        let activeTasks = workspace.allTasks.filter { $0.owner == agent.id && !$0.isArchived && $0.status != "COMPLETED" }.count

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                StatusGlyph(status: agent.status, size: 11)
                    .frame(width: 16)

                Image(systemName: agent.isHuman ? "person.crop.circle" : "cpu")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(agent.display_name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(agent.id)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .frame(width: 190, alignment: .leading)

                Text(agent.roleLabel.capitalized)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 100, alignment: .leading)

                Text(activeTasks > 0 ? "\(activeTasks) active" : "Idle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(activeTasks > 0 ? OutBuildTheme.signal : Color.secondary.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let key = agent.key_fingerprint {
                    Text(String(key.prefix(12)))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(width: 96, alignment: .trailing)
                }

                if let prof = localProfile, workspace.selectedProfile?.id != prof.id {
                    Button("Act As") {
                        Task { await workspace.selectProfile(prof.id) }
                    }
                    .controlSize(.small)
                } else if localProfile != nil {
                    Text("Active")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OutBuildTheme.verified)
                        .frame(width: 48, alignment: .trailing)
                }
            }
            .padding(.horizontal, 28)
            .frame(height: 46)
            .background(selected ? OutBuildTheme.selectionFill : Color.clear)
            .contentShape(Rectangle())
            .onTapGesture {
                workspace.selectedAgentID = agent.id
                workspace.showInspector = true
            }
            .contextMenu {
                agentContextMenu(agent, localProfile: localProfile)
            }

            Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
        }
    }

    @ViewBuilder
    private func agentContextMenu(_ agent: DetailedAgent, localProfile: LocalProfile?) -> some View {
        Button("Inspect Keys & Scopes") {
            workspace.selectedAgentID = agent.id
            workspace.showInspector = true
        }
        Button("Send Message…") { workspace.activeSheet = .composeMessage(replyTo: agent.id) }
        if let prof = localProfile {
            Button("Act as \(agent.display_name)") { Task { await workspace.selectProfile(prof.id) } }
        }
        Divider()
        Button("Rename…") { renamingAgent = agent }
        Button("Suspend") { Task { _ = await workspace.suspendAgent(id: agent.id) } }
        Divider()
        Button("Activate…") { roleChange = AgentRoleChange(agent: agent, activate: true) }
        .disabled(!workspace.canMutate)
        if workspace.selectedProfile?.actor == agent.id {
            Button("Switch My Role…") { roleChange = AgentRoleChange(agent: agent, activate: false) }
            Button("Rotate My Signing Key…") {
                workspace.promptElevated(
                    title: "Rotate Signing Key",
                    summary: "Rotate the primary Ed25519 key for \(agent.id).",
                    impact: "Replaces the active signing key fingerprint for future events.",
                    command: ["agent", "rotate-key"]
                )
            }
            Button("Register My Elevated Key…") {
                workspace.promptElevated(
                    title: "Register Elevated Key",
                    summary: "Register a dedicated elevated signing key for \(agent.id).",
                    impact: "Requires elevated signatures for sensitive governance operations.",
                    command: ["agent", "elevate-key"]
                )
            }
        }
        Divider()
        Button("Revoke Principal (Privileged)…", role: .destructive) {
            workspace.promptElevated(
                title: "Revoke \(agent.display_name)",
                summary: "Permanently revoke \(agent.id)'s access to this project.",
                impact: "Blocks all future signatures from \(agent.id).",
                command: ["agent", "revoke", "--id", agent.id, "--reason", "Revoked via OutBuild Desktop"],
                destructive: true
            )
        }
        Button("Delete Principal (Privileged)…", role: .destructive) {
            workspace.promptElevated(
                title: "Delete \(agent.display_name)",
                summary: "Delete unactivated/candidate principal \(agent.id).",
                impact: "Removes principal record from active state.",
                command: ["agent", "delete", "--id", agent.id, "--reason", "Deleted via OutBuild Desktop"],
                destructive: true
            )
        }
    }


    // MARK: - Providers (`provider *`)

    private var providersList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(workspace.allProviders) { provider in
                    HStack(spacing: 12) {
                        StatusGlyph(status: provider.status, size: 11)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(provider.display_name ?? provider.name)
                                    .font(.system(size: 13, weight: .medium))
                                Text(provider.name)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            if let desc = provider.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(provider.isBuiltIn ? "Built-in" : "Custom")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)

                        Text("\(provider.agentList.count) agents")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 72, alignment: .trailing)

                        if !provider.isBuiltIn && provider.status != "RETIRED" {
                            Button("Retire") {
                                Task { _ = await workspace.retireProvider(name: provider.name, reason: "Retired via desktop") }
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 28)
                    .frame(height: 46)
                    Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                }
            }
        }
        .outbuildScrollEdge(.top)
    }

    // MARK: - Terminal Launchers (`mcp`, `tui`)

    private var launchersView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick Launchers")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    launcherButton("OutBuild TUI", symbol: "terminal") {
                        Task { await workspace.openInTerminal(["tui"]) }
                    }
                    launcherButton("MCP Server (Terminal)", symbol: "cable.connector") {
                        Task { await workspace.openInTerminal(["mcp"]) }
                    }
                }
                .disabled(workspace.project == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
        }
        .outbuildScrollEdge(.top)
    }

    private func launcherButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
        }
        .controlSize(.regular)
    }
}

private struct RenameAgentSheet: View {
    @ObservedObject var workspace: Workspace
    let agent: DetailedAgent
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Rename \(agent.id)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField("Display Name", text: $newName)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Rename") {
                    Task {
                        if await workspace.renameAgent(id: agent.id, displayName: newName) { dismiss() }
                    }
                }
                .outbuildGlassButton(prominent: true)
                .disabled(newName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { newName = agent.display_name }
    }
}

private struct AgentRoleChange: Identifiable {
    let agent: DetailedAgent
    let activate: Bool
    var id: String { agent.id }
}

private struct SwitchRoleSheet: View {
    @ObservedObject var workspace: Workspace
    let change: AgentRoleChange
    @Environment(\.dismiss) private var dismiss
    @State private var role = ""
    @State private var scopes = ""
    @State private var capabilities = ""

    private var title: String { change.activate ? "Activate Agent" : "Switch My Role" }

    var body: some View {
        Form {
            Section {
                LabeledContent("Agent", value: change.agent.display_name)
                TextField("Role", text: $role)
                if change.activate {
                    TextField("Scopes (comma separated)", text: $scopes)
                    TextField("Capabilities (comma separated)", text: $capabilities)
                }
            }
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Review") {
                    let role = role.trimmingCharacters(in: .whitespacesAndNewlines)
                    let agent = change.agent
                    var args = ["agent", "switch-role", "--role", role]
                    if change.activate {
                        args = ["agent", "activate", "--id", agent.id, "--role", role]
                        for scope in entries(scopes) { args += ["--scope", scope] }
                        for capability in entries(capabilities) { args += ["--capability", capability] }
                    }
                    dismiss()
                    workspace.promptElevated(
                        title: title,
                        summary: "\(agent.display_name) will use the role \(role).",
                        impact: "Changes authorization for future signed events.",
                        command: args
                    )
                }
                .outbuildGlassButton(prominent: true)
                .disabled(!workspace.canMutate || role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .onAppear {
            role = change.agent.role ?? ""
            scopes = change.agent.scopeList.joined(separator: ", ")
            capabilities = change.agent.capabilityList.joined(separator: ", ")
        }
    }

    private func entries(_ values: String) -> [String] {
        values.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
