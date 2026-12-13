import AppKit
import SwiftUI

/// Global Home keeps project selection separate from the active project's requests.
struct ProjectsHubView: View {
    enum AttentionFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case reviews = "Reviews"
        case approvals = "Approvals"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var attentionFilter: AttentionFilter = .all
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredProject: String?
    @State private var showIdentity = false
    @State private var pendingRemoval: DiscoveredProject?

    private var activeProjects: [DiscoveredProject] {
        workspace.knownProjects.filter(\.existsOnDisk)
    }

    private var missingProjects: [DiscoveredProject] {
        workspace.knownProjects.filter { !$0.existsOnDisk }
    }

    private var pendingApprovals: [DetailedApproval] {
        workspace.project != nil ? workspace.pendingApprovals : []
    }

    private var attentionReviews: [InboxEntry] {
        guard workspace.project != nil else { return [] }
        return workspace.allInboxEntries.filter { entry in
            guard entry.needsAttention else { return false }
            if case .approval = entry.target { return false }
            return true
        }
    }

    private var quickCLICommands: [CatalogCommand] {
        let targets = ["outbuild status", "outbuild verify", "outbuild doctor"]
        let resolved = targets.compactMap { path in
            workspace.cliCatalog.first(where: { $0.path == path })
        }
        return resolved.isEmpty ? Array(workspace.cliCatalog.prefix(3)) : resolved
    }

