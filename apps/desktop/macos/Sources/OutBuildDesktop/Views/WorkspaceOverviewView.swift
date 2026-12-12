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

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header
                    if geometry.size.width >= 760 && !textSize.isAccessibilitySize {
                        HStack(alignment: .top, spacing: 32) {
                            queues.frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                            projectContext.frame(width: 214, alignment: .leading)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 22) {
                            projectContext
                            Divider()
                            queues
                        }
                    }
                }
                .padding(.horizontal, geometry.size.width < 650 ? 22 : 34)
                .padding(.vertical, 26)
                .frame(maxWidth: 1100, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .outbuildScrollEdge(.top)
        }
        .background(OutBuildTheme.windowCanvas)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 15) {
            OutwardFrameMark(size: 40, showTile: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Workspace Overview")
                    .font(.largeTitle.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(workspace.project?.lastPathComponent ?? "OutBuild")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 2)
    }

    private var queues: some View {
        VStack(alignment: .leading, spacing: 24) {
            attentionSection
            workSection
        }
    }

    private var projectContext: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label {
                Text(projectState)
            } icon: {
                Image(systemName: projectStateIcon)
                    .foregroundStyle(status.integrity.verified && !isOffline ? OutBuildTheme.verified : OutBuildTheme.caution)
            }
            .font(.callout.weight(.medium))

            if let profile = workspace.selectedProfile {
                Label("Signing as \(profile.actor)", systemImage: "signature")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if workspace.profiles.isEmpty {
                Text("No local signing profile is available.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                profilePicker
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            if let next = attention.first {
                Button {
                    workspace.jump(to: .inbox(next.id))
                } label: {
                    HStack(alignment: .center, spacing: 13) {
                        Image(systemName: next.kind.contains("APPROVAL") ? "checkmark.shield" : "tray.full")
                            .font(.title3)
                            .foregroundStyle(OutBuildTheme.signal)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(next.title).font(.headline)
                            Text("\(next.sender) · \(next.kind.capitalized)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OutBuildTheme.subtleFill, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                ForEach(attention.dropFirst().prefix(4)) { item in
                    overviewRow(item.title, detail: item.sender, icon: "circle.fill", tint: OutBuildTheme.caution) {
                        workspace.jump(to: .inbox(item.id))
                    }
                }
            } else {
                Text(query.isEmpty ? "You’re caught up." : "No matching items.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        }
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
                            .font(.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
