import AppKit
import SwiftUI

/// Global Home keeps project selection separate from the active project's requests.
struct ProjectsHubView: View {
    @ObservedObject var workspace: Workspace
    @State private var hoveredProject: String?
    @State private var pendingRemoval: DiscoveredProject?
    /// Fixed when Home appears, so the page keeps its layout while projects load
    /// and while a project opens from it.
    @State private var isWelcomeLayout: Bool

    init(workspace: Workspace) {
        self.workspace = workspace
        _isWelcomeLayout = State(initialValue: workspace.opensWelcomeHome)
    }

    private var activeProjects: [DiscoveredProject] {
        workspace.knownProjects.filter(\.existsOnDisk)
    }

    private var missingProjects: [DiscoveredProject] {
        workspace.knownProjects.filter { !$0.existsOnDisk }
    }

    var body: some View {
        GeometryReader { geo in
            let welcome = isWelcomeLayout
            let inset = min(welcome ? 152 : 88, max(40, geo.size.height * (welcome ? 0.15 : 0.09)))
            VStack(spacing: 0) {
                header(welcome: welcome)
                    .padding(.top, inset)
                    .padding(.bottom, welcome ? 34 : 26)

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let error = workspace.error {
                            ErrorStrip(message: error, dismiss: workspace.dismissError)
                        }
                        workspacesZone
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .outbuildScrollEdge(canvas: nil, softBottom: true)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    utilities
                        .outbuildNoticeArea(\.bottomBar)
                        .padding(.vertical, 18)
                }
            }
            .frame(maxWidth: 880)
            .padding(.horizontal, 52)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: workspace.opensWelcomeHome) { _, opens in
            if opens { isWelcomeLayout = true }
        }
        .task {
            await workspace.loadGlobalSystemInfo()
            if workspace.knownProjects.isEmpty {
                await workspace.refreshKnownProjects()
            }
        }
        .removeProjectAlert($pendingRemoval, workspace: workspace)
    }

    // MARK: - Global navigation

    private func header(welcome: Bool) -> some View {
        let layout = welcome ? AnyLayout(VStackLayout(spacing: 22)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            HStack(spacing: 14) {
                if welcome {
                    OutwardFrameMark(size: 44, showTile: true)
                        .scaleEffect(1.23)
                        .padding(5)
                } else {
                    BrandSlot.home
                }
                Text("OutBuild")
                    .font(.system(size: welcome ? 39 : 32, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            if !welcome { Spacer() }
            SearchLauncher(workspace: workspace, placement: welcome ? .welcome : .hub)
        }
    }

    private var workspacesZone: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Projects")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if workspace.loadingProjects {
                    ProgressView().controlSize(.small)
                } else if !workspace.knownProjects.isEmpty {
                    Text("\(workspace.knownProjects.count)")
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("OutBuild Agent", systemImage: AgentCenter.icon) { workspace.openAgent() }
                    .outbuildGlassButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .help("Ask about any of your projects (⇧⌘A)")
                Button("Add Project…", systemImage: "plus") { workspace.addProject() }
                    .outbuildGlassButton()
                    .tint(OutBuildTheme.actionTint)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .help("Open a project folder, or set up a new one (⌘O)")
            }
            .padding(.bottom, 6)
            Hairline()

            if workspace.hasNoProjects {
                ContentUnavailableView("No projects yet", systemImage: "folder.badge.plus",
                    description: Text("Add the folder that holds your code."))
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                if !activeProjects.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(activeProjects) { item in
                            workspaceRow(item)
                        }
                    }
                    .modifier(ProjectListDrag(workspace: workspace))
                }

                if !missingProjects.isEmpty {
                    ForEach(missingProjects) { item in
                        missingWorkspaceStrip(item)
                    }
                }
            }
        }
    }

    private func workspaceRow(_ item: DiscoveredProject) -> some View {
        let isCurrent = item.id == workspace.project?.path
        let hovered = hoveredProject == item.id
        let probe = workspace.projectProbes[item.id]
        let actors = Array(Set(item.profiles.map(\.actor))).sorted()
        let modeText: String = {
            if let probe {
                if probe.isOffline { return "Offline" }
                if !probe.verified { return "Unverified" }
            }
            return item.hasOutBuildConfig ? (item.runtimeModeLabel ?? "Project") : "Not set up"
        }()

        return HStack(spacing: 14) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 20, height: 38)
                .help("Drag to reorder projects")
                .accessibilityHidden(true)
            Button {
                workspace.show(item)
            } label: {
                HStack(spacing: 12) {
                    ProjectTile(item, selected: isCurrent, hovered: hovered, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(item.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(modeText)
                                .font(.caption)
                                .foregroundStyle(probe.map { $0.isOffline || !$0.verified } == true ? OutBuildTheme.halted : .secondary)
                                .lineLimit(1)
                        }
                        Text(item.compactPath)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 12)
                    if !actors.isEmpty {
                        HStack(spacing: -4) {
                            ForEach(actors.prefix(3), id: \.self) { actor in
                                ProviderMark(actor: actor, size: 18)
                                    .padding(2)
                                    .background(OutBuildTheme.editorialCanvas, in: Circle())
                            }
                        }
                    }

                    Group {
                        if let probe, probe.attentionCount > 0 {
                            Label("\(probe.attentionCount) open", systemImage: "arrow.right")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(OutBuildTheme.signal)
                        } else if isCurrent {
                            Label("Resume", systemImage: "arrow.right")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(OutBuildTheme.signal)
                        } else {
                            Label("Open", systemImage: "arrow.right")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(hovered ? OutBuildTheme.signal : .secondary)
                        }
                    }
                    .frame(minWidth: 86, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                ProjectActions(workspace: workspace, project: item, pendingRemoval: $pendingRemoval)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Options for \(item.name)")
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredProject = item.id }
            else if hovered { hoveredProject = nil }
        }
        .modifier(ProjectReorder(item: item))
    }

    private func missingWorkspaceStrip(_ item: DiscoveredProject) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "folder.badge.questionmark")
                .font(.title3)
                .foregroundStyle(OutBuildTheme.halted)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.name) folder missing")
                    .font(.system(size: 14.5, weight: .semibold))
                Text(item.compactPath)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if item.isRegistered && item.projectID != nil {
                Button("Locate…") { workspace.relocateProject(item) }
                    .buttonStyle(.borderedProminent)
                    .tint(OutBuildTheme.signal)
            }
            Menu {
                ProjectActions(workspace: workspace, project: item, pendingRemoval: $pendingRemoval)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .leading) { Rectangle().fill(OutBuildTheme.halted).frame(width: 2) }
    }

    // MARK: - Utility bar

    private var utilities: some View {
        HStack(spacing: 4) {
            Button {
                Task { await workspace.refreshKnownProjects() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .disabled(workspace.loadingProjects)
            .accessibilityLabel("Refresh Projects")
            .help("Refresh Projects (⌘R)")
            SettingsLink {
                Image(systemName: "gearshape")
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .accessibilityLabel("App Settings")
            .help("Settings (⌘,)")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .outbuildFloatingGlassCapsule()
    }
}
