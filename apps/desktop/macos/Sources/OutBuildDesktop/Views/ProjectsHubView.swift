import AppKit
import SwiftUI

/// Global top-level OutBuild Projects Hub (`⌘0`).
/// Lists every OutBuild-enabled project discovered globally via `outbuild profile list --json`
/// plus local recent folders, with live read-only status probes and instant project switching.
struct ProjectsHubView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case registered = "Registered"
        case recent = "Recent"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var filter: Filter = .all
    @State private var pendingRemoval: DiscoveredProject?

    private var filteredProjects: [DiscoveredProject] {
        let base: [DiscoveredProject]
        switch filter {
        case .all: base = workspace.knownProjects
        case .registered: base = workspace.knownProjects.filter(\.isRegistered)
        case .recent: base = workspace.knownProjects.filter { !$0.isRegistered || workspace.recentProjects.contains($0.url) }
        }
        let q = workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.compactPath.localizedCaseInsensitiveContains(q)
                || ($0.projectID ?? "").localizedCaseInsensitiveContains(q)
                || $0.profiles.contains(where: { $0.actor.localizedCaseInsensitiveContains(q) })
        }
    }

    var body: some View {
        Group {
            if workspace.knownProjects.isEmpty && !workspace.loadingProjects {
                WelcomeView(workspace: workspace)
            } else {
                VStack(spacing: 0) {
                    // Serene top bar matching Linear / Things 3 proportions
                    HStack(spacing: 12) {
                        QuietFilterTabs(
                            options: Filter.allCases,
                            selection: $filter,
                            label: \.rawValue,
                            count: {
                                switch $0 {
                                case .all: return workspace.knownProjects.count
                                case .registered: return workspace.knownProjects.filter(\.isRegistered).count
                                case .recent: return workspace.knownProjects.filter { !$0.isRegistered || workspace.recentProjects.contains($0.url) }.count
                                }
                            }
                        )

                        Spacer()

                        if let current = workspace.project {
                            Button {
                                workspace.showProjectsHub = false
                            } label: {
                                Label("Back to \(current.lastPathComponent)", systemImage: "arrow.uturn.backward")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }

                        Button {
                            workspace.chooseProject()
                        } label: {
                            Label("Open Folder…", systemImage: "folder")
                                .font(.system(size: 12))
                        }
                        .controlSize(.small)

                        Button {
                            workspace.activeSheet = .initProject
                        } label: {
                            Label("New Project", systemImage: "folder.badge.plus")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(OutBuildTheme.signal)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 11)

                    Divider().overlay(OutBuildTheme.hairline)

                    if filteredProjects.isEmpty {
                        ContentUnavailableView(
                            workspace.loadingProjects ? "Discovering Projects…" : "No Matching Projects",
                            systemImage: "square.grid.2x2",
                            description: Text("Open an existing OutBuild folder (⌘O) or initialize a new project (⌘⇧N).")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                let registered = filteredProjects.filter(\.isRegistered)
                                let recentOnly = filteredProjects.filter { !$0.isRegistered }

                                if !registered.isEmpty {
                                    GroupHeaderRow(
                                        title: "OutBuild Projects",
                                        count: registered.count,
                                        symbol: "checkmark.seal",
                                        tint: OutBuildTheme.verified
                                    )
                                    .padding(.horizontal, 16)

                                    ForEach(registered) { item in
                                        projectRow(item)
                                        Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                                    }
                                }

                                if !recentOnly.isEmpty {
                                    GroupHeaderRow(
                                        title: "Recent Folders",
                                        count: recentOnly.count,
                                        symbol: "clock",
                                        tint: .secondary
                                    )
                                    .padding(.horizontal, 16)

                                    ForEach(recentOnly) { item in
                                        projectRow(item)
                                        Divider().overlay(OutBuildTheme.hairline).padding(.leading, 28)
                                    }
                                }
                            }
                            .padding(.bottom, 32)
                        }
                        .outbuildScrollEdge(.top)
                    }
                }
                .background(OutBuildTheme.windowCanvas)
            }
        }
        .task {
            if workspace.knownProjects.isEmpty {
                await workspace.refreshKnownProjects()
            }
        }
        .alert(
            "Remove \"\(pendingRemoval?.name ?? "Project")\" from OutBuild?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            presenting: pendingRemoval
        ) { target in
            Button("Remove Project", role: .destructive) {
                pendingRemoval = nil
                Task { await workspace.removeProject(target) }
            }
            Button("Cancel", role: .cancel) {
                pendingRemoval = nil
            }
        } message: { target in
            let count = target.profiles.count
            let profileWord = count == 1 ? "profile" : "profiles"
            let projectID = target.projectID ?? target.name
            if target.existsOnDisk {
                Text("This removes \(count) local signing \(profileWord) and saved Keychain credentials for \(projectID) on this Mac. Files in \(target.compactPath) are not deleted on disk.")
            } else {
                Text("This removes \(count) local signing \(profileWord) and saved Keychain credentials for \(projectID) on this Mac.")
            }
        }
    }

    private func projectRow(_ item: DiscoveredProject) -> some View {
        let isCurrent = item.id == workspace.project?.path
        let probe = workspace.projectProbes[item.id]

        let row = HStack(spacing: 14) {
            OutwardFrameMark(size: 24, showTile: true, monochrome: !item.existsOnDisk)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 7) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(item.existsOnDisk ? .primary : .secondary)
                        .lineLimit(1)

                    if isCurrent {
                        Text("Open")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(OutBuildTheme.signal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(OutBuildTheme.signal.opacity(0.12), in: Capsule())
                    }
                }

                Text(item.compactPath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Project state telemetry:
            // - Opened projects show live/cached status (Verified, Offline/Unreachable, active tasks, attention).
            // - Unopened projects stay strictly passive (static .outbuild/config.json mode, Uninitialized, or Missing).
            HStack(spacing: 16) {
                if !item.existsOnDisk {
                    HStack(spacing: 10) {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.badge.questionmark")
                                .font(.system(size: 11))
                                .foregroundStyle(OutBuildTheme.halted)
                            Text("Missing")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(OutBuildTheme.halted)
                        }

                        if item.isRegistered && item.projectID != nil {
                            Button("Locate…") {
                                workspace.relocateProject(item)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Select the moved or renamed project directory")
                        }
                    }
                } else if let probe {
                    if probe.isOffline {
                        HStack(spacing: 5) {
                            StatusGlyph(status: "OFFLINE", size: 10)
                            Text("Offline")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(OutBuildTheme.halted)
                        }
                    } else {
                        if probe.attentionCount > 0 {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(OutBuildTheme.signal)
                                    .frame(width: 6, height: 6)
                                Text("\(probe.attentionCount) attention")
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.primary)
                            }
                        }

                        Text("\(probe.activeTaskCount) active")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)

                        HStack(spacing: 4) {
                            StatusGlyph(status: probe.verified ? "VERIFIED" : "PENDING", size: 11)
                            Text("\(probe.eventCount)")
                                .font(.system(size: 11.5, design: .monospaced).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 56, alignment: .trailing)
                    }
                } else if !item.hasOutBuildConfig {
                    Text("Uninitialized")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                } else {
                    HStack(spacing: 6) {
                        if let mode = item.runtimeModeLabel {
                            Text(item.authorityHost.map { "\(mode) · \($0)" } ?? mode)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let version = item.schemaVersion, !version.isEmpty {
                            Text("v\(version)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Text("\(item.profiles.count) \(item.profiles.count == 1 ? "profile" : "profiles")")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 68, alignment: .trailing)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.quaternary)
                    .opacity(item.existsOnDisk ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())

        return HStack(spacing: 12) {
            if item.existsOnDisk {
                Button {
                    if isCurrent {
                        workspace.showProjectsHub = false
                    } else {
                        Task { await workspace.openInteractive(item.url) }
                    }
                } label: {
                    row
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.name)
                .accessibilityHint(item.compactPath)
            } else {
                row.accessibilityElement(children: .contain)
            }

            if item.isRegistered && item.projectID != nil {
                Button("Remove…", role: .destructive) {
                    pendingRemoval = item
                }
                .controlSize(.small)
                .help("Remove local project profiles and credentials")
                .accessibilityLabel("Remove \(item.name) from OutBuild")
            } else if !item.isRegistered {
                Button("Remove") {
                    workspace.removeRecentProject(item.url)
                }
                .controlSize(.small)
                .help("Remove this folder from Recent")
                .accessibilityLabel("Remove \(item.name) from Recent")
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 58)
        .background(isCurrent ? OutBuildTheme.selectionFill : Color.clear)
        .contentShape(Rectangle())
        .contextMenu {
            if item.existsOnDisk {
                Button("Open Project") {
                    Task { await workspace.openInteractive(item.url) }
                }
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
            }
            if item.isRegistered && item.projectID != nil {
                Button("Update Project Folder…") {
                    workspace.relocateProject(item)
                }
            }
            Divider()
            Button("Copy Path") {
                workspace.copyToClipboard(item.url.path, label: "project path")
            }
            if let pid = item.projectID {
                Button("Copy Project ID") {
                    workspace.copyToClipboard(pid, label: "project ID")
                }
            }
            if item.isRegistered && item.projectID != nil {
                Divider()
                Button("Remove from OutBuild…", role: .destructive) {
                    pendingRemoval = item
                }
            } else if !item.isRegistered {
                Divider()
                Button("Remove from Recent", role: .destructive) {
                    workspace.removeRecentProject(item.url)
                }
            }
        }
    }
}
