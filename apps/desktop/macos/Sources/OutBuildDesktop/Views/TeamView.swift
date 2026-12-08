import SwiftUI

/// Unified Control Plane hub for Team Principals, Agent Runtimes, Providers, and Live Process Launchers.
/// Covers 100% of `agent *`, `runtime *`, `provider *`, and `live *` CLI capabilities.
struct TeamView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case team = "Team"
        case runtimes = "Runtimes"
        case providers = "Providers"
        case live = "Live Processes"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @ObservedObject private var processes: ManagedProcessController
    @State private var tab: Tab = .team
    @State private var renamingAgent: DetailedAgent?
    @State private var switchRoleAgent: DetailedAgent?
    @State private var selectedLogProcessID: String?

    init(workspace: Workspace) {
        self.workspace = workspace
        self._processes = ObservedObject(wrappedValue: workspace.processController)
    }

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
                        case .runtimes: return workspace.allRuntimes.count
                        case .providers: return workspace.allProviders.count
                        case .live: return processes.processes.filter(\.running).count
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
            case .runtimes:
                runtimesList
            case .providers:
                providersList
            case .live:
                liveProcessesView
            }
        }
        .background(OutBuildTheme.windowCanvas)
        .sheet(item: $renamingAgent) { agent in
            RenameAgentSheet(workspace: workspace, agent: agent)
        }
        .sheet(item: $switchRoleAgent) { agent in
            SwitchRoleSheet(workspace: workspace, agent: agent)
        }
    }

    @ViewBuilder
    private var tabPrimaryAction: some View {
        switch tab {
        case .team:
            Button("Register Principal") { workspace.activeSheet = .registerAgent }
                .controlSize(.small)
        case .runtimes:
            Button("Register Runtime") { workspace.activeSheet = .registerRuntime }
                .controlSize(.small)
        case .providers:
            Button("Add Provider") { workspace.activeSheet = .addProvider }
                .controlSize(.small)
        case .live:
            Button("Stop All") { processes.stopAll() }
                .controlSize(.small)
                .disabled(processes.processes.filter(\.running).isEmpty)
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
        Button("Request Invocation…") { workspace.activeSheet = .requestInvocation(target: agent.id) }
        if let prof = localProfile {
            Button("Act as \(agent.display_name)") { Task { await workspace.selectProfile(prof.id) } }
        }
        Divider()
        Button("Rename…") { renamingAgent = agent }
        Button("Suspend") { Task { _ = await workspace.suspendAgent(id: agent.id, reason: "Suspended from desktop") } }
        Divider()
        Button("Activate (Privileged)…") {
            workspace.promptElevated(
                title: "Activate \(agent.display_name)",
                summary: "Activate principal \(agent.id) in this project.",
                impact: "Grants \(agent.roleLabel) signing privileges.",
                command: ["agent", "activate", "--id", agent.id]
            )
        }
        Button("Switch Role (Privileged)…") { switchRoleAgent = agent }
        Button("Rotate Signing Key (Privileged)…") {
            workspace.promptElevated(
                title: "Rotate Signing Key",
                summary: "Rotate the primary Ed25519 key for \(agent.id).",
                impact: "Replaces the active signing key fingerprint for future events.",
                command: ["agent", "rotate-key", "--id", agent.id]
            )
        }
        Button("Register Elevated Key (Privileged)…") {
            workspace.promptElevated(
                title: "Register Elevated Key",
                summary: "Register a dedicated elevated signing key for \(agent.id).",
                impact: "Requires elevated signatures for sensitive governance operations.",
                command: ["agent", "elevate-key", "--id", agent.id]
            )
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

    // MARK: - Runtimes (`runtime *`)

    @ViewBuilder
    private var runtimesList: some View {
        if workspace.allRuntimes.isEmpty {
            ContentUnavailableView(
                "No Runtimes Registered",
                systemImage: "server.rack",
                description: Text("Register a worker or interactive runtime to deliver agent invocations.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(workspace.allRuntimes) { rt in
                        HStack(spacing: 12) {
                            StatusGlyph(status: rt.status, size: 11)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rt.id)
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                Text("\(rt.agent_id) · \(rt.connector) · \(rt.kind)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text(rt.health.capitalized)
                                .font(.system(size: 11.5))
                                .foregroundStyle(OutBuildTheme.statusColor(rt.health))
                                .frame(width: 72, alignment: .trailing)

                            Menu("Actions") {
                                Button("Send Heartbeat") { Task { _ = await workspace.runtimeOperation(id: rt.id, verb: "heartbeat", health: "HEALTHY") } }
                                Button("Drain") { Task { _ = await workspace.runtimeOperation(id: rt.id, verb: "drain", reason: "Drained via desktop") } }
                                Button("Resume") { Task { _ = await workspace.runtimeOperation(id: rt.id, verb: "resume") } }
                                Button("Verify Adapter") { Task { _ = await workspace.verifyRuntimeAdapter(adapter: rt.connector, executable: "") } }
                                Divider()
                                if let proj = workspace.project {
                                    Button("Start Worker Process") {
                                        processes.start(id: "worker-\(rt.id)", title: "Worker · \(rt.id)", project: proj, profile: workspace.selectedProfile, command: ["runtime", "worker", "--id", rt.id])
                                        tab = .live
                                    }
                                    Button("Open Interactive Session in Terminal") {
                                        ManagedProcessController.openInTerminal(project: proj, profile: workspace.selectedProfile, command: ["runtime", "interactive-session", "--id", rt.id])
                                    }
                                }
                                Divider()
                                Button("Revoke", role: .destructive) { Task { _ = await workspace.runtimeOperation(id: rt.id, verb: "revoke", reason: "Revoked via desktop") } }
                                Button("Delete", role: .destructive) { Task { _ = await workspace.runtimeOperation(id: rt.id, verb: "delete", reason: "Deleted via desktop") } }
                            }
                            .fixedSize()
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 28)
                        .frame(height: 50)
                        Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                    }
                }
            }
            .outbuildScrollEdge(.top)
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

    // MARK: - Live Process & Terminal Launchers (`live serve/attach`, `runtime worker/interactive-*`, `mcp`, `tui`)

    private var liveProcessesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let proj = workspace.project {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Quick Launchers")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            launcherButton("Live Broker (Claude)", symbol: "antenna.radiowaves.left.and.right") {
                                processes.start(id: "live-claude", title: "Live Broker · Claude", project: proj, profile: workspace.selectedProfile, command: ["live", "serve", "--provider", "claude"])
                            }
                            launcherButton("Live Broker (Codex)", symbol: "antenna.radiowaves.left.and.right") {
                                processes.start(id: "live-codex", title: "Live Broker · Codex", project: proj, profile: workspace.selectedProfile, command: ["live", "serve", "--provider", "codex"])
                            }
                            launcherButton("OutBuild TUI", symbol: "terminal") {
                                ManagedProcessController.openInTerminal(project: proj, profile: workspace.selectedProfile, command: ["tui"])
                            }
                            launcherButton("MCP Server (Terminal)", symbol: "cable.connector") {
                                ManagedProcessController.openInTerminal(project: proj, profile: workspace.selectedProfile, command: ["mcp"])
                            }
                        }
                    }
                }

                Divider().overlay(OutBuildTheme.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Managed Background Processes")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if processes.processes.isEmpty {
                        Text("No background brokers or workers started in this session.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(processes.processes) { proc in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    StatusGlyph(status: proc.running ? "ONLINE" : "OFFLINE", size: 10)
                                    Text(proc.title)
                                        .font(.system(size: 13, weight: .medium))
                                    Text(proc.running ? "Running" : "Stopped (exit \(proc.exitCode ?? 0))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button(selectedLogProcessID == proc.id ? "Hide Logs" : "Logs") {
                                        selectedLogProcessID = selectedLogProcessID == proc.id ? nil : proc.id
                                    }
                                    .controlSize(.small)
                                    if proc.running {
                                        Button("Stop") { processes.stop(id: proc.id) }
                                            .controlSize(.small)
                                    }
                                }

                                if selectedLogProcessID == proc.id {
                                    ScrollView {
                                        Text(proc.logs.joined(separator: "\n"))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(10)
                                    }
                                    .frame(maxHeight: 180)
                                    .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                            .padding(.vertical, 6)
                            Divider().overlay(OutBuildTheme.hairline)
                        }
                    }
                }
            }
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

private struct SwitchRoleSheet: View {
    @ObservedObject var workspace: Workspace
    let agent: DetailedAgent
    @Environment(\.dismiss) private var dismiss
    @State private var role = "MEMBER"
    @State private var reason = ""

    var body: some View {
        VStack(spacing: 14) {
            Text("Switch Role · \(agent.display_name)")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("New Role", selection: $role) {
                ForEach(["OWNER", "ORCHESTRATOR", "MEMBER", "REVIEWER", "OBSERVER"], id: \.self) {
                    Text($0.capitalized).tag($0)
                }
            }
            TextField("Reason", text: $reason)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Continue to Signer…") {
                    dismiss()
                    var args = ["agent", "switch-role", "--id", agent.id, "--role", role]
                    if !reason.isEmpty { args += ["--reason", reason] }
                    workspace.promptElevated(
                        title: "Switch Role to \(role.capitalized)",
                        summary: "Change \(agent.display_name)'s project role from \(agent.roleLabel) to \(role).",
                        impact: "Alters authorization boundaries for all future events signed by \(agent.id).",
                        command: args
                    )
                }
                .outbuildGlassButton(prominent: true)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { role = agent.roleLabel }
    }
}
