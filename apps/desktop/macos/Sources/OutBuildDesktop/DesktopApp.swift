import SwiftUI

enum WorkspaceSection: String, CaseIterable, Identifiable, Hashable {
    case overview = "Overview"
    case actions = "Actions"
    case work = "Work"
    case approvals = "Approvals"
    case history = "History"

    var id: Self { self }

    var icon: String {
        switch self {
        case .overview: return "rectangle.3.group"
        case .actions: return "tray"
        case .work: return "list.bullet.rectangle"
        case .approvals: return "checkmark.shield"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

private struct FocusedWorkspaceActions {
    let openProject: () -> Void
    let refresh: () -> Void
    let verify: () -> Void
    let revealInFinder: () -> Void
    let toggleInspector: () -> Void
    let navigate: (WorkspaceSection) -> Void
    let hasProject: Bool
}

private struct FocusedWorkspaceKey: FocusedValueKey {
    typealias Value = FocusedWorkspaceActions
}

private extension FocusedValues {
    var workspaceActions: FocusedWorkspaceActions? {
        get { self[FocusedWorkspaceKey.self] }
        set { self[FocusedWorkspaceKey.self] = newValue }
    }
}

@main
struct DesktopApp: App {
    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.dark.rawValue

    private var preferredScheme: ColorScheme? {
        OutBuildTheme.AppearancePreference(rawValue: appearanceRaw)?.colorScheme
    }

    var body: some Scene {
        WindowGroup("OutBuild") {
            WorkspaceView()
                .frame(minWidth: 820, minHeight: 520)
                .preferredColorScheme(preferredScheme)
        }
        .defaultSize(width: 1180, height: 740)
        .commands {
            OutBuildCommands()
        }

        Settings {
            SettingsView()
                .preferredColorScheme(preferredScheme)
        }
    }
}

private struct OutBuildCommands: Commands {
    @FocusedValue(\.workspaceActions) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open OutBuild Project…") {
                actions?.openProject()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Reveal Project in Finder") {
                actions?.revealInFinder()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(actions?.hasProject != true)
        }

        CommandMenu("Workspace") {
            Button("Refresh") {
                actions?.refresh()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(actions?.hasProject != true)

            Button("Verify Signed History") {
                actions?.verify()
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(actions?.hasProject != true)

            Divider()

            Button("Toggle Inspector") {
                actions?.toggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])

            Divider()

            Button("Overview") { actions?.navigate(.overview) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Actions") { actions?.navigate(.actions) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Work") { actions?.navigate(.work) }
                .keyboardShortcut("3", modifiers: .command)
            Button("Approvals") { actions?.navigate(.approvals) }
                .keyboardShortcut("4", modifiers: .command)
            Button("History") { actions?.navigate(.history) }
                .keyboardShortcut("5", modifiers: .command)
        }
    }
}

struct WorkspaceView: View {
    @StateObject private var workspace = Workspace()
    @SceneStorage("dev.outbuild.desktop.section") private var storedSection = WorkspaceSection.overview.rawValue
    @SceneStorage("dev.outbuild.desktop.inspector") private var showInspector = true

    private var sectionBinding: Binding<WorkspaceSection?> {
        Binding(
            get: { WorkspaceSection(rawValue: storedSection) ?? .overview },
            set: { storedSection = ($0 ?? .overview).rawValue }
        )
    }

    private var activeSection: WorkspaceSection {
        WorkspaceSection(rawValue: storedSection) ?? .overview
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailContainer
        }
        .inspector(isPresented: $showInspector) {
            InspectorView(workspace: workspace)
                .inspectorColumnWidth(min: 250, ideal: 290, max: 360)
        }
        .navigationTitle(workspace.project?.lastPathComponent ?? "OutBuild")
        .navigationSubtitle(subtitleText)
        .searchable(text: $workspace.searchQuery, placement: .toolbar, prompt: "Filter actions, work, or approvals")
        .toolbar { toolbarContent }
        .focusedSceneValue(
            \.workspaceActions,
            FocusedWorkspaceActions(
                openProject: { workspace.chooseProject() },
                refresh: { Task { await workspace.refresh() } },
                verify: { Task { await workspace.verify() } },
                revealInFinder: { workspace.revealProjectInFinder() },
                toggleInspector: { showInspector.toggle() },
                navigate: { storedSection = $0.rawValue },
                hasProject: workspace.project != nil
            )
        )
        .task {
            if let directory = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_PROJECT"],
               workspace.project == nil {
                await workspace.open(URL(fileURLWithPath: directory, isDirectory: true))
            }
        }
    }

    private var subtitleText: String {
        guard let status = workspace.status else { return "No project open" }
        let mode = workspace.selectedProfile.map { "Signed · \($0.actor)" } ?? "Read-only · \(status.acting_as.actor)"
        return "\(mode) · \(status.integrity.connectivity)"
    }

    private var sidebar: some View {
        List(selection: sectionBinding) {
            Section("Workspace") {
                ForEach(WorkspaceSection.allCases) { section in
                    Label(section.rawValue, systemImage: section.icon)
                        .badge(badgeCount(for: section))
                        .tag(section)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 175, ideal: 205, max: 250)
        .safeAreaInset(edge: .bottom) {
            sidebarFooter
        }
    }

    private func badgeCount(for section: WorkspaceSection) -> Int {
        switch section {
        case .actions: return workspace.pendingActionCount
        case .approvals: return workspace.pendingApprovals.count
        default: return 0
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(OutBuildTheme.hairline)
            HStack(spacing: 8) {
                OutwardFrameMark(size: 20, animated: false, showTile: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.selectedProfile?.actor ?? workspace.status?.acting_as.actor ?? "OutBuild")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(workspace.isReadOnly ? "Read-only view" : "Signed profile active")
                        .font(.caption2)
                        .foregroundStyle(workspace.isReadOnly ? Color.secondary : OutBuildTheme.signal)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var detailContainer: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let status = workspace.status {
                    VStack(spacing: 0) {
                        if let error = workspace.error {
                            inlineErrorBar(error)
                        }
                        sectionBody(status)
                    }
                } else {
                    WelcomeView(workspace: workspace)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let notice = workspace.notice {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(OutBuildTheme.verified)
                    Text(notice)
                        .font(.callout)
                        .lineLimit(2)
                    Button {
                        workspace.dismissNotice()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss notification")
                }
                .outbuildFloatingGlassCapsule()
                .padding(.bottom, 18)
                .padding(.horizontal, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: workspace.notice)
    }

    private func inlineErrorBar(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OutBuildTheme.halted)
            Text(message)
                .font(.callout)
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
            Button("Retry") {
                Task { await workspace.refresh() }
            }
            .controlSize(.small)
            Button {
                workspace.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(OutBuildTheme.halted.opacity(0.12))
        .overlay(alignment: .bottom) {
            Divider().overlay(OutBuildTheme.halted.opacity(0.35))
        }
    }

    @ViewBuilder
    private func sectionBody(_ status: ProjectStatus) -> some View {
        switch activeSection {
        case .overview:
            OverviewView(workspace: workspace, status: status) { destination in
                storedSection = destination.rawValue
            }
        case .actions:
            ActionsView(workspace: workspace)
        case .work:
            WorkView(workspace: workspace)
        case .approvals:
            ApprovalsView(workspace: workspace)
        case .history:
            HistoryView(workspace: workspace, status: status)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if workspace.project != nil {
                Menu {
                    Button {
                        Task { await workspace.selectProfile("") }
                    } label: {
                        Label("Read-only (no signing key)", systemImage: workspace.isReadOnly ? "checkmark" : "eye")
                    }
                    if !workspace.profiles.isEmpty {
                        Divider()
                        ForEach(workspace.profiles) { profile in
                            Button {
                                Task { await workspace.selectProfile(profile.id) }
                            } label: {
                                Label(
                                    profile.actor,
                                    systemImage: workspace.selectedProfile?.id == profile.id ? "checkmark" : "key.fill"
                                )
                            }
                        }
                    }
                } label: {
                    Label(
                        workspace.selectedProfile?.actor ?? "Read-only",
                        systemImage: workspace.isReadOnly ? "eye" : "key.fill"
                    )
                }
                .disabled(workspace.busy)
                .help("Choose the local OutBuild signing profile for this project")
            }
        }

        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible)
        }

        ToolbarItemGroup(placement: .automatic) {
            Button {
                workspace.chooseProject()
            } label: {
                Label("Open Project", systemImage: "folder")
            }
            .help("Open an OutBuild project (⌘O)")

            Button {
                Task { await workspace.refresh() }
            } label: {
                if workspace.busy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .disabled(workspace.project == nil || workspace.busy)
            .help("Refresh workspace snapshot (⌘R)")

            Button {
                showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help("Toggle inspector (⌥⌘I)")
        }
    }
}
