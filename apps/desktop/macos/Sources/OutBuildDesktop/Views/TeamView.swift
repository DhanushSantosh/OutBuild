import SwiftUI

struct TeamView: View {
    @ObservedObject var workspace: Workspace

    private var agents: [DetailedAgent] {
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return workspace.allAgents }
        return workspace.allAgents.filter {
            $0.display_name.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
                || $0.roleLabel.localizedCaseInsensitiveContains(q)
                || $0.scopeList.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }
    }

    private var selectedAgent: DetailedAgent? {
        if let id = workspace.selectedAgentID, let found = agents.first(where: { $0.id == id }) {
            return found
        }
        return agents.first
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 250, idealWidth: 290, maxWidth: 360)

            detailPane
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OutBuildTheme.readingCanvas)
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("TEAM & AGENTS")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(agents.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().overlay(OutBuildTheme.hairline)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(agents) { agent in
                        agentRow(agent, selected: selectedAgent?.id == agent.id)
                    }
                }
                .padding(8)
            }
            .outbuildScrollEdge()
        }
        .background(OutBuildTheme.listCanvas)
    }

    private func agentRow(_ agent: DetailedAgent, selected: Bool) -> some View {
        let activeCount = workspace.allTasks.filter { $0.owner == agent.id && $0.status == "IN_PROGRESS" }.count
        return Button {
            workspace.selectedAgentID = agent.id
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(agent.isHuman ? OutBuildTheme.signal.opacity(0.16) : OutBuildTheme.subtleFill)
                        .frame(width: 30, height: 30)
                    Image(systemName: agent.isHuman ? "person.fill" : "cpu")
                        .font(.system(size: 12.5))
                        .foregroundStyle(agent.isHuman ? OutBuildTheme.signal : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.display_name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if workspace.currentActor == agent.id {
                            Text("YOU")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(OutBuildTheme.signal)
                        }
                    }
                    Text(agent.roleLabel)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if activeCount > 0 {
                    Text("\(activeCount) active")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(OutBuildTheme.signal)
                } else {
                    Circle()
                        .fill(OutBuildTheme.statusColor(agent.status))
                        .frame(width: 6.5, height: 6.5)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? OutBuildTheme.selectionFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let agent = selectedAgent {
            let assigned = workspace.allTasks.filter { $0.owner == agent.id && $0.status != "COMPLETED" && $0.status != "CANCELLED" }
            let localProfile = workspace.profiles.first(where: { $0.actor == agent.id })

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(agent.isHuman ? OutBuildTheme.signal.opacity(0.18) : OutBuildTheme.subtleFill)
                                .frame(width: 48, height: 48)
                            Image(systemName: agent.isHuman ? "person.fill" : "cpu")
                                .font(.system(size: 20))
                                .foregroundStyle(agent.isHuman ? OutBuildTheme.signal : .primary)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(agent.display_name)
                                .font(.system(size: 22, weight: .semibold))
                            HStack(spacing: 8) {
                                ScopeChip(text: agent.roleLabel, tint: OutBuildTheme.signal)
                                StatusDotLabel(status: agent.status)
                            }
                        }

                        Spacer()

                        if let localProfile {
                            let isCurrent = workspace.selectedProfile?.id == localProfile.id
                            Button {
                                Task { await workspace.selectProfile(localProfile.id) }
                            } label: {
                                Label(
                                    isCurrent ? "Active Profile" : "Act as \(localProfile.actor)",
                                    systemImage: isCurrent ? "checkmark.circle.fill" : "key.fill"
                                )
                            }
                            .outbuildGlassButton(prominent: !isCurrent)
                            .disabled(isCurrent || workspace.busy)
                        }
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    VStack(spacing: 2) {
                        MetadataFieldRow(label: "Principal ID", value: agent.id, monospaced: true, onCopy: workspace.copyToClipboard)
                        MetadataFieldRow(label: "Type", value: agent.isHuman ? "Human Owner" : "Coding Agent")
                        if let fp = agent.key_fingerprint {
                            MetadataFieldRow(label: "Ed25519 Key", value: fp, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                        if let efp = agent.elevated_key_fingerprint {
                            MetadataFieldRow(label: "Elevated Key", value: efp, monospaced: true, onCopy: workspace.copyToClipboard)
                        }
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("GRANTED RESOURCE SCOPES")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .tracking(0.9)
                            .foregroundStyle(.secondary)

                        if agent.scopeList.isEmpty {
                            Text("No resource scopes assigned.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.tertiary)
                        } else {
                            ChipFlowLayout(spacing: 6) {
                                ForEach(agent.scopeList, id: \.self) { scope in
                                    ScopeChip(text: scope, icon: scope == "*" ? "star.fill" : "folder", tint: OutBuildTheme.signal)
                                }
                            }
                        }
                    }

                    if !assigned.isEmpty {
                        Divider().overlay(OutBuildTheme.hairline)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("ACTIVE ASSIGNED WORK")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .tracking(0.9)
                                .foregroundStyle(.secondary)

                            ForEach(assigned) { task in
                                Button {
                                    workspace.jump(to: .task(task.id))
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: OutBuildTheme.statusIcon(task.status))
                                            .foregroundStyle(OutBuildTheme.statusColor(task.status))
                                        Text(task.title)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(OutBuildTheme.readingCanvas)
            .outbuildScrollEdge()
        } else {
            ContentUnavailableView("Select a participant", systemImage: "person.2")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OutBuildTheme.readingCanvas)
        }
    }
}
