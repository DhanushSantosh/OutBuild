import AppKit
import SwiftUI

@main
struct DesktopApp: App {
    // Immutable reference: prevents workspace publishes from invalidating the entire App/Scene graph.
    private let workspace = Workspace()

    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue

    @AppStorage("dev.outbuild.desktop.showMenuBar")
    private var showMenuBar = true

    @Environment(\.openWindow) private var openWindow

    private var preferredScheme: ColorScheme? {
        OutBuildTheme.AppearancePreference(rawValue: appearanceRaw)?.colorScheme
    }

    /// Idempotent binding breaks macOS 26/27 MenuBarExtra KVO write-back to UserDefaults.
    private var menuBarInsertedBinding: Binding<Bool> {
        Binding(
            get: { showMenuBar },
            set: { newValue in
                guard newValue != showMenuBar else { return }
                showMenuBar = newValue
            }
        )
    }

    var body: some Scene {
        Window("OutBuild", id: "main") {
            WorkspaceRootView(workspace: workspace)
                .frame(minWidth: 920, minHeight: 600)
                .preferredColorScheme(preferredScheme)
        }
        .defaultSize(width: 1280, height: 800)
        .windowBackgroundDragBehavior(.enabled)
        .commands {
            OutBuildCommands(workspace: workspace)
        }

        MenuBarExtra(isInserted: menuBarInsertedBinding) {
            MenuBarPopoverView(workspace: workspace) {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .preferredColorScheme(preferredScheme)
        } label: {
            MenuBarLabelView(workspace: workspace)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .preferredColorScheme(preferredScheme)
        }
    }
}

private struct MenuBarLabelView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        MenuBarIconView(hasAttention: workspace.totalAttentionCount > 0)
            .equatable()
    }
}

private struct MenuBarIconView: View, Equatable {
    let hasAttention: Bool

    var body: some View {
        Image(nsImage: OutwardFrameMark.menuBarTemplateImage(badgeDot: hasAttention))
            .accessibilityLabel(hasAttention ? "OutBuild (items need attention)" : "OutBuild")
    }
}

private struct OutBuildCommands: Commands {
    let workspace: Workspace

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open OutBuild Project…") {
                Task { @MainActor in workspace.chooseProject() }
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Initialize New Project…") {
                Task { @MainActor in workspace.activeSheet = .initProject }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Divider()

            Button("New Item in Current Section") {
                Task { @MainActor in workspace.triggerPrimaryCreate() }
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Reveal Project in Finder") {
                Task { @MainActor in workspace.revealProjectInFinder() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        CommandMenu("Workspace") {
            Button("All Projects") {
                Task { @MainActor in workspace.jump(to: .showProjectsHub) }
            }
            .keyboardShortcut("0", modifiers: .command)

            Button("Search OutBuild…") {
                Task { @MainActor in workspace.openGlobalSearch() }
            }
            .keyboardShortcut("k", modifiers: .command)

            Button("Find CLI Command…") {
                Task { @MainActor in workspace.openGlobalSearch(.cli) }
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])

            Button("Filter Current View…") {
                Task { @MainActor in workspace.openGlobalSearch(.currentView) }
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("Toggle Evidence") {
                Task { @MainActor in
                    if workspace.section == .inbox, !workspace.showProjectsHub,
                       let entry = workspace.allInboxEntries.first(where: { $0.id == workspace.selectedInboxID }),
                       let id = entry.taskID, workspace.detailedTasks[id] != nil { workspace.expandedEvidence.toggle() }
                }
            }.keyboardShortcut("e", modifiers: .command)

            Button("Toggle Inspector") {
                Task { @MainActor in workspace.showInspector.toggle() }
            }
            .keyboardShortcut("i", modifiers: .command)

            Divider()

            Button("Refresh") {
                Task { @MainActor in await workspace.refresh() }
            }
            .keyboardShortcut("r", modifiers: .command)

            Button("Verify Signed History") {
                Task { @MainActor in workspace.jump(to: .verifyHistory) }
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])

            Divider()

            Button("Inbox") { Task { @MainActor in workspace.jump(to: .section(.inbox)) } }
                .keyboardShortcut("1", modifiers: .command)
            Button("Work") { Task { @MainActor in workspace.jump(to: .section(.work)) } }
                .keyboardShortcut("2", modifiers: .command)
            Button("Documents") { Task { @MainActor in workspace.jump(to: .section(.documents)) } }
                .keyboardShortcut("3", modifiers: .command)
            Button("Activity") { Task { @MainActor in workspace.jump(to: .section(.activity)) } }
                .keyboardShortcut("4", modifiers: .command)
            Button("Agents") { Task { @MainActor in workspace.jump(to: .section(.agents)) } }
                .keyboardShortcut("5", modifiers: .command)
            Button("Approvals") { Task { @MainActor in workspace.jump(to: .section(.approvals)) } }
                .keyboardShortcut("6", modifiers: .command)
            Button("Project") { Task { @MainActor in workspace.jump(to: .section(.project)) } }
                .keyboardShortcut("7", modifiers: .command)
            Button("Overview") { Task { @MainActor in workspace.jump(to: .section(.overview)) } }
                .keyboardShortcut("8", modifiers: .command)
        }
    }
}

