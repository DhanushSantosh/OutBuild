import SwiftUI

/// Lean, calm macOS Menu Bar popover — zero custom background overrides so native popover translucency shines.
struct MenuBarPopoverView: View {
    @ObservedObject var workspace: Workspace
    let openMainWindow: () -> Void

    @AppStorage("dev.outbuild.desktop.menuPreview") private var menuPreview = true
    private var pendingEntries: [InboxEntry] {
        workspace.allInboxEntries.filter(\.needsAttention)
    }

    /// Names a problem with the open project, if it has one.
    private var statusLine: String {
        if let integrity = workspace.status?.integrity {
            if !integrity.verified { return "Unverified history" }
            if !["LOCAL", "ONLINE"].contains(integrity.connectivity) { return "Offline" }
        }
        let count = workspace.knownProjects.count
        return "\(count) \(count == 1 ? "project" : "projects")"
    }

    private func menuIcon(for item: DiscoveredProject) -> NSImage? {
        guard let icon = ProjectPhotos.shared.image(for: item.projectID)?.copy() as? NSImage else { return nil }
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let project = workspace.project {
                    ProjectTile(projectID: workspace.projectID, name: project.lastPathComponent, hovered: true, size: 24)
                } else {
                    OutwardFrameMark(size: 20, showTile: true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Menu {
                        if !workspace.knownProjects.isEmpty {
                            Section("OutBuild Projects") {
                                ForEach(workspace.knownProjects.filter(\.existsOnDisk)) { item in
                                    Button {
                                        Task { await workspace.openInteractive(item.url) }
                                    } label: {
                                        Label {
                                            Text(item.name)
                                        } icon: {
                                            if let icon = menuIcon(for: item) {
                                                Image(nsImage: icon)
                                            } else {
                                                Image(systemName: item.id == workspace.project?.path ? "checkmark" : "folder")
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                        }
                        Button("All Projects…") {
                            workspace.jump(to: .showProjectsHub)
                            openMainWindow()
                        }
                        Button("Add Project…") {
                            openMainWindow()
                            workspace.addProject()
                        }
                        Divider()
                        Button("OutBuild Agent") {
                            workspace.openAgent()
                            openMainWindow()
                        }
                    } label: {
                        Text(workspace.project?.lastPathComponent ?? "All Projects")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Text(statusLine)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    Task { await workspace.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(workspace.project == nil || workspace.busy)
                .help("Refresh")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Hairline()

            if workspace.project == nil {
                VStack(alignment: .leading, spacing: 8) {
                    let available = workspace.knownProjects.filter(\.existsOnDisk)
                    if !available.isEmpty {
                        Text("Projects")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ForEach(available.prefix(5)) { item in
                            Button {
                                openMainWindow()
                                Task { await workspace.openInteractive(item.url) }
                            } label: {
                                HStack(spacing: 8) {
                                    ProjectTile(item, hovered: true, size: 20)
                                    Text(item.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if let mode = item.runtimeModeLabel {
                                        Text(mode)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Hairline().padding(.vertical, 2)
                    } else {
                        Text("Open a project to monitor actions, tasks, and approvals.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("All Projects") {
                            workspace.jump(to: .showProjectsHub)
                            openMainWindow()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(OutBuildTheme.signal)
                        .controlSize(.small)

                        Button("Add Project…") {
                            openMainWindow()
                            workspace.addProject()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(14)
            } else if pendingEntries.isEmpty {
                HStack(spacing: 9) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OutBuildTheme.verified)
                    Text("All caught up — no pending actions.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Needs You (\(pendingEntries.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)

                    if !menuPreview {
                        Button("Open Inbox") { workspace.jump(to: .section(.inbox)); openMainWindow() }.padding(.horizontal, 14)
                    }
                    ForEach(pendingEntries.prefix(menuPreview ? 5 : 0)) { entry in
                        HStack(spacing: 8) {
                            ProviderMark(actor: entry.sender, size: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text("\(entry.sender) · \(entry.kind)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if case .action(let actionID) = entry.target,
                               entry.status == "PENDING", workspace.canAcknowledge {
                                Button("Ack") {
                                    Task { await workspace.acknowledge(actionID) }
                                }
                                .controlSize(.mini)
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            workspace.jump(to: .inbox(entry.id))
                            openMainWindow()
                        }
                    }
                }
                .padding(.bottom, 6)
            }

            Hairline()

            HStack {
                Button("Open OutBuild") {
                    openMainWindow()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))

                Spacer()

                if workspace.project != nil {
                    Button {
                        openMainWindow()
                        workspace.activeSheet = .composeMessage()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Compose Message")
                }

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 310)
    }
}
