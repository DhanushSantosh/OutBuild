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
    private var tab: Tab { workspace.teamTab }
    @State private var roleChange: AgentRoleChange?

    var body: some View {
        VStack(spacing: 0) {
            PageHeading(workspace.page.rawValue, "Select a participant to see their work, permissions and signing keys.")
            HStack(spacing: 12) {
                QuietFilterTabs(
                    options: Tab.allCases,
                    selection: $workspace.teamTab,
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
            .outbuildBar()

            PanelSwap(selection: tab) {
                switch tab {
                case .team:
                    teamList
                case .providers:
                    providersList
                case .launchers:
                    launchersView
                }
            }
        }
        .background(OutBuildTheme.windowCanvas)
        .sheet(item: $roleChange) { change in
            SwitchRoleSheet(workspace: workspace, change: change)
        }
    }

    @ViewBuilder
    private var tabPrimaryAction: some View {
        switch tab {
        case .team:
            Button("Add Agent or Person…") { workspace.activeSheet = .registerAgent }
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
                    ForEach(owners) { agentRow($0) }
                }
                if !agents.isEmpty {
                    GroupHeaderRow(title: "Coding Agents", count: agents.count)
                    ForEach(agents) { agentRow($0) }
                }
            }
            .padding(.bottom, OutBuildMetrics.gutter)
        }
        .outbuildScrollEdge(.top)
    }

    private func agentRow(_ agent: DetailedAgent) -> some View {
        let selected = workspace.selectedAgentID == agent.id
        let activeTasks = workspace.allTasks.filter { $0.owner == agent.id && !$0.isArchived && !["COMPLETED", "CANCELLED"].contains($0.status) }.count

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                StatusGlyph(status: agent.status, size: 11)
                    .frame(width: 16)

                ProviderMark(actor: agent.id, size: 28, human: agent.isHuman)
                VStack(alignment: .leading, spacing: 4) {
                    Text(agent.displayLabel).font(.headline)
                    Text("\(agent.id)  ·  \(agent.roleLabel.capitalized)").font(.callout).foregroundStyle(.secondary)
                    Text("\(activeTasks) active tasks").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button("Message", systemImage: "bubble.left") {
                    workspace.activeSheet = .composeMessage(replyTo: agent.id)
                }.labelStyle(.iconOnly).help("Message \(agent.displayLabel)")
                Menu("Agent actions", systemImage: "ellipsis.circle") {
                    agentContextMenu(agent)
                }.labelStyle(.iconOnly).fixedSize()
                if workspace.selectedProfile?.actor == agent.id {
                    Text("Owner")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OutBuildTheme.verified)
                        .frame(width: 48, alignment: .trailing)
                }
            }
            .padding(.horizontal, OutBuildMetrics.gutter)
            .padding(.vertical, 12)
            .background(selected ? OutBuildTheme.selectionFill : Color.clear)
            .contentShape(Rectangle())
            .onTapGesture {
                workspace.selectedAgentID = agent.id
                workspace.showInspector = true
            }
            .accessibilityAction(named: "Inspect") {
                workspace.selectedAgentID = agent.id
                workspace.showInspector = true
            }
            .contextMenu {
                agentContextMenu(agent)
            }

            Hairline().padding(.leading, OutBuildMetrics.gutter)
        }
    }

    @ViewBuilder
    private func agentContextMenu(_ agent: DetailedAgent) -> some View {
        Button("Inspect Keys & Scopes") {
            workspace.selectedAgentID = agent.id
            workspace.showInspector = true
        }
        Button("Send Message…") { workspace.activeSheet = .composeMessage(replyTo: agent.id) }
        Divider()
        Button("Rename…") { workspace.activeSheet = .renameAgent(id: agent.id) }
        Button("Suspend") { Task { _ = await workspace.suspendAgent(id: agent.id) } }
        Divider()
        Button("Activate…") { roleChange = AgentRoleChange(agent: agent, activate: true) }
        .disabled(!workspace.canMutate)
        if workspace.selectedProfile?.actor == agent.id {
            Button("Switch My Role…") { roleChange = AgentRoleChange(agent: agent, activate: false) }
            Button("Rotate My Signing Key…") {
                workspace.promptElevated(SigningRequest(
                    title: "Rotate Signing Key",
                    summary: "Rotate the primary Ed25519 key for \(agent.id).",
                    impact: "Replaces the active signing key fingerprint for future events.",
                    command: ["agent", "rotate-key"], action: "agent.rotate-key", target: agent.id
                ))
            }
            let hasKey = agent.elevated_key_fingerprint?.isEmpty == false
            Button(hasKey ? "Replace My Elevated Key…" : "Set Up My Elevated Key…") {
                workspace.promptElevated(SigningRequest(
                    title: hasKey ? "Replace Elevated Key" : "Set Up Elevated Key",
                    summary: hasKey
                        ? "Replace the elevated key for \(agent.id). You choose a new passphrase, then enter the current one."
                        : "Create an elevated key for \(agent.id), protected by a passphrase you choose.",
                    impact: "Owner actions, such as approving releases and activating agents, will ask for this passphrase. It cannot be recovered if you forget it.",
                    command: ["agent", "elevate-key"], action: "agent.elevate-key", target: agent.id
                ))
            }
        }
        Divider()
        Button("Revoke Principal (Privileged)…", role: .destructive) {
            workspace.promptElevated(SigningRequest(
                title: "Revoke \(agent.displayLabel)",
                summary: "Permanently revoke \(agent.id)'s access to this project.",
                impact: "Blocks all future signatures from \(agent.id).",
                command: ["agent", "revoke", "--id", agent.id, "--reason", "Revoked via OutBuild Desktop"],
                action: "agent.revoke", target: agent.id, destructive: true
            ))
        }
        Button("Delete Principal (Privileged)…", role: .destructive) {
            workspace.promptElevated(SigningRequest(
                title: "Delete \(agent.displayLabel)",
                summary: "Delete unactivated/candidate principal \(agent.id).",
                impact: "Removes principal record from active state.",
                command: ["agent", "delete", "--id", agent.id, "--reason", "Deleted via OutBuild Desktop"],
                action: "agent.delete", target: agent.id, destructive: true
            ))
        }
    }


    // MARK: - Providers (`provider *`)

    private var providersList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(workspace.allProviders) { provider in
                    HStack(spacing: 12) {
                        ProviderMark(actor: provider.name, size: 18)
                        StatusGlyph(status: provider.status, size: 11)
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
                                    .fixedSize(horizontal: false, vertical: true)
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
                    .padding(.horizontal, OutBuildMetrics.gutter)
                    .padding(.vertical, 12)
                    Hairline().padding(.leading, OutBuildMetrics.gutter)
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
            .padding(.horizontal, OutBuildMetrics.gutter)
            .padding(.vertical, OutBuildMetrics.gutter)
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

struct RenameAgentSheet: View {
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
                .disabled(newName.isEmpty || !workspace.canMutate)
            }
        }
        .padding(OutBuildMetrics.sheet)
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
                LabeledContent("Agent", value: change.agent.displayLabel)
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
                    workspace.promptElevated(SigningRequest(
                        title: title,
                        summary: "\(agent.displayLabel) will use the role \(role).",
                        impact: "Changes authorization for future signed events.",
                        command: args, action: change.activate ? "agent.activate" : "agent.switch-role", target: agent.id
                    ))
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