    private var cliSummaryLine: String {
        let line = workspace.cliVersionString
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.lowercased().hasPrefix("version") }
        let ver = line.map { String($0.dropFirst("version".count)).trimmingCharacters(in: .whitespaces) } ?? ""
        let versionPart = ver.isEmpty ? "OutBuild CLI" : ver
        let count = workspace.cliCatalog.count
        return count > 0 ? "\(versionPart) · \(count) commands" : versionPart
    }

    var body: some View {
        GeometryReader { geo in
            let welcome = workspace.project == nil
            let inset = min(welcome ? 152 : 88, max(40, geo.size.height * (welcome ? 0.15 : 0.09)))
            VStack(spacing: 0) {
                header(welcome: welcome)
                    .padding(.top, inset)
                    .padding(.bottom, welcome ? 34 : 26)

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let error = workspace.error { errorStrip(error) }
                        workspacesZone
                        if workspace.project != nil {
                            Divider()
                            needsYouZone
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .outbuildScrollEdge([.top, .bottom])
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    utilities
                        .padding(.vertical, 18)
                }
            }
            .frame(maxWidth: 880)
            .padding(.horizontal, 52)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background {
            ZStack {
                RailGlassSurface()
                if !reduceTransparency && contrast != .increased {
                    RadialGradient(colors: [OutBuildTheme.signal.opacity(0.15), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: 580)
                    RadialGradient(colors: [OutBuildTheme.auroraIndigo.opacity(0.12), .clear],
                                   center: .bottomTrailing, startRadius: 0, endRadius: 620)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .task {
            await workspace.loadGlobalSystemInfo()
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

    // MARK: - Global navigation

    private func header(welcome: Bool) -> some View {
        let layout = welcome ? AnyLayout(VStackLayout(spacing: 22)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            HStack(spacing: 14) {
                BrandSlot.home
                    .scaleEffect(welcome ? 1.23 : 1)
                    .padding(welcome ? 5 : 0)
                Text("OutBuild")
                    .font(.system(size: welcome ? 39 : 32, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            if !welcome { Spacer() }
            Button {
                workspace.openGlobalSearch(.all)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    Text("Search projects and commands")
                    Spacer(minLength: 12)
                    Text("⌘K").font(.callout.monospaced())
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .frame(width: welcome ? 420 : 300, height: welcome ? 34 : 28)
                .contentShape(Capsule())
            }
            .outbuildGlassButton()
            .tint(nil)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .help("Search OutBuild and CLI commands (⌘K)")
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
                OutBuildGlassContainer(spacing: 8) {
                    HStack(spacing: 10) {
                        Button("Open Folder…", systemImage: "folder") {
                            workspace.chooseProject()
                        }
                        .outbuildGlassButton()
                        .tint(nil)
                        .help("Open an existing project (⌘O)")
                        Button("New Project", systemImage: "plus") {
                            workspace.activeSheet = .initProject
                        }
                        .outbuildGlassButton()
                        .tint(Color(red: 0.02, green: 0.36, blue: 0.64))
                        .help("Initialize a project (⌘⇧N)")
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                }
            }
            .padding(.bottom, 6)
            Divider()

            if workspace.knownProjects.isEmpty && !workspace.loadingProjects {
                ContentUnavailableView("No projects yet", systemImage: "folder.badge.plus",
                    description: Text("Open an OutBuild folder or create your first project."))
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
                return probe.isOffline ? "Offline" : (item.runtimeModeLabel ?? (probe.verified ? "Verified" : "Unverified"))
            }
            return item.hasOutBuildConfig ? (item.runtimeModeLabel ?? "Project") : "Uninitialized"
        }()

        return HStack(spacing: 14) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 20, height: 38)
                .help("Drag to reorder projects")
                .accessibilityHidden(true)
            Button {
                openProject(item, isCurrent: isCurrent)
            } label: {
                HStack(spacing: 12) {
                    ProjectMonogramTile(monogram: item.monogram, selected: isCurrent, hovered: hovered, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(item.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(modeText)
                                .font(.caption)
                                .foregroundStyle(probe?.isOffline == true ? OutBuildTheme.halted : .secondary)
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

                    if let probe {
                        Text("\(probe.eventCount) events")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(item.profiles.count) \(item.profiles.count == 1 ? "profile" : "profiles")")
                            .font(.callout)
                            .foregroundStyle(.secondary)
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
                Button("Open Project") { openProject(item, isCurrent: isCurrent) }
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
                if let pid = item.projectID {
                    Button("Copy Project ID") {
                        workspace.copyToClipboard(pid, label: "project ID")
                    }
                }
                Divider()
                if item.isRegistered && item.projectID != nil {
                    Button("Remove from OutBuild…", role: .destructive) { pendingRemoval = item }
                } else {
                    Button("Remove from Recent", role: .destructive) {
                        workspace.removeRecentProject(item.url)
                    }
                }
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
                Button("Copy Expected Path") {
                    workspace.copyToClipboard(item.url.path, label: "project path")
                }
                Divider()
                if item.isRegistered && item.projectID != nil {
                    Button("Remove from OutBuild…", role: .destructive) { pendingRemoval = item }
                } else {
                    Button("Remove from Recent", role: .destructive) {
                        workspace.removeRecentProject(item.url)
                    }
                }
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

    // MARK: - Needs You Zone

    private var needsYouZone: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Needs Attention").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let project = workspace.project {
                        Text(project.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                Button {
                    workspace.showProjectsHub = false
                } label: {
                    Label("Resume", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.link)
                .help("Return to the open workspace")
                if !pendingApprovals.isEmpty || !attentionReviews.isEmpty {
                    QuietFilterTabs(
                        options: AttentionFilter.allCases,
                        selection: $attentionFilter,
                        label: \.rawValue,
                        count: { opt in
                            switch opt {
                            case .all: return pendingApprovals.count + attentionReviews.count
                            case .reviews: return attentionReviews.count
                            case .approvals: return pendingApprovals.count
                            }
                        }
                    )
                }
            }

            if workspace.status == nil || workspace.hydratingDetails {
                if workspace.busy || workspace.hydratingDetails {
                    ProgressView("Loading requests…")
                } else {
                    Button("Retry loading requests") { Task { await workspace.refresh() } }
                }
            } else if pendingApprovals.isEmpty && attentionReviews.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(OutBuildTheme.verified)
                    Text("All caught up in \(workspace.project?.lastPathComponent ?? "this workspace").")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                let projectName = workspace.project?.lastPathComponent ?? "Workspace"
                let visibleApprovals = attentionFilter == .reviews ? [] : pendingApprovals
                let visibleReviews = attentionFilter == .approvals ? [] : attentionReviews

                if visibleReviews.isEmpty && visibleApprovals.isEmpty {
                    Text(attentionFilter == .approvals ? "No pending approvals." : "No pending reviews.")
                        .foregroundStyle(.secondary)
                }

                ForEach(Array(visibleApprovals.enumerated()), id: \.element.id) { index, ap in
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(ap.tier == "HUMAN" ? OutBuildTheme.caution : OutBuildTheme.signal)
                            .frame(width: 3)
                            .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(ap.action)
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(projectName) · \(ap.tier)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            HStack(alignment: .center, spacing: 14) {
                                Text(ap.reason ?? "Requested by \(ap.requester ?? "agent")")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                Spacer()
                                Button("Review…") { workspace.jump(to: .approval(ap.id)) }
                                    .buttonStyle(.bordered)
                                    .help("Inspect scope and requester before deciding")
                            }
                        }
                    }

                    if index + 1 < visibleApprovals.count || !visibleReviews.isEmpty {
                        Divider().overlay(OutBuildTheme.hairline)
                    }
                }

                ForEach(Array(visibleReviews.prefix(6).enumerated()), id: \.element.id) { index, entry in
                    Button {
                        workspace.jump(to: .inbox(entry.id))
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            ProviderMark(actor: entry.sender, size: 22)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(entry.title)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("· \(projectName) · \(entry.sender)")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Text(entry.preview)
                                    .font(.system(size: 14.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index + 1 < min(visibleReviews.count, 6) {
                        Divider().overlay(OutBuildTheme.hairline)
                    }
                }
                if visibleReviews.count > 6 {
                    Button("View all requests in Inbox") {
                        workspace.jump(to: .section(.inbox))
                        workspace.searchQuery = ""
                        workspace.inboxFilter = .attention
                    }.buttonStyle(.link)
                }
            }
        }
    }

    // MARK: - Utility bar

    private var utilities: some View {
        HStack(spacing: 4) {
            if let project = workspace.project {
                Button {
                    showIdentity.toggle()
                } label: {
                    Label(workspace.isReadOnly ? "Read-Only" : workspace.currentActor,
                          systemImage: workspace.isReadOnly ? "eye" : "person.crop.circle")
                        .lineLimit(1)
                        .frame(minHeight: 34)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: 180)
                        .fixedSize(horizontal: true, vertical: false)
                        .contentShape(Rectangle())
                }
                .help("Signing identity for \(project.lastPathComponent)")
                .popover(isPresented: $showIdentity) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(project.lastPathComponent).font(.headline)
                        Text(identitySubtitle).foregroundStyle(.secondary)
                        Picker("Signing identity", selection: Binding(
                            get: { workspace.selectedProfile?.id ?? "" },
                            set: { id in Task { await workspace.selectProfile(id) } }
                        )) {
                            Text("Read-Only").tag("")
                            ForEach(workspace.profiles) { profile in
                                Text("Sign as \(profile.actor) (\(profile.name))").tag(profile.id)
                            }
                        }
                        .labelsHidden()
                        .disabled(workspace.busy || workspace.profiles.isEmpty)
                    }
                    .padding(16)
                    .frame(width: 300)
                }
                Divider().frame(height: 16)
            }
            Menu {
                Text(cliSummaryLine)
                Divider()
                ForEach(quickCLICommands) { command in
                    Button(command.path) { workspace.selectedCLICommand = command }
                }
                Divider()
                Button("All Commands…") { workspace.openGlobalSearch(.cli) }
            } label: {
                Label("Commands", systemImage: "terminal")
                    .frame(height: 34)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 10)
            .help("Browse CLI commands (⌘⇧K)")
            Divider().frame(height: 16)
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

    private var identitySubtitle: String {
        if workspace.isReadOnly {
            return "Read-Only View"
        }
        if workspace.canMutate {
            return "Signing active · Keys ready"
        }
        return "Writes unavailable"
    }

    private func errorStrip(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(OutBuildTheme.halted)
            Text(message)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
            Spacer()
            Button { workspace.dismissError() } label: {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(OutBuildTheme.halted.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func openProject(_ item: DiscoveredProject, isCurrent: Bool) {
        if isCurrent {
            workspace.showProjectsHub = false
        } else {
            Task { await workspace.openInteractive(item.url) }
        }
    }
}
