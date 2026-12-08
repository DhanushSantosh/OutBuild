import SwiftUI

/// Full-width agent invocation orchestration queue, live `invocation listen` stream,
/// and per-agent `invocation policy` editor (100% parity with `outbuild invocation *`).
struct InvocationsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case active = "Active"
        case completed = "History"
        case policies = "Policies"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var tab: Tab = .active
    @State private var editingPolicyAgent: String?

    private var filteredInvocations: [DetailedInvocation] {
        let activeStates: Set<String> = ["QUEUED", "PENDING", "CLAIMED", "RUNNING", "DEFERRED", "WAITING"]
        let base = workspace.allInvocations.filter { inv in
            let isOpen = activeStates.contains(inv.status.uppercased())
            return tab == .active ? isOpen : !isOpen
        }
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.instruction.localizedCaseInsensitiveContains(q)
                || $0.target.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
        }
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
                        case .active: return workspace.openInvocationCount
                        case .completed: return max(0, workspace.allInvocations.count - workspace.openInvocationCount)
                        case .policies: return workspace.invocationPolicies.count
                        }
                    }
                )

                Spacer()

                Button {
                    Task { _ = await workspace.claimNextInvocation() }
                } label: {
                    Label("Claim Next", systemImage: "arrow.down.circle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(workspace.busy || workspace.isReadOnly)

                Button {
                    workspace.toggleInvocationListen()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(workspace.invocationListenActive ? OutBuildTheme.verified : Color.secondary.opacity(0.4))
                            .frame(width: 6.5, height: 6.5)
                        Text(workspace.invocationListenActive ? "Listening" : "Listen")
                            .font(.system(size: 12, weight: workspace.invocationListenActive ? .medium : .regular))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(workspace.invocationListenActive ? .primary : .secondary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 11)

            Divider().overlay(OutBuildTheme.hairline)

            if tab == .policies {
                policiesView
            } else {
                queueListView
            }
        }
        .background(OutBuildTheme.windowCanvas)
        .sheet(item: Binding(
            get: { editingPolicyAgent.map(PolicyAgentBox.init) },
            set: { editingPolicyAgent = $0?.id }
        )) { box in
            InvocationPolicySheet(workspace: workspace, agentID: box.id, existing: workspace.invocationPolicies[box.id])
        }
    }

    @ViewBuilder
    private var queueListView: some View {
        if filteredInvocations.isEmpty {
            ContentUnavailableView {
                Label(tab == .active ? "No Active Invocations" : "No Past Invocations", systemImage: "bolt.horizontal")
            } description: {
                Text("Dispatch a bounded instruction to an agent runtime or start listening.")
            } actions: {
                Button("Request Invocation") {
                    workspace.activeSheet = .requestInvocation()
                }
                .outbuildGlassButton(prominent: true)
                .controlSize(.regular)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredInvocations) { inv in
                        invocationRow(inv)
                        Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                    }
                }
                .padding(.vertical, 6)
            }
            .outbuildScrollEdge(.top)
        }
    }

    private func invocationRow(_ inv: DetailedInvocation) -> some View {
        let selected = workspace.selectedInvocationID == inv.id
        return HStack(spacing: 12) {
            StatusGlyph(status: inv.status, size: 13)
                .frame(width: 16)

            Text(inv.target)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 105, alignment: .leading)
                .lineLimit(1)

            Text(inv.instruction)
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.92))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(inv.priority.capitalized)
                .font(.system(size: 11.5))
                .foregroundStyle(OutBuildTheme.statusColor(inv.priority))
                .frame(width: 58, alignment: .trailing)

            Text(inv.status.replacingOccurrences(of: "_", with: " ").capitalized)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)

            Text(OutBuildDates.shortStamp(inv.updatedDate ?? inv.createdDate))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 28)
        .frame(height: 40)
        .background(selected ? OutBuildTheme.selectionFill : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selectedInvocationID = inv.id
            workspace.showInspector = true
        }
        .contextMenu {
            Button("Inspect Delivery Evidence") {
                workspace.selectedInvocationID = inv.id
                workspace.showInspector = true
            }
            Divider()
            Button("Claim") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "claim") } }
            Button("Start") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "start") } }
            Button("Complete") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "complete") } }
            Button("Resume") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "resume") } }
            Button("Redeliver") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "redeliver") } }
            Button("Defer 10m") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "defer", retryIn: "10m") } }
            Divider()
            Button("Reject") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "reject", reason: "Rejected from desktop") } }
            Button("Expire") { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "expire", reason: "Expired from desktop") } }
            Button("Cancel", role: .destructive) { Task { _ = await workspace.transitionInvocation(id: inv.id, verb: "cancel", reason: "Cancelled from desktop") } }
        }
    }

    private var policiesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GroupHeaderRow(title: "Agent Invocation Policies", count: workspace.allAgents.count)
                    .padding(.horizontal, 16)

                ForEach(workspace.allAgents) { agent in
                    let policy = workspace.invocationPolicies[agent.id]
                    HStack(spacing: 12) {
                        Image(systemName: agent.isHuman ? "person.crop.circle" : "cpu")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 18)

                        Text(agent.display_name)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 140, alignment: .leading)

                        Text(policy?.mode ?? "Default")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 120, alignment: .leading)

                        Text(policy?.default_consumer_mode ?? "EITHER")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Button("Edit Policy") {
                            editingPolicyAgent = agent.id
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 28)
                    .frame(height: 42)
                    Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                }
            }
            .padding(.bottom, 24)
        }
        .outbuildScrollEdge(.top)
    }
}