private extension Workspace {
    func triggerPrimaryCreate() {
        guard project != nil && !showProjectsHub else {
            activeSheet = .initProject
            return
        }
        switch section {
        case .inbox: activeSheet = .composeMessage()
        case .overview, .work: activeSheet = .createTask
        case .documents: activeSheet = .createDocument
        case .activity: Task { await verify() }
        case .agents: activeSheet = .registerAgent
        case .approvals: activeSheet = .requestApproval
        case .project: jump(to: .runDoctor)
        }
    }
}

struct WorkspaceRootView: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var compactWindow = false
    @State private var showProjectPopover = false
    @State private var showProfilePopover = false

    private var sectionBinding: Binding<WorkspaceSection?> {
        Binding(
            get: { workspace.showProjectsHub ? nil : workspace.section },
            set: { newValue in
                if let sec = newValue {
                    workspace.jump(to: .section(sec))
                }
            }
        )
    }

    var body: some View {
        ZStack {
            NavigationSplitView {
                sidebar
            } detail: {
                // Keep the intrinsic height of the active list from resizing the entire split view.
                GeometryReader { bounds in
                    mainStage.frame(width: bounds.size.width, height: bounds.size.height)
                }
                    .id(workspace.project?.path)
                    .inspector(isPresented: Binding(
                        get: { workspace.showInspector && !compactWindow },
                        set: { if !compactWindow { workspace.showInspector = $0 } }
                    )) {
                        InspectorPanelView(workspace: workspace)
                            .inspectorColumnWidth(min: 260, ideal: 300, max: 360)
                    }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 1160 } action: { compactWindow = $0 }
            .sheet(isPresented: Binding(
                get: { compactWindow && workspace.showInspector },
                set: { if compactWindow { workspace.showInspector = $0 } }
            )) {
                VStack {
                    HStack {
                        Text("Details").font(.title2.bold())
                        Spacer()
                        Button("Done") { workspace.showInspector = false }.keyboardShortcut(.cancelAction)
                    }.padding()
                    Divider()
                    InspectorPanelView(workspace: workspace)
                }.frame(width: 440, height: 450)
            }
            .navigationSplitViewStyle(.balanced)
            .navigationTitle(windowTitle)
            .navigationSubtitle(subtitleText)
            .toolbarTitleMenu { titleProjectMenu }
            .toolbar { toolbarContent }
            .accessibilityHidden(workspace.showCommandPalette)

            if workspace.showCommandPalette {
                CommandPaletteView(workspace: workspace, isPresented: $workspace.showCommandPalette)
                    .id(workspace.globalSearchSession)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(20)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: workspace.showCommandPalette)
        .sheet(item: $workspace.activeSheet) { sheet in
            WorkspaceSheetRouter(workspace: workspace, sheet: sheet)
        }
        .sheet(item: $workspace.selectedCLICommand) { command in
            CommandDetailView(workspace: workspace, command: command)
        }
        .sheet(item: $workspace.elevatedRequest) { req in
            ElevatedConfirmationSheet(workspace: workspace, request: req)
        }
        .task {
            if let directory = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_PROJECT"],
               workspace.project == nil {
                await workspace.openInteractive(URL(fileURLWithPath: directory, isDirectory: true))
            }
            await workspace.refreshKnownProjects()
            await OutBuildSnapshotHarness.runIfRequested(workspace: workspace)
        }
    }

    private var windowTitle: String {
        if workspace.showProjectsHub || workspace.project == nil {
            return "Projects"
        }
        return workspace.project?.lastPathComponent ?? "OutBuild"
    }

    private var subtitleText: String {
        if workspace.showProjectsHub || workspace.project == nil {
            let count = workspace.knownProjects.count
            return count == 0 ? "OutBuild" : "\(count) OutBuild \(count == 1 ? "project" : "projects")"
        }
        guard let status = workspace.status else { return "" }
        let verified = status.integrity.verified ? "Verified" : "Unverified"
        return "\(verified) · \(status.integrity.event_count) events"
    }

    // MARK: - Native Floating Liquid Glass Sidebar (Zero Custom Background Overrides)

    private var sidebar: some View {
        List(selection: sectionBinding) {
            if workspace.project != nil {
                sidebarRow(.inbox, badge: workspace.totalAttentionCount)
                sidebarRow(.work, badge: 0)
                sidebarRow(.documents, badge: 0)
                sidebarRow(.agents, badge: 0)

                let entries = workspace.allInboxEntries
                let pending = entries.filter(\.needsAttention)
                let items = pending.isEmpty ? entries : pending
                if !items.isEmpty {
                    Section(pending.isEmpty ? "Recent" : "Needs You") {
                        ForEach(items.prefix(5)) { entry in
                            Button { workspace.jump(to: .inbox(entry.id)) } label: {
                                HStack(spacing: 9) {
                                    ProviderMark(actor: entry.sender, size: 19)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title).lineLimit(2)
                                        Text(entry.sender).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 5).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(entry.title)
                            .listRowBackground(workspace.section == .inbox && workspace.selectedInboxID == entry.id
                                ? OutBuildTheme.signal.opacity(0.13) : Color.clear)
                        }
                        if items.count > 5 {
                            Button("Show all in Inbox") {
                                workspace.jump(to: .section(.inbox))
                                workspace.inboxFilter = pending.isEmpty ? .all : .attention
                                workspace.selectedInboxID = nil
                                workspace.searchQuery = ""
                            }
                        }
                    }
                }
                Section("Project") {
                    sidebarRow(.approvals, badge: workspace.pendingApprovals.count)
                    sidebarRow(.activity, badge: 0)
                    sidebarRow(.overview, badge: 0)
                    sidebarRow(.project, badge: 0)
                }
            } else {
                Button("Open Project…", systemImage: "folder") { workspace.chooseProject() }
                Button("New Project…", systemImage: "folder.badge.plus") { workspace.activeSheet = .initProject }
            }
            SettingsLink { Label("App Settings…", systemImage: "gearshape") }.buttonStyle(.plain)
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 195, ideal: 232, max: 290)
        .safeAreaInset(edge: .top) {
            sidebarProjectHeader
        }
        .safeAreaInset(edge: .bottom) {
            sidebarFooter
        }
    }

    /// Always-visible global Project Switcher at the top of the floating Liquid Glass sidebar (Linear / Xcode standard).
    private var sidebarProjectHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    showProjectPopover.toggle()
                    Task { await workspace.refreshKnownProjects() }
                } label: {
                    HStack(spacing: 8) {
                        OutwardFrameMark(size: 29, showTile: true)
                        Text(workspace.project?.lastPathComponent ?? "All Projects")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showProjectPopover, arrowEdge: .bottom) {
                    ScrollView { projectSwitcherPopover }.frame(width: 286, height: 350)
                }
                .help("Switch OutBuild Project")

                Button {
                    workspace.jump(to: .showProjectsHub)
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(workspace.showProjectsHub || workspace.project == nil ? OutBuildTheme.signal : .secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            (workspace.showProjectsHub || workspace.project == nil) ? OutBuildTheme.selectionFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("All Projects (⌘0)")
                .accessibilityLabel("All Projects")
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 8)

            Divider().overlay(OutBuildTheme.hairline)
        }
    }

    private var projectSwitcherPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("OutBuild Projects")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 6)

            if workspace.knownProjects.isEmpty {
                Text("No registered projects found yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else {
                ForEach(workspace.knownProjects) { item in
                    let isCurrent = item.id == workspace.project?.path
                    Button {
                        showProjectPopover = false
                        if item.existsOnDisk {
                            if isCurrent {
                                workspace.showProjectsHub = false
                            } else {
                                Task { await workspace.openInteractive(item.url) }
                            }
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: isCurrent ? "checkmark" : "folder")
                                .font(.system(size: 11.5, weight: isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? OutBuildTheme.signal : .secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.system(size: 12.5, weight: isCurrent ? .semibold : .regular))
                                    .foregroundStyle(item.existsOnDisk ? .primary : .tertiary)
                                    .lineLimit(1)
                                Text(item.compactPath)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            if !item.existsOnDisk {
                                Text("Missing")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(OutBuildTheme.halted)
                            } else if let probe = workspace.projectProbes[item.id], probe.isOffline {
                                Text("Offline")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(OutBuildTheme.halted)
                            } else if let probe = workspace.projectProbes[item.id], probe.attentionCount > 0 {
                                Text("\(probe.attentionCount)")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(OutBuildTheme.signal)
                            } else if let mode = item.runtimeModeLabel {
                                Text(mode)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(isCurrent ? OutBuildTheme.selectionFill : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!item.existsOnDisk)
                }
            }

            Divider().overlay(OutBuildTheme.hairline).padding(.vertical, 4)

            popoverActionRow(title: "All Projects…", shortcut: "⌘0", icon: "square.grid.2x2") {
                showProjectPopover = false
                workspace.jump(to: .showProjectsHub)
            }
            popoverActionRow(title: "Open Folder…", shortcut: "⌘O", icon: "folder") {
                showProjectPopover = false
                workspace.chooseProject()
            }
            popoverActionRow(title: "Initialize New Project…", shortcut: "⌘⇧N", icon: "folder.badge.plus") {
                showProjectPopover = false
                workspace.activeSheet = .initProject
            }
        }
        .padding(8)
        .frame(width: 280)
    }

    private func popoverActionRow(title: String, shortcut: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                Spacer()
                Text(shortcut)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarRow(_ item: WorkspaceSection, badge: Int) -> some View {
        Label(item == .project ? "Project Settings" : item.rawValue, systemImage: item.icon)
            .tint(OutBuildTheme.signal)
            .badge(badge)
            .tag(item)
    }

    /// Clean, native identity switcher at the foot of the floating Liquid Glass sidebar.
    /// Uses a Button + Popover so custom icon & two-line typography never get flattened by NSPopUpButton.
    private var sidebarFooter: some View {
        Group {
            if workspace.project != nil {
                VStack(spacing: 0) {
                    Divider().overlay(OutBuildTheme.hairline)
                    Button {
                        showProfilePopover.toggle()
                    } label: {
                        HStack(spacing: 9) {
                            OutwardFrameMark(size: 20, showTile: true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(workspace.currentActor)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(workspace.isReadOnly ? "Read-only" : workspace.canMutate ? "Signing active" : "Writes unavailable")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(workspace.canMutate ? OutBuildTheme.verified : Color.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(workspace.busy)
                    .popover(isPresented: $showProfilePopover, arrowEdge: .top) {
                        profileSwitcherPopover
                    }
                }
            }
        }
    }

    private var profileSwitcherPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Signing Identity")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 6)

            profileChoiceRow(title: "Read-Only View", subtitle: "Browse without writes", active: workspace.isReadOnly, icon: "eye") {
                showProfilePopover = false
                Task { await workspace.selectProfile("") }
            }

            if !workspace.profiles.isEmpty {
                Divider().overlay(OutBuildTheme.hairline).padding(.vertical, 4)
                ForEach(workspace.profiles) { profile in
                    profileChoiceRow(
                        title: profile.actor,
                        subtitle: profile.name,
                        active: workspace.selectedProfile?.id == profile.id,
                        icon: "key"
                    ) {
                        showProfilePopover = false
                        Task { await workspace.selectProfile(profile.id) }
                    }
                }
            }
        }
        .padding(8)
        .frame(width: 240)
    }

    private func profileChoiceRow(title: String, subtitle: String, active: Bool, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: active ? "checkmark" : icon)
                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? OutBuildTheme.signal : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(active ? OutBuildTheme.selectionFill : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Titlebar Project Switcher

    @ViewBuilder
    private var titleProjectMenu: some View {
        if !workspace.knownProjects.isEmpty {
            Section("OutBuild Projects") {
                ForEach(workspace.knownProjects.filter(\.existsOnDisk)) { item in
                    Button {
                        Task { await workspace.openInteractive(item.url) }
                    } label: {
                        Label(
                            item.name,
                            systemImage: item.id == workspace.project?.path ? "checkmark" : "folder"
                        )
                    }
                }
            }
            Divider()
        }

        Button {
            workspace.jump(to: .showProjectsHub)
        } label: {
            Label("All Projects…", systemImage: "square.grid.2x2")
        }

        Button {
            workspace.chooseProject()
        } label: {
            Label("Open Project…", systemImage: "folder")
        }

        Button {
            workspace.activeSheet = .initProject
        } label: {
            Label("Initialize New Project…", systemImage: "folder.badge.plus")
        }

        if workspace.project != nil {
            Divider()
            Button {
                workspace.revealProjectInFinder()
            } label: {
                Label("Reveal in Finder", systemImage: "arrow.up.forward.app")
            }
        }
    }

    // MARK: - Native Grouped Liquid Glass Toolbar (Apple Landmarks / Apple Mail Pattern)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        }

        if workspace.project != nil && !workspace.showProjectsHub {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    workspace.triggerPrimaryCreate()
                } label: {
                    Label(primaryCreateLabel, systemImage: primaryCreateSymbol)
                }
                .help("\(primaryCreateLabel) (⌘N)")
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                workspace.openGlobalSearch()
            } label: {
                Label("Search OutBuild", systemImage: "magnifyingglass")
            }
            .help("Search OutBuild (⌘K)")

            if !workspace.searchQuery.isEmpty {
                Button {
                    workspace.searchQuery = ""
                } label: {
                    Label("Clear Filter", systemImage: "line.3.horizontal.decrease.circle.fill")
                }
                .help("Clear filter: \(workspace.searchQuery)")
            }

            Button {
                if workspace.showProjectsHub || workspace.project == nil {
                    Task { await workspace.refreshKnownProjects() }
                } else {
                    Task { await workspace.refresh() }
                }
            } label: {
                if workspace.busy || workspace.hydratingDetails || workspace.loadingProjects {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .disabled(workspace.busy)
            .help("Refresh (⌘R)")
        }

        if workspace.project != nil && !workspace.showProjectsHub {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    workspace.showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle Inspector (⌘I)")
            }
        }
    }

    private var primaryCreateLabel: String {
        switch workspace.section {
        case .inbox: return "Compose Message"
        case .overview, .work: return "New Task"
        case .documents: return "New Document"
        case .activity: return "Verify Signed History"
        case .agents: return "Register Principal"
        case .approvals: return "Request Approval"
        case .project: return "Run Doctor"
        }
    }

    private var primaryCreateSymbol: String {
        switch workspace.section {
        case .inbox: return "square.and.pencil"
        case .overview, .work: return "plus"
        case .documents: return "doc.badge.plus"
        case .activity: return "checkmark.seal"
        case .agents: return "person.badge.plus"
        case .approvals: return "plus.circle"
        case .project: return "plus"
        }
    }

    // MARK: - Main Workspace Stage

    private var mainStage: some View {
        VStack(spacing: 0) {
            Group {
                if workspace.showProjectsHub || workspace.project == nil {
                    VStack(spacing: 0) {
                        if let error = workspace.error {
                            errorBanner(error)
                        }
                        ProjectsHubView(workspace: workspace)
                    }
                } else if let status = workspace.status {
                    VStack(spacing: 0) {
                        if let error = workspace.error {
                            errorBanner(error)
                        }
                        activeView(status)
                    }
                } else {
                    VStack(spacing: 12) {
                        if let error = workspace.error {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.title2)
                                .foregroundStyle(OutBuildTheme.halted)
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 420)
                            HStack(spacing: 10) {
                                Button("All Projects") { workspace.jump(to: .showProjectsHub) }
                                Button("Retry") { Task { await workspace.refresh() } }
                                    .buttonStyle(.borderedProminent)
                                    .tint(OutBuildTheme.signal)
                            }
                        } else {
                            ProgressView("Loading workspace…")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(OutBuildTheme.windowCanvas)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let notice = workspace.notice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OutBuildTheme.verified)
                    Text(notice)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Button {
                        workspace.dismissNotice()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Notification")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .padding(.bottom, 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: workspace.notice)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OutBuildTheme.halted)
            Text(message)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
            Spacer()
            Button("Retry") { Task { await workspace.refresh() } }
                .controlSize(.small)
            Button { workspace.dismissError() } label: {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(OutBuildTheme.halted.opacity(0.11))
    }

    @ViewBuilder
    private func activeView(_ status: ProjectStatus) -> some View {
        switch workspace.section {
        case .overview:
            WorkspaceOverviewView(workspace: workspace, status: status)
        case .inbox:
            InboxView(workspace: workspace)
        case .work:
            WorkView(workspace: workspace)
        case .documents:
            DocumentsView(workspace: workspace)
        case .activity:
            HistoryView(workspace: workspace, status: status)
        case .agents:
            TeamView(workspace: workspace)
        case .approvals:
            ApprovalsView(workspace: workspace)
        case .project:
            ProjectOpsView(workspace: workspace)
        }
    }
}
