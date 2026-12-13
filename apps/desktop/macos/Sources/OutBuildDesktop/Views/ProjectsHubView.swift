import AppKit
import SwiftUI

/// Toolbarless Global Command Center (`⌘0`):
/// Workspaces grid, missing-folder recovery strips, cross-project attention & approvals,
/// signing identity status, and live Core CLI catalog access.
struct ProjectsHubView: View {
    enum AttentionFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case reviews = "Reviews"
        case approvals = "Approvals"
        var id: String { rawValue }
    }

    @ObservedObject var workspace: Workspace
    @State private var attentionFilter: AttentionFilter = .all
    @State private var pendingRemoval: DiscoveredProject?
    @State private var rejectingApproval: DetailedApproval?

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

    private var signingModeSelection: Binding<Bool> {
        Binding(
            get: { !workspace.isReadOnly },
            set: { wantsSigning in
                if wantsSigning {
                    if let target = workspace.preferredLocalProfile {
                        Task { await workspace.selectProfile(target.id) }
                    }
                } else {
                    Task { await workspace.selectProfile("") }
                }
            }
        )
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 860
            let splitLayout = wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 36))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 28))

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let error = workspace.error {
                        errorStrip(error)
                    }

                    Group {
                        if wide {
                            HStack(alignment: .center, spacing: 16) {
                                headerBrand
                                Spacer()
                                headerControls
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 14) {
                                headerBrand
                                headerControls
                            }
                        }
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    workspacesZone

                    Divider().overlay(OutBuildTheme.hairline)

                    splitLayout {
                        needsYouZone
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if wide {
                            Rectangle()
                                .fill(OutBuildTheme.hairline)
                                .frame(width: 1)
                                .frame(minHeight: 260)
                        }

                        identityAndCLIColumn
                            .frame(width: wide ? 280 : nil, alignment: .leading)
                            .frame(maxWidth: wide ? 280 : .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: 1040, alignment: .leading)
                .padding(.horizontal, 44)
                .padding(.top, 36)
                .padding(.bottom, 44)
                .frame(maxWidth: .infinity)
            }
            .outbuildScrollEdge(.top)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background { OutBuildTheme.editorialCanvas.ignoresSafeArea(.container, edges: .top) }
        .task {
            await workspace.loadGlobalSystemInfo()
            if workspace.knownProjects.isEmpty {
                await workspace.refreshKnownProjects()
            }
        }
        .alert(
            "Reject approval?",
            isPresented: Binding(
                get: { rejectingApproval != nil },
                set: { if !$0 { rejectingApproval = nil } }
            ),
            presenting: rejectingApproval
        ) { request in
            Button("Reject", role: .destructive) {
                Task { _ = await workspace.rejectApproval(id: request.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("\(request.action) · \(request.id)")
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

    // MARK: - Header

    private var headerBrand: some View {
        HStack(spacing: 14) {
            OutwardFrameMark(size: 40, showTile: true)
            VStack(alignment: .leading, spacing: 3) {
                Text("OutBuild")
                    .font(.system(size: 30, weight: .bold))
                Text(summarySubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var headerControls: some View {
        HStack(spacing: 10) {
            Button {
                workspace.openGlobalSearch(.all)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text("Search or CLI…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 10)
                    Text("⌘K")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(width: 224)
                .background(Color.primary.opacity(0.045), in: Capsule())
                .overlay(Capsule().strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Search OutBuild & CLI Catalog (⌘K)")

            Button {
                Task { await workspace.refreshKnownProjects() }
            } label: {
                if workspace.loadingProjects {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 28, height: 28)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.045), in: Circle())
            .overlay(Circle().strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75))
            .help("Refresh Projects (⌘R)")
            .accessibilityLabel("Refresh Projects")

            Menu {
                Button("Initialize New Project…", systemImage: "folder.badge.plus") {
                    workspace.activeSheet = .initProject
                }
                Button("Open Existing Folder…", systemImage: "folder") {
                    workspace.chooseProject()
                }
            } label: {
                Label("New", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.button)
            .buttonStyle(.borderedProminent)
            .tint(OutBuildTheme.signal)
            .fixedSize()
            .help("New Project (⌘⇧N) or Open Folder (⌘O)")
        }
    }

    private var summarySubtitle: String {
        let activePart = "\(activeProjects.count) \(activeProjects.count == 1 ? "workspace" : "workspaces")"
        let missingPart = missingProjects.isEmpty ? "" : " · \(missingProjects.count) missing"
        let modePart: String
        if workspace.project == nil {
            modePart = "Ready"
        } else if workspace.isReadOnly {
            modePart = "Read-Only View"
        } else {
            modePart = "Signing as \(workspace.currentActor)"
        }
        return "\(activePart)\(missingPart) · \(modePart)"
    }

    // MARK: - Workspaces Zone

    private var workspacesZone: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Workspaces")
                    .font(.title2.bold())
                Spacer()
                if let current = workspace.project {
                    Button {
                        workspace.showProjectsHub = false
                    } label: {
                        Label("Back to \(current.lastPathComponent)", systemImage: "arrow.uturn.backward")
                            .font(.callout)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }

            if workspace.knownProjects.isEmpty && !workspace.loadingProjects {
                HStack(spacing: 16) {
                    OutwardFrameMark(size: 32, showTile: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No OutBuild workspaces yet")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Open an existing OutBuild folder (⌘O) or initialize a new project (⌘⇧N).")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Folder…") { workspace.chooseProject() }
                        .buttonStyle(.bordered)
                    Button("New Project…") { workspace.activeSheet = .initProject }
                        .buttonStyle(.borderedProminent)
                        .tint(OutBuildTheme.signal)
                }
                .padding(18)
                .background(Color.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(OutBuildTheme.hairline, lineWidth: 0.75)
                )
            } else {
                if !activeProjects.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
                        ForEach(activeProjects) { item in
                            activeWorkspaceCard(item)
                        }
                    }
                }

                if !missingProjects.isEmpty {
                    ForEach(missingProjects) { item in
                        missingWorkspaceStrip(item)
                    }
                }
            }
        }
    }

    private func activeWorkspaceCard(_ item: DiscoveredProject) -> some View {
        let isCurrent = item.id == workspace.project?.path
        let probe = workspace.projectProbes[item.id]
        let actors = Array(Set(item.profiles.map(\.actor))).sorted()
        let modeText: String = {
            if let probe {
                return probe.isOffline ? "Offline" : (item.runtimeModeLabel ?? (probe.verified ? "Verified" : "Unverified"))
            }
            return item.hasOutBuildConfig ? (item.runtimeModeLabel ?? "Project") : "Uninitialized"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    openProject(item, isCurrent: isCurrent)
                } label: {
                    HStack(spacing: 12) {
                        ProjectMonogramTile(monogram: item.monogram, selected: isCurrent, hovered: false, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(item.name)
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(modeText)
                                    .font(.caption)
                                    .foregroundStyle(probe?.isOffline == true ? OutBuildTheme.halted : .secondary)
                                    .lineLimit(1)
                            }
                            Text(item.compactPath)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button("Open Project") { openProject(item, isCurrent: isCurrent) }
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
                .fixedSize()
            }

            Button {
                openProject(item, isCurrent: isCurrent)
            } label: {
                HStack(spacing: 10) {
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

                    Spacer()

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
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Color.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isCurrent ? OutBuildTheme.signal.opacity(0.45) : OutBuildTheme.hairline, lineWidth: 0.75)
        )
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
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(OutBuildTheme.halted.opacity(0.075), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Needs You Zone

    private var needsYouZone: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                Text("Needs You")
                    .font(.title2.bold())
                Spacer()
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

            if workspace.project == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Open a workspace above to view live reviews and pending approvals.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let first = activeProjects.first {
                        Button("Open \(first.name)") {
                            openProject(first, isCurrent: false)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 6)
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
                                Button("Reject") { rejectingApproval = ap }
                                    .buttonStyle(.bordered)
                                    .disabled(!workspace.canMutate)
                                Button("Approve") {
                                    workspace.promptElevated(
                                        title: "Approve \(ap.action)",
                                        summary: ap.reason ?? "Approve \(ap.tier) governance request \(ap.id).",
                                        impact: "Authorizes \(ap.requester ?? "requester") to execute \(ap.action).",
                                        command: ["approval", "approve", "--id", ap.id]
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(OutBuildTheme.signal)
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
            }
        }
    }

    // MARK: - Identity & Core CLI Column

    private var identityAndCLIColumn: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: workspace.isReadOnly ? "eye.circle" : "person.crop.circle.badge.checkmark")
                        .font(.system(size: 24))
                        .foregroundStyle(workspace.canMutate ? OutBuildTheme.signal : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workspace.project == nil ? "Local Signer" : workspace.currentActor)
                            .font(.system(size: 16, weight: .semibold))
                        Text(identitySubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if workspace.project != nil {
                    Picker("Signing Mode", selection: signingModeSelection) {
                        Text("Signing").tag(true)
                        Text("Read-Only").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(workspace.busy || (workspace.isReadOnly && workspace.preferredLocalProfile == nil))

                    if workspace.profiles.count > 1 {
                        Menu {
                            ForEach(workspace.profiles) { prof in
                                Button {
                                    Task { await workspace.selectProfile(prof.id) }
                                } label: {
                                    if workspace.selectedProfile?.id == prof.id {
                                        Label("\(prof.actor) (\(prof.name))", systemImage: "checkmark")
                                    } else {
                                        Text("\(prof.actor) (\(prof.name))")
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Text("Switch local profile")
                                    .font(.caption)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .menuStyle(.borderlessButton)
                    }
                }
            }

            Divider().overlay(OutBuildTheme.hairline)

            VStack(alignment: .leading, spacing: 10) {
                Text("Core CLI")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(cliSummaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(quickCLICommands) { cmd in
                    Button {
                        workspace.selectedCLICommand = cmd
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Text(cmd.path)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("Inspect")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button("All \(workspace.cliCatalog.isEmpty ? "CLI" : "\(workspace.cliCatalog.count)") commands (⌘⇧K) →") {
                    workspace.openGlobalSearch(.cli)
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            }
        }
    }

    private var identitySubtitle: String {
        guard workspace.project != nil else {
            return "Open a workspace to sign actions"
        }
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
