import AppKit
import SwiftUI

@main
struct DesktopApp: App {
    // Plain immutable reference: avoids invalidating the entire App/Scene graph
    // (including Main Menu & MenuBarExtra) on every Workspace state publish.
    private let workspace = Workspace()

    @AppStorage("dev.outbuild.desktop.appearance")
    private var appearanceRaw = OutBuildTheme.AppearancePreference.system.rawValue

    @AppStorage("dev.outbuild.desktop.showMenuBar")
    private var showMenuBar = true

    @Environment(\.openWindow) private var openWindow

    private var preferredScheme: ColorScheme? {
        OutBuildTheme.AppearancePreference(rawValue: appearanceRaw)?.colorScheme
    }

    /// Idempotent binding for MenuBarExtra(isInserted:) to prevent macOS 26/27 KVO write-back
    /// from writing unchanged values to UserDefaults and causing an infinite AppGraph loop.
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
                .frame(minWidth: 880, minHeight: 560)
                .preferredColorScheme(preferredScheme)
        }
        .defaultSize(width: 1240, height: 780)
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
                Task { @MainActor in
                    workspace.chooseProject()
                }
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Reveal Project in Finder") {
                Task { @MainActor in
                    workspace.revealProjectInFinder()
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        CommandMenu("Workspace") {
            Button("Command Palette…") {
                Task { @MainActor in
                    withAnimation(.easeOut(duration: 0.16)) {
                        workspace.showCommandPalette.toggle()
                    }
                }
            }
            .keyboardShortcut("k", modifiers: .command)

            Divider()

            Button("Refresh") {
                Task { @MainActor in
                    await workspace.refresh()
                }
            }
            .keyboardShortcut("r", modifiers: .command)

            Button("Verify Signed History") {
                Task { @MainActor in
                    workspace.jump(to: .verifyHistory)
                }
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])

            Divider()

            Button("Inbox") {
                Task { @MainActor in workspace.section = .inbox }
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("Work") {
                Task { @MainActor in workspace.section = .work }
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("Documents") {
                Task { @MainActor in workspace.section = .documents }
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("Team") {
                Task { @MainActor in workspace.section = .team }
            }
            .keyboardShortcut("4", modifiers: .command)

            Button("Approvals") {
                Task { @MainActor in workspace.section = .approvals }
            }
            .keyboardShortcut("5", modifiers: .command)

            Button("Timeline") {
                Task { @MainActor in workspace.section = .timeline }
            }
            .keyboardShortcut("6", modifiers: .command)
        }
    }
}

struct WorkspaceRootView: View {
    @ObservedObject var workspace: Workspace

    private var sectionBinding: Binding<WorkspaceSection?> {
        Binding(
            get: { workspace.section },
            set: { workspace.section = $0 ?? .inbox }
        )
    }

    var body: some View {
        ZStack {
            NavigationSplitView {
                sidebar
            } detail: {
                mainStage
            }
            .navigationTitle(workspace.project?.lastPathComponent ?? "OutBuild")
            .navigationSubtitle(subtitleText)
            .toolbarTitleMenu { titleProjectMenu }
            .searchable(text: $workspace.searchQuery, placement: .toolbar, prompt: "Filter")
            .outbuildMinimizedSearch()
            .toolbar { toolbarContent }

            if workspace.showCommandPalette {
                CommandPaletteView(workspace: workspace, isPresented: $workspace.showCommandPalette)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .zIndex(20)
            }
        }
        .animation(.easeOut(duration: 0.16), value: workspace.showCommandPalette)
        .task {
            if let directory = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_PROJECT"],
               workspace.project == nil {
                await workspace.openInteractive(URL(fileURLWithPath: directory, isDirectory: true))
            }
        }
    }

    private var subtitleText: String {
        guard let status = workspace.status else { return "" }
        let verified = status.integrity.verified ? "Verified" : "Unverified"
        return "\(verified) · \(status.integrity.event_count) events"
    }

    // MARK: - Native Liquid Glass Sidebar (Zero Opaque Background Overrides)

    private var sidebar: some View {
        List(selection: sectionBinding) {
            Section("Focus") {
                sidebarRow(.inbox, badge: workspace.totalAttentionCount)
                sidebarRow(.work, badge: 0)
            }

            Section("Workspace") {
                sidebarRow(.documents, badge: 0)
                sidebarRow(.team, badge: 0)
                sidebarRow(.approvals, badge: workspace.pendingApprovals.count)
                sidebarRow(.timeline, badge: 0)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 185, ideal: 215, max: 260)
        .safeAreaInset(edge: .bottom) {
            identityPillFooter
        }
    }

    private func sidebarRow(_ item: WorkspaceSection, badge: Int) -> some View {
        Label(item.rawValue, systemImage: item.icon)
            .badge(badge)
            .tag(item)
    }

    /// Clean, tactile identity switcher at the foot of the native Liquid Glass sidebar.
    /// Uses a quiet adaptive fill rather than a second glass layer to avoid glass-on-glass stacking.
    private var identityPillFooter: some View {
        Group {
            if workspace.project != nil {
                Menu {
                    Button {
                        Task { await workspace.selectProfile("") }
                    } label: {
                        Label("Read-Only View", systemImage: workspace.isReadOnly ? "checkmark" : "eye")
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
                    HStack(spacing: 9) {
                        OutwardFrameMark(size: 20, animated: false, showTile: true)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(workspace.currentActor)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(workspace.isReadOnly ? "Read-only · Click to sign" : "Signed profile active")
                                .font(.system(size: 10))
                                .foregroundStyle(workspace.isReadOnly ? Color.secondary : OutBuildTheme.signal)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .disabled(workspace.busy)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Native Titlebar Project Switcher

    @ViewBuilder
    private var titleProjectMenu: some View {
        if !workspace.recentProjects.isEmpty {
            Section("Recent Projects") {
                ForEach(workspace.recentProjects, id: \.path) { url in
                    Button {
                        Task { await workspace.openInteractive(url) }
                    } label: {
                        Label(
                            url.lastPathComponent,
                            systemImage: url.path == workspace.project?.path ? "checkmark" : "folder"
                        )
                    }
                }
            }
            Divider()
        }

        Button {
            workspace.chooseProject()
        } label: {
            Label("Open Another Project…", systemImage: "folder.badge.plus")
        }

        if workspace.project != nil {
            Button {
                workspace.revealProjectInFinder()
            } label: {
                Label("Reveal in Finder", systemImage: "arrow.up.forward.app")
            }
        }
    }

    // MARK: - Minimal Whisper-Quiet Toolbar (Only 2 Utility Controls + Minimized Search)

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible)
        }

        ToolbarItemGroup(placement: .automatic) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    workspace.showCommandPalette.toggle()
                }
            } label: {
                Label("Command Palette", systemImage: "command")
            }
            .help("Command Palette (⌘K)")

            Button {
                Task { await workspace.refresh() }
            } label: {
                if workspace.busy || workspace.hydratingDetails {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .disabled(workspace.project == nil || workspace.busy)
            .help("Refresh Workspace (⌘R)")
        }
    }

    // MARK: - Main Workspace Stage

    private var mainStage: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let status = workspace.status {
                    ZStack(alignment: .top) {
                        OutBuildAmbientHorizon()

                        VStack(spacing: 0) {
                            if let error = workspace.error {
                                errorStrip(error)
                            }
                            activeView(status)
                        }
                    }
                } else if workspace.project != nil {
                    ZStack {
                        OutBuildAmbientHorizon()
                        if let error = workspace.error {
                            VStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.title2)
                                    .foregroundStyle(OutBuildTheme.halted)
                                Text(error)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 420)
                                Button("Retry") { Task { await workspace.refresh() } }
                                    .outbuildGlassButton(prominent: true)
                            }
                            .padding(32)
                        } else {
                            ProgressView("Loading workspace…")
                                .controlSize(.regular)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    WelcomeView(workspace: workspace)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let notice = workspace.notice {
                HStack(spacing: 9) {
                    Image(systemName: "checkmark.seal.fill")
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
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .outbuildGlassCapsule(interactive: false)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: workspace.notice)
    }

    private func errorStrip(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OutBuildTheme.halted)
            Text(message)
                .font(.system(size: 12.5))
                .lineLimit(2)
            Spacer()
            Button("Retry") { Task { await workspace.refresh() } }
                .controlSize(.small)
            Button { workspace.dismissError() } label: {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(OutBuildTheme.halted.opacity(0.12))
    }

    @ViewBuilder
    private func activeView(_ status: ProjectStatus) -> some View {
        switch workspace.section {
        case .inbox:
            InboxView(workspace: workspace)
        case .work:
            WorkView(workspace: workspace)
        case .documents:
            DocumentsView(workspace: workspace)
        case .team:
            TeamView(workspace: workspace)
        case .approvals:
            ApprovalsView(workspace: workspace)
        case .timeline:
            HistoryView(workspace: workspace, status: status)
        }
    }
}
