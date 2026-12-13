import SwiftUI

struct WorkspaceOverviewView: View {
    @ObservedObject var workspace: Workspace
    let status: ProjectStatus

    private var query: String {
        workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matches(_ fields: String...) -> Bool {
        query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private var attention: [InboxEntry] {
        workspace.allInboxEntries.filter {
            $0.needsAttention && matches($0.title, $0.sender, $0.preview, $0.kind)
        }
    }

    private var assignedWork: [WorkItem] {
        status.tasks.values
            .filter { task in
                !task.archived && task.owner == status.acting_as.actor &&
                    !["COMPLETED", "CANCELLED"].contains(task.status) && matches(task.title, task.id)
            }
            .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
    }

    private var isOffline: Bool {
        !["LOCAL", "ONLINE"].contains(status.integrity.connectivity)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                if let context = workspace.documents["project-context"] {
                    Button { workspace.jump(to: .document(context.id)) } label: {
                        Label(context.title, systemImage: "doc.text")
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        attentionSection.frame(minWidth: 270, maxWidth: .infinity, alignment: .topLeading)
                        workSection.frame(minWidth: 225, maxWidth: .infinity, alignment: .topLeading)
                    }
                    VStack(alignment: .leading, spacing: 32) {
                        attentionSection
                        workSection
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .outbuildScrollEdge(.top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(workspace.project?.lastPathComponent ?? "Overview")
                .font(.system(size: 26, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Label {
                Text(projectState)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: projectStateIcon)
                    .foregroundStyle(status.integrity.verified && !isOffline ? OutBuildTheme.verified : OutBuildTheme.caution)
            }
            .font(.callout)
            if workspace.isReadOnly {
                if workspace.profiles.isEmpty {
                    Text("No local signing profile is available.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    profilePicker
                }
            } else if let profile = workspace.selectedProfile {
                HStack(spacing: 12) {
                    Label("Signing as \(profile.actor)", systemImage: "signature")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    profilePicker
                }
            }
        }
    }

    @ViewBuilder
    private var profilePicker: some View {
        if !workspace.profiles.isEmpty {
            Menu(workspace.isReadOnly ? "Choose Signing Profile" : "Change Profile") {
                ForEach(workspace.profiles) { profile in
                    Button(profile.actor) {
                        workspace.jump(to: .profile(profile.id))
                    }
                }
            }
            .disabled(workspace.busy)
        }
    }

    private var projectState: String {
        if !status.integrity.verified { return "Unverified history · Writes unavailable" }
        if isOffline { return "Offline · Verified local history" }
        return workspace.isReadOnly ? "Verified history · Read-only" : "Verified history"
    }

    private var projectStateIcon: String {
        if !status.integrity.verified { return "exclamationmark.shield" }
        if isOffline { return "wifi.slash" }
        return "checkmark.seal"
    }

    private var attentionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Needs Attention", icon: "tray", link: "Open Inbox") {
                workspace.jump(to: .section(.inbox))
            }
            if attention.isEmpty {
                Text(query.isEmpty ? "You’re caught up." : "No matching items.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(attention.prefix(5)) { item in
                        overviewRow(item.title, detail: item.sender, icon: "circle.fill", tint: OutBuildTheme.caution) {
                            workspace.jump(to: .inbox(item.id))
                        }
                    }
                }
            }
        }
        .modifier(OverviewQueueSurface())
    }

    private var workSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Assigned Work", icon: "checklist", link: "Browse Work") {
                workspace.jump(to: .section(.work))
            }
            if assignedWork.isEmpty {
                Text(query.isEmpty ? "No active tasks assigned to \(status.acting_as.actor)." : "No matching tasks.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(assignedWork.prefix(5)) { task in
                        overviewRow(
                            task.title,
                            detail: task.status.replacingOccurrences(of: "_", with: " ").capitalized,
                            icon: OutBuildTheme.statusSymbol(task.status),
                            tint: OutBuildTheme.statusColor(task.status)
                        ) {
                            workspace.jump(to: .task(task.id))
                        }
                    }
                }
            }
            if workspace.canMutate {
                Button("New Task", systemImage: "plus") {
                    workspace.jump(to: .createTask)
                }
            }
        }
        .modifier(OverviewQueueSurface())
    }

    private func sectionHeading(_ title: String, icon: String, link: String, action: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button(link, action: action)
                .buttonStyle(.link)
        }
    }

    private func overviewRow(_ title: String, detail: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.caption2)
                        .foregroundStyle(tint)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(2)
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Divider()
        }
    }
}

private struct OverviewQueueSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .overlay(alignment: .top) { Divider() }
    }
}
