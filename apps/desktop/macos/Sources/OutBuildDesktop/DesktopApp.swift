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
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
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

            Button("Back") {
                Task { @MainActor in workspace.goBack() }
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("Forward") {
                Task { @MainActor in workspace.goForward() }
            }
            .keyboardShortcut("]", modifiers: .command)

            Button("Toggle Project Sidebar") {
                Task { @MainActor in workspace.showProjectSidebar.toggle() }
            }
            .keyboardShortcut("\\", modifiers: .command)

            Divider()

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

struct WorkspaceLayout {
    let availableWidth: CGFloat

    init(window: CGFloat, sidebar: Bool) {
        availableWidth = window - 76 - 1 - (sidebar ? 244 : 0)
    }

    var inspectorAsSheet: Bool { availableWidth < 900 }

    func useSectionMenu(inspecting: Bool) -> Bool {
        let inspectorWidth: CGFloat = inspecting && !inspectorAsSheet ? 301 : 0
        return availableWidth - inspectorWidth < 880
    }
}

struct WorkspaceRootView: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var windowWidth: CGFloat = 920
    private var layout: WorkspaceLayout {
        WorkspaceLayout(window: windowWidth, sidebar: workspace.showProjectSidebar)
    }
    private var compactToolbar: Bool { layout.useSectionMenu(inspecting: workspace.showInspector) }
    @State private var revealProjects = false
    @State private var hoveredHome = false
    @State private var hoveredProjectID: String?
    @State private var hoveredAdd = false
    @State private var showAddMenu = false
    @State private var showProfilePopover = false
    @State private var railPendingRemoval: DiscoveredProject?

    private var isGlobalMode: Bool {
        workspace.showProjectsHub || workspace.project == nil
    }

    private var missingCount: Int {
        workspace.knownProjects.filter { !$0.existsOnDisk }.count
    }

    private var railProjects: [DiscoveredProject] {
        workspace.knownProjects.filter(\.existsOnDisk)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                if isGlobalMode {
                    ProjectsHubView(workspace: workspace)
                        .transition(PanelMotion.transition(reduceMotion: reduceMotion, offset: -12))
                } else {
                    projectShell
                        .transition(PanelMotion.transition(reduceMotion: reduceMotion))
                }
            }
            .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: isGlobalMode)
            .background { WorkspaceBackdrop() }
            .modifier(TravelingBrand(home: isGlobalMode))
            .tint(OutBuildTheme.signal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
            .sheet(isPresented: Binding(
                get: { layout.inspectorAsSheet && workspace.showInspector && !isGlobalMode },
                set: { if layout.inspectorAsSheet { workspace.showInspector = $0 } }
            )) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Details").font(.title2.bold())
                        Spacer()
                        Button("Done") { workspace.showInspector = false }.keyboardShortcut(.cancelAction)
                    }
                    .padding()
                    Divider()
                    InspectorPanelView(workspace: workspace)
                }
                .frame(width: 440, height: 450)
            }
            .accessibilityHidden(workspace.showCommandPalette)

            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let notice = workspace.notice {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(OutBuildTheme.verified)
                        Text(notice)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(3)
                            .help(notice)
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
                    .outbuildFloatingGlassCapsule()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .transition(.opacity)
                }
            }

            if workspace.showCommandPalette {
                CommandPaletteView(workspace: workspace, isPresented: $workspace.showCommandPalette)
                    .id(workspace.globalSearchSession)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(20)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: workspace.showCommandPalette)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: workspace.notice)
        .sheet(item: $workspace.activeSheet) { sheet in
            WorkspaceSheetRouter(workspace: workspace, sheet: sheet)
        }
        .sheet(item: $workspace.selectedCLICommand) { command in
            CommandDetailView(workspace: workspace, command: command)
        }
        .sheet(item: $workspace.elevatedRequest) { req in
            ElevatedConfirmationSheet(workspace: workspace, request: req)
        }
        .alert(
            "Remove \"\(railPendingRemoval?.name ?? "Project")\" from OutBuild?",
            isPresented: Binding(
                get: { railPendingRemoval != nil },
                set: { if !$0 { railPendingRemoval = nil } }
            ),
            presenting: railPendingRemoval
        ) { target in
            Button("Remove Project", role: .destructive) {
                railPendingRemoval = nil
                Task { await workspace.removeProject(target) }
            }
            Button("Cancel", role: .cancel) {
                railPendingRemoval = nil
            }
        } message: { target in
            let count = target.profiles.count
            let profileWord = count == 1 ? "profile" : "profiles"
            let projectID = target.projectID ?? target.name
            Text("This removes \(count) local signing \(profileWord) and saved Keychain credentials for \(projectID) on this Mac. Files in \(target.compactPath) are not deleted on disk.")
        }
        .task {
            if let directory = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_PROJECT"],
               workspace.project == nil {
                await workspace.open(URL(fileURLWithPath: directory, isDirectory: true))
            }
            await workspace.refreshKnownProjects()
            await workspace.loadGlobalSystemInfo()
            await OutBuildSnapshotHarness.runIfRequested(workspace: workspace)
        }
    }

    // MARK: - 76pt Far-Left Seamless Project Rail (Enclosing Traffic Lights)

    private var projectRail: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                let homeShape = RoundedRectangle(
                    cornerRadius: hoveredHome ? 14 : 22,
                    style: .continuous
                )
                Button {
                    workspace.jump(to: .showProjectsHub)
                } label: {
                    ZStack(alignment: .leading) {
                        ZStack(alignment: .topTrailing) {
                            BrandSlot.rail
                                .frame(width: 44, height: 44)
                                .background(
                                    hoveredHome
                                        ? OutBuildTheme.signal.opacity(0.09)
                                        : Color(nsColor: .controlBackgroundColor),
                                    in: homeShape
                                )
                                .clipShape(homeShape)
                                .overlay(
                                    homeShape.strokeBorder(
                                        OutBuildTheme.hairline,
                                        lineWidth: 1
                                    )
                                )

                            if workspace.globalAttentionBadgeCount > 0 {
                                Circle()
                                    .fill(missingCount > 0 ? OutBuildTheme.halted : OutBuildTheme.signal)
                                    .frame(width: 9, height: 9)
                                    .overlay(
                                        Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                                    )
                                    .offset(x: 2, y: -2)
                            }
                        }
                        .frame(width: 76)

                        Capsule().fill(Color.primary)
                            .frame(width: 4, height: hoveredHome ? 15 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("OutBuild Home & All Projects (⌘0)")
                .accessibilityLabel("OutBuild Global Home")
                .onHover { inside in hoveredHome = inside }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredHome)

                Rectangle()
                    .fill(OutBuildTheme.hairline)
                    .frame(width: 30, height: 1)
                    .padding(.vertical, 2)
            }
            .padding(.top, 42)
            .padding(.bottom, 10)

            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    ForEach(Array(railProjects.enumerated()), id: \.element.id) { index, item in
                        let selected = item.id == workspace.project?.path
                        let hovered = hoveredProjectID == item.id
                        Button {
                            if item.id == workspace.project?.path {
                                workspace.showProjectsHub = false
                            } else {
                                Task { await workspace.openInteractive(item.url) }
                            }
                        } label: {
                            ZStack(alignment: .leading) {
                                ProjectMonogramTile(
                                    monogram: item.monogram,
                                    selected: selected,
                                    hovered: hovered,
                                    size: 44
                                )
                                .frame(width: 76)

                                Capsule().fill(Color.primary)
                                    .frame(width: 4, height: selected ? 32 : hovered ? 15 : 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(item.name) — \(item.compactPath)")
                        .accessibilityLabel(item.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .onHover { inside in
                            if inside { hoveredProjectID = item.id } else if hovered { hoveredProjectID = nil }
                        }
                        .contextMenu {
                            Button("Open \(item.name)") {
                                if item.id == workspace.project?.path {
                                    workspace.showProjectsHub = false
                                } else {
                                    Task { await workspace.openInteractive(item.url) }
                                }
                            }
                            ProjectMoveCommands(workspace: workspace, item: item)
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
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
                            if item.isRegistered && item.projectID != nil {
                                Button("Remove from OutBuild…", role: .destructive) {
                                    railPendingRemoval = item
                                }
                            } else {
                                Button("Remove from Recent", role: .destructive) {
                                    workspace.removeRecentProject(item.url)
                                }
                            }
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
                        .modifier(ProjectReorder(item: item))
                        .opacity(reduceMotion || revealProjects ? 1 : 0)
                        .scaleEffect(reduceMotion || revealProjects ? 1 : 0.72)
                        .animation(reduceMotion ? nil : .spring(duration: 0.36, bounce: 0.18)
                            .delay(0.10 + Double(min(index, 6)) * 0.04), value: revealProjects)
                    }

                    let addShape = RoundedRectangle(cornerRadius: hoveredAdd ? 14 : 22, style: .continuous)
                    Button {
                        showAddMenu.toggle()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(hoveredAdd ? OutBuildTheme.signal : .secondary)
                            .frame(width: 44, height: 44)
                            .background(
                                hoveredAdd ? OutBuildTheme.signal.opacity(0.12) : Color.primary.opacity(0.045),
                                in: addShape
                            )
                            .overlay(addShape.strokeBorder(OutBuildTheme.hairline, lineWidth: 1))
                            .frame(width: 76)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open or Initialize Project")
                    .accessibilityLabel("Add Project")
                    .onHover { inside in hoveredAdd = inside }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredAdd)
                    .popover(isPresented: $showAddMenu, arrowEdge: .trailing) {
                        VStack(alignment: .leading, spacing: 4) {
                            popoverActionRow(title: "Open Folder…", shortcut: "⌘O", icon: "folder") {
                                showAddMenu = false
                                workspace.chooseProject()
                            }
                            popoverActionRow(title: "Initialize New Project…", shortcut: "⌘⇧N", icon: "folder.badge.plus") {
                                showAddMenu = false
                                workspace.activeSheet = .initProject
                            }
                            Divider().overlay(OutBuildTheme.hairline)
                            popoverActionRow(title: "All Projects…", shortcut: "⌘0", icon: "square.grid.2x2") {
                                showAddMenu = false
                                workspace.jump(to: .showProjectsHub)
                            }
                        }
                        .padding(8)
                        .frame(width: 245)
                    }
                }
                .modifier(ProjectListDrag(workspace: workspace))
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)

            Divider().frame(width: 30)

            railIdentityButton

            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
            .accessibilityLabel("App Settings")
            .padding(.bottom, 10)
        }
        .frame(width: 76)
        .task {
            await Task.yield()
            if !Task.isCancelled { revealProjects = true }
        }
        .onDisappear {
            revealProjects = false
            hoveredHome = false
            hoveredProjectID = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Projects")
    }

    private var railIdentityButton: some View {
        Button {
            showProfilePopover.toggle()
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: workspace.isReadOnly ? "eye.circle" : "person.crop.circle")
                    .font(.system(size: 17))
                    .foregroundStyle(workspace.canMutate ? .primary : .secondary)
                    .frame(width: 44, height: 36)
                Circle()
                    .fill(workspace.canMutate ? OutBuildTheme.verified : .secondary)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    .offset(x: -10, y: -6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(workspace.busy)
        .help("\(workspace.currentActor) — \(workspace.isReadOnly ? "Read-Only" : workspace.canMutate ? "Signing active" : "Select workspace to sign")")
        .accessibilityLabel("Signing Identity: \(workspace.currentActor)")
        .popover(isPresented: $showProfilePopover, arrowEdge: .trailing) {
            profileSwitcherPopover
        }
    }

    private var profileSwitcherPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Signing Identity")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 6)

            if workspace.project == nil {
                Text("Open a project workspace to choose its local signing profile or switch between Signing and Read-Only.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else {
                profileChoiceRow(
                    title: "Read-Only View",
                    subtitle: "Browse without writes",
                    active: workspace.isReadOnly,
                    icon: "eye"
                ) {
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
        }
        .padding(8)
        .frame(width: 245)
    }

    private func profileChoiceRow(
        title: String,
        subtitle: String,
        active: Bool,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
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
            .background(
                active ? OutBuildTheme.selectionFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func popoverActionRow(
        title: String,
        shortcut: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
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

    // MARK: - 244pt Collapsible Single-Project Sidebar (Merged Glass With Rail)

    private var projectSidebar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workspace.project?.lastPathComponent ?? "OutBuild")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text(projectSidebarSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    workspace.showProjectSidebar = false
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide Project Sidebar (⌘\\)")
                .accessibilityLabel("Hide Project Sidebar")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider().padding(.horizontal, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Discussions")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)

                    let discussions = Array(workspace.allInboxEntries.prefix(5))
                    if discussions.isEmpty {
                        Button {
                            workspace.jump(to: .section(.inbox))
                        } label: {
                            Label("Open Inbox", systemImage: "tray")
                                .font(.system(size: 12.5))
                                .foregroundStyle(workspace.section == .inbox ? OutBuildTheme.signal : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(discussions) { entry in
                            let selected = workspace.section == .inbox && workspace.selectedInboxID == entry.id
                            Button {
                                workspace.jump(to: .inbox(entry.id))
                            } label: {
                                HStack(spacing: 10) {
                                    ProviderMark(actor: entry.sender, size: 19)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(2)
                                        Text(entry.sender)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(9)
                                .background(
                                    selected ? OutBuildTheme.signal.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(entry.title)
                        }

                        if workspace.allInboxEntries.count > 5 {
                            Button("All Discussions (\(workspace.allInboxEntries.count))") {
                                workspace.jump(to: .section(.inbox))
                                workspace.inboxFilter = .all
                                workspace.searchQuery = ""
                                workspace.inboxSurface = .discussion
                                workspace.browsingInbox = true
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(OutBuildTheme.signal)
                            .buttonStyle(.plain)
                            .padding(.horizontal, 4)
                        }
                    }

                    Divider().padding(.vertical, 4)

                    Text("Documents")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)

                    let docs = Array(workspace.allDocuments.prefix(4))
                    if docs.isEmpty {
                        Button {
                            workspace.jump(to: .section(.documents))
                        } label: {
                            Label("Open Documents", systemImage: "doc.text")
                                .font(.system(size: 12.5))
                                .foregroundStyle(workspace.section == .documents ? OutBuildTheme.signal : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(docs) { doc in
                            let selected = workspace.section == .documents && workspace.selectedDocumentID == doc.id
                            Button {
                                workspace.jump(to: .document(doc.id))
                            } label: {
                                Label(doc.title, systemImage: "doc.text")
                                    .font(.system(size: 13))
                                    .lineLimit(2)
                                    .foregroundStyle(selected ? OutBuildTheme.signal : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Agents")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 10)

                    let agents = Array(workspace.allAgents.prefix(4))
                    ForEach(agents) { agent in
                        let selected = workspace.section == .agents && workspace.selectedAgentID == agent.id
                        Button {
                            workspace.jump(to: .agent(agent.id))
                        } label: {
                            HStack(spacing: 10) {
                                ProviderMark(actor: agent.id, size: 18, human: agent.isHuman)
                                Text(agent.displayLabel)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .foregroundStyle(selected ? OutBuildTheme.signal : .primary)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().padding(.vertical, 4)

                    Text("Workspace")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)

                    sidebarNavLink(.work, title: "Work", count: activeTasksCount)
                    sidebarNavLink(.approvals, title: "Approvals", count: workspace.pendingApprovals.count)
                    sidebarNavLink(.activity, title: "Activity", count: 0)
                    sidebarNavLink(.overview, title: "Overview", count: 0)
                    sidebarNavLink(.project, title: "Project Settings", count: 0)
                }
                .padding(16)
            }
            .outbuildScrollEdge(.top)
            .id(workspace.project?.path ?? "none")
        }
    }

    private func sidebarNavLink(_ sec: WorkspaceSection, title: String, count: Int) -> some View {
        let active = workspace.section == sec
        return Button {
            workspace.jump(to: .section(sec))
        } label: {
            HStack(spacing: 9) {
                Image(systemName: sec.icon)
                    .font(.system(size: 12.5))
                    .foregroundStyle(active ? OutBuildTheme.signal : .secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? OutBuildTheme.signal : .primary)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(active ? OutBuildTheme.signal : .secondary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var projectSidebarSubtitle: String {
        guard let status = workspace.status else {
            return workspace.busy ? "Loading…" : "OutBuild"
        }
        let verified = status.integrity.verified ? "Verified" : "Unverified"
        return "\(verified) · \(status.integrity.event_count) events"
    }

    private var activeTasksCount: Int {
        workspace.allTasks.filter {
            !$0.isArchived && $0.status != "COMPLETED" && $0.status != "CANCELLED"
        }.count
    }

    // MARK: - Project Mode Floating Liquid Glass Top Bar

    private var primarySectionPills: [WorkspaceSection] {
        var list: [WorkspaceSection] = [.inbox, .work, .documents, .activity]
        if !list.contains(workspace.section) {
            list.append(workspace.section)
        }
        return list
    }

    private var projectFloatingTopBar: some View {
        HStack(spacing: 12) {
            OutBuildGlassContainer(spacing: 10) {
                HStack(spacing: 2) {
                    if !workspace.showProjectSidebar {
                        Button {
                            workspace.showProjectSidebar = true
                        } label: {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 13.5, weight: .medium))
                                .frame(width: 30, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show Project Sidebar (⌘\\)")
                        .accessibilityLabel("Show Project Sidebar")

                        Divider().frame(height: 14).padding(.horizontal, 2)
                    }

                    Button { workspace.goBack() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!workspace.canGoBack)
                    .help("Back (⌘[)")
                    .accessibilityLabel("Back")

                    Button { workspace.goForward() } label: {
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!workspace.canGoForward)
                    .help("Forward (⌘])")
                    .accessibilityLabel("Forward")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .outbuildFloatingGlassCapsule()
            }

            if !compactToolbar || !workspace.showProjectSidebar {
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.project?.lastPathComponent ?? "OutBuild")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(floatingSubtitleText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if compactToolbar {
                Menu(
                    workspace.section == .project ? "Project Settings" : workspace.section.rawValue,
                    systemImage: workspace.section.icon
                ) {
                    ForEach(WorkspaceSection.allCases) { sec in
                        Button(sec == .project ? "Project Settings" : sec.rawValue) {
                            workspace.jump(to: .section(sec))
                        }
                    }
                }
                .labelStyle(.titleAndIcon)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .outbuildFloatingGlassCapsule()
            } else {
                HStack(spacing: 2) {
                    ForEach(primarySectionPills) { tab in
                        let active = workspace.section == tab
                        Button {
                            workspace.jump(to: .section(tab))
                        } label: {
                            Text(tab == .project ? "Settings" : tab.rawValue)
                                .fixedSize(horizontal: true, vertical: false)
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? .primary : .secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    active ? Color.primary.opacity(0.11) : Color.clear,
                                    in: Capsule()
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .outbuildFloatingGlassCapsule()
            }

            Spacer(minLength: 8)

            OutBuildGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        workspace.triggerPrimaryCreate()
                    } label: {
                        Image(systemName: primaryCreateSymbol)
                            .frame(minWidth: 18, minHeight: 22)
                            .contentShape(Circle())
                    }
                    .outbuildGlassButton()
                    .tint(OutBuildTheme.actionTint)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .help("\(primaryCreateLabel) (⌘N)")
                    .accessibilityLabel(primaryCreateLabel)

                    HStack(spacing: 2) {
                    Button {
                        Task { await workspace.refresh() }
                    } label: {
                        if workspace.busy || workspace.hydratingDetails {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 28, height: 28)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(workspace.busy)
                    .help("Refresh (⌘R)")
                    .accessibilityLabel("Refresh")

                    if !workspace.searchQuery.isEmpty {
                        Button {
                            workspace.searchQuery = ""
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(OutBuildTheme.signal)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Clear filter: \(workspace.searchQuery)")
                        .accessibilityLabel("Clear Filter")
                    }

                    Button {
                        workspace.showInspector.toggle()
                    } label: {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(workspace.showInspector ? OutBuildTheme.signal : .primary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Inspector (⌘I)")
                    .accessibilityLabel("Toggle Inspector")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .outbuildFloatingGlassCapsule()

                Button {
                    workspace.openGlobalSearch()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                        if !compactToolbar && layout.availableWidth > 1080 && !workspace.showInspector {
                            Text("Search")
                            Text("⌘K").font(.callout.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minWidth: 18, minHeight: 22)
                    .contentShape(Capsule())
                }
                .outbuildGlassButton()
                .tint(nil)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .help("Search OutBuild (⌘K)")
                .accessibilityLabel("Search OutBuild")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var floatingSubtitleText: String {
        let sectionLabel = workspace.section == .project ? "Project Settings" : workspace.section.rawValue
        guard let status = workspace.status else { return sectionLabel }
        return "\(sectionLabel) · \(status.integrity.event_count) events"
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
        case .project: return "stethoscope"
        }
    }

    // MARK: - Project navigation

    private var projectShell: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                projectRail
                if workspace.showProjectSidebar {
                    projectSidebar
                        .frame(width: 244)
                        .transition(PanelMotion.transition(reduceMotion: reduceMotion, offset: -12))
                }
            }
            .background(Color.primary.opacity(0.035).ignoresSafeArea(.container, edges: .top))
            Divider().opacity(0.35)

            PanelSwap(selection: workspace.project?.path) {
                GeometryReader { bounds in
                    PanelSwap(selection: workspace.status == nil ? nil : workspace.section) {
                        if let status = workspace.status {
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
                                    WorkspaceLoading()
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(width: bounds.size.width, height: bounds.size.height)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                projectFloatingTopBar
            }
            .background {
                (workspace.section == .documents ? OutBuildTheme.editorialCanvas : OutBuildTheme.windowCanvas)
                    .ignoresSafeArea(.container, edges: .top)
            }

            if workspace.showInspector && !layout.inspectorAsSheet {
                HStack(spacing: 0) {
                    Divider().opacity(0.35)
                    InspectorPanelView(workspace: workspace)
                        .frame(width: 300)
                        .background(OutBuildTheme.windowCanvas)
                }
                .transition(PanelMotion.transition(reduceMotion: reduceMotion))
            }
        }
        .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: workspace.showProjectSidebar)
        .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: workspace.showInspector)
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
