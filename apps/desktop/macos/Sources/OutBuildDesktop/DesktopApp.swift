import AppKit
import SwiftUI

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
            SettingsView(workspace: workspace)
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
            Button("Add Project…") {
                Task { @MainActor in workspace.addProject() }
            }
            .keyboardShortcut("o", modifiers: .command)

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

            Button("OutBuild Agent") {
                Task { @MainActor in workspace.openAgent() }
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])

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
                workspace.openGlobalSearch()
            }
            .keyboardShortcut("k", modifiers: .command)

            Button("Filter Current View…") {
                workspace.openGlobalSearch(.currentView)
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

            ForEach(ProjectPage.destinations) { page in
                Button(page.rawValue) { workspace.jump(to: .page(page)) }
                    .keyboardShortcut(page.shortcut.map { KeyboardShortcut($0, modifiers: .command) })
            }
        }

        CommandGroup(replacing: .help) {
            Button("OutBuild Guide") { workspace.reopenGuide() }
            Button("Set Up OutBuild…") { workspace.goToSetup(.welcome) }
            Divider()
            Link("OutBuild Documentation", destination: URL(string: "https://docs.outbuild.dev")!)
        }
    }
}

private extension Workspace {
    func triggerPrimaryCreate() {
        guard setup == nil else { return }
        if showsAgent { agent.newChat() } else if project == nil || showProjectsHub { addProject() } else { page.action?.run(self) }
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
    @State private var hoveredHome = false
    @State private var hoveredProjectID: String?
    @State private var hoveredAdd = false
    @State private var showProfilePopover = false
    @State private var railPendingRemoval: DiscoveredProject?

    private var isGlobalMode: Bool {
        !workspace.showsAgent && (workspace.showProjectsHub || workspace.project == nil)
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
                if let step = workspace.setup {
                    SetupView(workspace: workspace, step: step)
                        .transition(reduceMotion ? .identity : .opacity)
                } else if isGlobalMode {
                    ProjectsHubView(workspace: workspace)
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    projectShell
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isGlobalMode)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: workspace.setup == nil)
            .background { WorkspaceBackdrop() }
            .modifier(TravelingBrand(home: isGlobalMode))
            .tint(OutBuildTheme.signal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
            .sheet(isPresented: Binding(
                get: { layout.inspectorAsSheet && workspace.showInspector && !isGlobalMode && !workspace.showsAgent && workspace.setup == nil },
                set: { if layout.inspectorAsSheet { workspace.showInspector = $0 } }
            )) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Details").font(.title2.bold())
                        Spacer()
                        Button("Done") { workspace.showInspector = false }.keyboardShortcut(.cancelAction)
                    }
                    .padding(.horizontal, OutBuildMetrics.columnGutter)
                    .frame(height: OutBuildMetrics.header)
                    Hairline()
                    InspectorPanelView(workspace: workspace)
                }
                .frame(width: 440, height: 450)
            }
            .accessibilityHidden(workspace.showCommandPalette)
        }
        .overlayPreferenceValue(NoticePlacementKey.self) { placement in
            if let notice = workspace.notice {
                NoticeOverlay(message: notice, placement: placement, dismiss: workspace.dismissNotice)
                    .transition(.opacity)
            }
        }
        .overlayPreferenceValue(SearchOriginKey.self) { origin in
            if workspace.showCommandPalette {
                GeometryReader { geometry in
                    WorkspaceSearch(workspace: workspace, origin: origin.map { geometry[$0] },
                                    size: geometry.size)
                }
                .transition(.identity)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: workspace.notice)
        .sheet(item: $workspace.activeSheet) { sheet in
            WorkspaceSheetRouter(workspace: workspace, sheet: sheet)
        }
        .signingSheet(workspace, over: false)
        .removeProjectAlert($railPendingRemoval, workspace: workspace)
        .onChange(of: workspace.page, initial: true) {
            if workspace.guideStep.map({ $0.page != workspace.page }) == true { workspace.guideStep = nil }
        }
        .task {
            if let directory = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_PROJECT"],
               workspace.project == nil {
                await workspace.open(URL(fileURLWithPath: directory, isDirectory: true))
            }
            await workspace.refreshKnownProjects()
            await workspace.loadGlobalSystemInfo()
            await workspace.loadOwnerProfile()
            await OutBuildSnapshotHarness.runIfRequested(workspace: workspace)
        }
    }

    // MARK: - 76pt Far-Left Seamless Project Rail (Enclosing Traffic Lights)

    private var projectRail: some View {
        VStack(spacing: 0) {
            Group {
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
            }
            .frame(height: OutBuildMetrics.header)

            AgentRailButton(workspace: workspace, center: workspace.agent)
                .padding(.top, 12)
            Hairline().frame(width: 30).padding(.top, 12)

            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    ForEach(railProjects) { item in
                        let selected = !workspace.showsAgent && item.id == workspace.project?.path
                        let hovered = hoveredProjectID == item.id
                        Button { workspace.show(item) } label: {
                            ZStack(alignment: .leading) {
                                ProjectTile(item, selected: selected, hovered: hovered, size: 44)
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
                            ProjectActions(workspace: workspace, project: item, pendingRemoval: $railPendingRemoval)
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
                        .modifier(ProjectReorder(item: item))
                    }

                    let addShape = RoundedRectangle(cornerRadius: hoveredAdd ? 14 : 22, style: .continuous)
                    Button {
                        workspace.addProject()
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
                    .help("Add Project (⌘O)")
                    .accessibilityLabel("Add Project")
                    .onHover { inside in hoveredAdd = inside }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredAdd)
                }
                .modifier(ProjectListDrag(workspace: workspace))
                .padding(.vertical, 12)
            }
            .outbuildScrollEdge(canvas: nil)
            .scrollIndicators(.hidden)

            Hairline().frame(width: 30)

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
        .onDisappear {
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
                Image(systemName: "person.crop.circle")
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
        .help("Project owner · \(workspace.currentActor)")
        .accessibilityLabel("Signing Identity: \(workspace.currentActor)")
        .popover(isPresented: $showProfilePopover, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 6) {
                Text(workspace.project?.lastPathComponent ?? "OutBuild").font(.headline)
                Text(workspace.selectedProfile.map { "Owner · " + $0.actor } ?? "No active owner")
                Text(workspace.canMutate ? "Signing active" : "Writes unavailable").foregroundStyle(.secondary)
            }.padding(16)
        }
    }

    // MARK: - 244pt Collapsible Single-Project Sidebar (Merged Glass With Rail)

    private var projectSidebar: some View {
        VStack(spacing: 0) {
            projectSidebarHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(ProjectPage.destinations) { sidebarNavLink($0) }
                    if workspace.showsGuide {
                        GuideCard(workspace: workspace).padding(.top, 16)
                    }
                }
                .padding(.horizontal, OutBuildMetrics.rowInset)
                .padding(.vertical, 16)
            }
            .outbuildScrollEdge(canvas: nil)
            .id(workspace.project?.path ?? "none")
        }
    }

    private var projectSidebarHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            if let project = workspace.project {
                ProjectTile(projectID: workspace.projectID, name: project.lastPathComponent, hovered: true, size: 32)
            }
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
                    .frame(width: 28, height: 28, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide Project Sidebar (⌘\\)")
            .accessibilityLabel("Hide Project Sidebar")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, OutBuildMetrics.columnGutter)
        .frame(height: OutBuildMetrics.header)
    }

    private func sidebarNavLink(_ sec: ProjectPage) -> some View {
        let active = workspace.page.destination == sec
        let count = switch sec {
        case .tasks: activeTasksCount
        case .approvals: workspace.pendingApprovals.count
        case .inbox: workspace.pendingActionCount
        default: 0
        }
        let blocked = sec == .tasks ? workspace.allTasks.filter { $0.status == "BLOCKED" }.count : 0
        return Button {
            workspace.jump(to: .page(sec))
        } label: {
            HStack(spacing: 9) {
                Image(systemName: sec.icon)
                    .font(.system(size: 12.5))
                    .foregroundStyle(active ? OutBuildTheme.signal : .secondary)
                    .frame(width: 18)
                Text(sec.rawValue)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? OutBuildTheme.signal : .primary)
                Spacer()
                if blocked > 0 {
                    Text("\(blocked) blocked")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(OutBuildTheme.halted)
                }
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(active ? OutBuildTheme.signal : .secondary)
                }
            }
            .padding(.horizontal, OutBuildMetrics.rowInset)
            .frame(minHeight: 30)
            .background(active ? OutBuildTheme.selectionFill : .clear,
                        in: RoundedRectangle(cornerRadius: OutBuildMetrics.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(sec.rawValue + (sec.shortcut.map { "  ⌘\($0.character)" } ?? ""))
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

                        Hairline(axis: .vertical).frame(height: 14).padding(.horizontal, 2)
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

            if workspace.showProjectSidebar {
                Text(workspace.page.rawValue).font(.headline).lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.project?.lastPathComponent ?? "OutBuild")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(workspace.page.rawValue)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // The expanded sidebar already lists every page, so the section
            // menu only appears when the sidebar is hidden.
            if !workspace.showProjectSidebar {
                Menu {
                    ForEach(ProjectPage.destinations) { page in
                        Button(page.rawValue, systemImage: page == workspace.page.destination ? "checkmark" : page.icon) {
                            workspace.jump(to: .page(page))
                        }
                    }
                } label: {
                    Label(workspace.page.rawValue, systemImage: workspace.page.icon)
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .frame(maxWidth: compactToolbar ? 164 : 220)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .outbuildFloatingGlassCapsule()

                Spacer(minLength: 8)
            }

            OutBuildGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if let action = workspace.page.action {
                        Button {
                            action.run(workspace)
                        } label: {
                            Image(systemName: action.symbol)
                                .frame(minWidth: 18, minHeight: 22)
                                .contentShape(Circle())
                        }
                        .outbuildGlassButton()
                        .tint(OutBuildTheme.actionTint)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .help("\(action.label) (⌘N)")
                        .accessibilityLabel(action.label)
                        .guideSpot(.create, in: workspace)
                    }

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

                }
            }

            SearchLauncher(workspace: workspace,
                           placement: !compactToolbar && layout.availableWidth > 1080 && !workspace.showInspector
                               ? .toolbar : .compact)
        }
        .padding(.horizontal, OutBuildMetrics.gutter)
        .frame(height: OutBuildMetrics.header)
    }

    // MARK: - Project navigation

    private var projectShell: some View {
        let canvas = workspace.section == .documents ? OutBuildTheme.editorialCanvas : OutBuildTheme.windowCanvas
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                projectRail
                if workspace.showProjectSidebar {
                    Group {
                        if workspace.showsAgent {
                            AgentSidebar(workspace: workspace, center: workspace.agent)
                        } else {
                            projectSidebar
                        }
                    }
                        .frame(width: 244)
                        .transition(PanelMotion.transition(reduceMotion: reduceMotion, offset: -12))
                }
            }
            .background(Color.primary.opacity(0.035).ignoresSafeArea(.container, edges: .top))
            Hairline(axis: .vertical).ignoresSafeArea(.container, edges: .top)

            if workspace.showsAgent {
                AgentView(workspace: workspace, center: workspace.agent)
                    .transition(PanelMotion.transition(reduceMotion: reduceMotion))
            } else {
                projectPanes(canvas)
            }
        }
        .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: workspace.showsAgent)
    }

    private func projectPanes(_ canvas: Color) -> some View {
        HStack(spacing: 0) {
            PanelSwap(selection: workspace.project?.path) {
                GeometryReader { bounds in
                    PanelSwap(selection: workspace.status == nil ? nil : workspace.section) {
                        if let status = workspace.status {
                            VStack(spacing: 0) {
                                if let error = workspace.error {
                                    ErrorStrip(message: error, retry: { Task { await workspace.refresh() } },
                                               dismiss: workspace.dismissError)
                                        .padding(.horizontal, OutBuildMetrics.gutter)
                                        .padding(.bottom, 8)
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
            .outbuildNoticeArea(\.page)
            .safeAreaInset(edge: .top, spacing: 0) {
                projectFloatingTopBar
                    .frame(maxWidth: .infinity)
                    .background(canvas.ignoresSafeArea(.container, edges: .top))
            }
            .background(canvas.ignoresSafeArea(.container, edges: .top))

            if workspace.showInspector && !layout.inspectorAsSheet {
                HStack(spacing: 0) {
                    // On the pane's canvas, or the see-through window tints it.
                    Hairline(axis: .vertical)
                        .background(OutBuildTheme.windowCanvas)
                        .ignoresSafeArea(.container, edges: .top)
                    InspectorPanelView(workspace: workspace)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            Text("Details").font(.headline)
                                .accessibilityAddTraits(.isHeader)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, OutBuildMetrics.columnGutter)
                                .frame(height: OutBuildMetrics.header)
                                .background(OutBuildTheme.windowCanvas.ignoresSafeArea(.container, edges: .top))
                        }
                        .frame(width: 300)
                        .background(OutBuildTheme.windowCanvas)
                }
                .transition(PanelMotion.transition(reduceMotion: reduceMotion))
            }
        }
        .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: workspace.showProjectSidebar)
        .animation(PanelMotion.animation(reduceMotion: reduceMotion), value: workspace.showInspector)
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