private struct PolicyAgentBox: Identifiable {
    let id: String
}

private struct InvocationPolicySheet: View {
    @ObservedObject var workspace: Workspace
    let agentID: String
    let existing: DetailedInvocationPolicy?
    @Environment(\.dismiss) private var dismiss

    @State private var mode: String
    @State private var defaultConsumer: String
    @State private var trustedActors: String
    @State private var allowedScopes: String
    @State private var requireHuman: Bool

    init(workspace: Workspace, agentID: String, existing: DetailedInvocationPolicy?) {
        self.workspace = workspace
        self.agentID = agentID
        self.existing = existing
        _mode = State(initialValue: existing?.mode ?? "TRUSTED_ACTORS")
        _defaultConsumer = State(initialValue: existing?.default_consumer_mode ?? "EITHER")
        _trustedActors = State(initialValue: (existing?.trusted_actors ?? []).joined(separator: ", "))
        _allowedScopes = State(initialValue: (existing?.allowed_scopes ?? []).joined(separator: ", "))
        _requireHuman = State(initialValue: existing?.require_human_for_sensitive ?? true)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Invocation Policy · \(agentID)")
                    .font(.system(size: 15.5, weight: .semibold))
                Text("Controls who can invoke this agent and which runtime mode is preferred")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            Form {
                Section("Policy") {
                    Picker("Mode", selection: $mode) {
                        Text("Disabled").tag("DISABLED")
                        Text("Approval Required").tag("APPROVAL_REQUIRED")
                        Text("Trusted Actors").tag("TRUSTED_ACTORS")
                        Text("Auto Allowed").tag("AUTO_ALLOWED")
                    }
                    Picker("Default Consumer", selection: $defaultConsumer) {
                        Text("Either").tag("EITHER")
                        Text("Interactive Only").tag("INTERACTIVE_ONLY")
                        Text("Worker Only").tag("WORKER_ONLY")
                    }
                    TextField("Trusted actors (comma-separated)", text: $trustedActors)
                    TextField("Allowed scopes (comma-separated)", text: $allowedScopes)
                    Toggle("Require human approval for sensitive operations", isOn: $requireHuman)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save Policy") {
                    let actors = trustedActors.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    let scopes = allowedScopes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    Task {
                        if await workspace.setInvocationPolicy(agentID: agentID, mode: mode, defaultConsumer: defaultConsumer, trustedActors: actors, allowedScopes: scopes, requireHuman: requireHuman) {
                            dismiss()
                        }
                    }
                }
                .outbuildGlassButton(prominent: true)
            }
            .padding(20)
        }
        .frame(width: 500, height: 390)
    }
}
