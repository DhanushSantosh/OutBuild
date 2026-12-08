import AppKit
import SwiftUI

enum WorkspaceSection: String, CaseIterable, Identifiable, Hashable {
    case inbox = "Inbox"
    case work = "Work"
    case documents = "Documents"
    case team = "Team"
    case approvals = "Approvals"
    case timeline = "Timeline"

    var id: Self { self }

    var icon: String {
        switch self {
        case .inbox: return "tray"
        case .work: return "checklist"
        case .documents: return "doc.text"
        case .team: return "person.2"
        case .approvals: return "checkmark.shield"
        case .timeline: return "clock.arrow.circlepath"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .inbox: return "1"
        case .work: return "2"
        case .documents: return "3"
        case .team: return "4"
        case .approvals: return "5"
        case .timeline: return "6"
        }
    }
}

@MainActor
final class Workspace: ObservableObject {
    // MARK: - Core Contract Properties (Preserved 100% for NativeWorkspaceTests)

    @Published private(set) var project: URL?
    @Published private(set) var status: ProjectStatus?
    @Published private(set) var actions: [String: OpenAction] = [:]
    @Published private(set) var profiles: [LocalProfile] = []
    @Published private(set) var selectedProfile: LocalProfile?
    @Published private(set) var verification: Verification?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var error: String?

    // MARK: - Enriched Native UX State

    @Published private(set) var detailedTasks: [String: DetailedTask] = [:]
    @Published private(set) var inboxMessages: [String: InboxMessage] = [:]
    @Published private(set) var documents: [String: GovernedDocument] = [:]
    @Published private(set) var detailedAgents: [String: DetailedAgent] = [:]
    @Published private(set) var detailedApprovals: [String: DetailedApproval] = [:]
    @Published private(set) var historyEntries: [HistoryEntry] = []
    @Published private(set) var hydratingDetails = false
    @Published private(set) var lastRefreshedAt: Date?
    @Published private(set) var lastReceipt: Receipt?
    @Published private(set) var recentProjects: [URL] = []

    // MARK: - Navigation & Selection State

    @Published var section: WorkspaceSection = .inbox
    @Published var searchQuery = ""
    @Published var showCommandPalette = false
    @Published var selectedInboxID: String?
    @Published var selectedTaskID: String?
    @Published var selectedDocumentID: String?
    @Published var selectedAgentID: String?
    @Published var selectedApprovalID: String?
    @Published var selectedHistoryID: String?

    private static let recentProjectsKey = "dev.outbuild.desktop.recentProjects"
    private static let rememberedProfilesKey = "dev.outbuild.desktop.rememberedProfiles"
    private var hydrationGeneration = 0

    init() {
        loadRecentProjects()
    }

    private var client: OutBuildClient? {
        project.map {
            OutBuildClient(executable: OutBuildClient.installedCLI, project: $0, profile: selectedProfile)
        }
    }

    var canAcknowledge: Bool {
        !busy && status?.integrity.verified == true && status?.integrity.connectivity == "LOCAL"
            && selectedProfile?.actor == status?.acting_as.actor && selectedProfile != nil
    }

    var isReadOnly: Bool {
        selectedProfile == nil
    }

    var currentActor: String {
        selectedProfile?.actor ?? status?.acting_as.actor ?? "OutBuild"
    }

    /// Best local profile to suggest for 1-click unlock when currently in Read-Only mode.
    var preferredLocalProfile: LocalProfile? {
        if let selected = selectedProfile { return selected }
        if let project, let savedID = rememberedProfileID(for: project),
           let saved = profiles.first(where: { $0.id == savedID }) {
            return saved
        }
        if let human = profiles.first(where: { detailedAgents[$0.actor]?.isHuman == true }) {
            return human
        }
        if let activeActor = status?.acting_as.actor,
           let activeMatch = profiles.first(where: { $0.actor == activeActor }) {
            return activeMatch
        }
        return profiles.first
    }

    // MARK: - Rich Sorted Projections

    var pendingActionCount: Int {
        actions.values.filter { $0.status == "PENDING" }.count
    }

    var pendingApprovals: [DetailedApproval] {
        allApprovals.filter { $0.status == "PENDING" }
    }

    var totalAttentionCount: Int {
        pendingActionCount + pendingApprovals.count
    }

    var allInboxEntries: [InboxEntry] {
        var entries: [InboxEntry] = []
        var seenMessageIDs = Set<String>()

        // 1. Pending approvals surface at top of Inbox attention queue
        for approval in pendingApprovals {
            entries.append(InboxEntry(
                id: "approval:\(approval.id)",
                target: .approval(id: approval.id),
                badge: "\(approval.tier) GATE",
                title: approval.action,
                sender: approval.requester ?? "agent",
                preview: approval.reason ?? "Requires your explicit sign-off.",
                status: approval.status,
                needsAttention: true,
                date: approval.createdDate,
                taskID: nil
            ))
        }

        // 2. Recipient-scoped Open ACTIONs from workspace snapshot (enriched with full inbox body if loaded)
        for (id, action) in actions {
            seenMessageIDs.insert(id)
            let full = inboxMessages[id]
            entries.append(InboxEntry(
                id: "action:\(id)",
                target: .action(id: id),
                badge: "ACTION",
                title: action.subject,
                sender: action.from,
                preview: full?.cleanBody.isEmpty == false ? full!.cleanBody : "Open action addressed to \(currentActor).",
                status: action.status,
                needsAttention: action.status == "PENDING",
                date: full?.createdDate,
                taskID: full?.task_id
            ))
        }

        // 3. Remaining inbox messages (FYI, DECISION, CONTRACT, BLOCKER, historical)
        for message in inboxMessages.values where !seenMessageIDs.contains(message.id) {
            let myStatus = message.recipientStatus(for: currentActor)
            let pending = message.kind == "ACTION" && myStatus == "PENDING"
            entries.append(InboxEntry(
                id: "msg:\(message.id)",
                target: .message(id: message.id),
                badge: message.kind,
                title: message.subject,
                sender: message.from,
                preview: message.cleanBody.isEmpty ? "No body attached." : message.cleanBody,
                status: myStatus,
                needsAttention: pending,
                date: message.createdDate,
                taskID: message.task_id
            ))
        }

        return entries.sorted { lhs, rhs in
            if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention }
            switch (lhs.date, rhs.date) {
            case let (l?, r?) where l != r: return l > r
            default: return lhs.id < rhs.id
            }
        }
    }

    var allTasks: [DetailedTask] {
        if !detailedTasks.isEmpty {
            return detailedTasks.values
                .filter { !$0.isArchived }
                .sorted(by: compareTasks)
        }
        guard let status else { return [] }
        return status.tasks.values
            .filter { !$0.archived }
            .map {
                DetailedTask(
                    id: $0.id, title: $0.title, summary: nil, status: $0.status,
                    owner: $0.owner, repository: nil, branch: nil, worktree: nil,
                    resources: nil, external_ref: nil, risk: nil, lease_until: nil,
                    stale_until: nil, created_at: nil, updated_at: nil,
                    created_sequence: nil, updated_sequence: nil, archived: $0.archived
                )
            }
            .sorted(by: compareTasks)
    }

    var allDocuments: [GovernedDocument] {
        documents.values.sorted { lhs, rhs in
            let ls = lhs.updated_sequence ?? lhs.created_sequence ?? 0
            let rs = rhs.updated_sequence ?? rhs.created_sequence ?? 0
            if ls != rs { return ls > rs }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    var allAgents: [DetailedAgent] {
        if !detailedAgents.isEmpty {
            return detailedAgents.values.sorted(by: compareAgents)
        }
        guard let status else { return [] }
        return status.agents.map {
            DetailedAgent(
                id: $0.key, display_name: $0.value.display_name, status: $0.value.status,
                role: nil, principal_type: nil, key_fingerprint: nil,
                elevated_key_fingerprint: nil, scopes: nil, capabilities: nil,
                created_at: nil, updated_at: nil
            )
        }.sorted(by: compareAgents)
    }

    var allApprovals: [DetailedApproval] {
        if !detailedApprovals.isEmpty {
            return detailedApprovals.values.sorted(by: compareApprovals)
        }
        guard let status else { return [] }
        return status.approvals.values.map {
            DetailedApproval(
                id: $0.id, tier: $0.tier, action: $0.action, reason: nil, status: $0.status,
                requester: nil, approver: nil, affected: nil, expires_at: nil,
                created_at: nil, updated_at: nil, created_sequence: nil, updated_sequence: nil
            )
        }.sorted(by: compareApprovals)
    }

    var commandPaletteItems: [CommandPaletteItem] {
        var items: [CommandPaletteItem] = []

        // Core commands
        items.append(CommandPaletteItem(id: "cmd:open", category: "Commands", title: "Open OutBuild Project…", subtitle: "Browse for a local repository", icon: "folder", shortcut: "⌘O", destination: .openProject))
        if project != nil {
            items.append(CommandPaletteItem(id: "cmd:refresh", category: "Commands", title: "Refresh Workspace", subtitle: "Re-read authority snapshot & timelines", icon: "arrow.clockwise", shortcut: "⌘R", destination: .refresh))
            items.append(CommandPaletteItem(id: "cmd:verify", category: "Commands", title: "Verify Signed Event Chain", subtitle: "Cryptographically check all signed events", icon: "checkmark.shield", shortcut: "⇧⌘V", destination: .verifyHistory))
            items.append(CommandPaletteItem(id: "cmd:finder", category: "Commands", title: "Reveal Project in Finder", subtitle: project?.path ?? "", icon: "folder.badge.gearshape", shortcut: "⇧⌘R", destination: .revealInFinder))
        }

        // Profiles
        if project != nil {
            items.append(CommandPaletteItem(
                id: "profile:readonly",
                category: "Identity",
                title: "Switch to Read-Only Mode",
                subtitle: isReadOnly ? "Currently active" : "Detach local signing profile",
                icon: "eye",
                shortcut: nil,
                destination: .profile("")
            ))
            for profile in profiles {
                items.append(CommandPaletteItem(
                    id: "profile:\(profile.id)",
                    category: "Identity",
                    title: "Act as \(profile.actor)",
                    subtitle: selectedProfile?.id == profile.id ? "Active signing profile" : "Enable signed writes with \(profile.actor)",
                    icon: "key.fill",
                    shortcut: nil,
                    destination: .profile(profile.id)
                ))
            }
        }

        // Sections
        for sec in WorkspaceSection.allCases {
            items.append(CommandPaletteItem(id: "sec:\(sec.rawValue)", category: "Navigate", title: sec.rawValue, subtitle: "Jump to \(sec.rawValue)", icon: sec.icon, shortcut: "⌘\(sec.shortcutKey.character)", destination: .section(sec)))
        }

        // Inbox & Actions
        for entry in allInboxEntries.prefix(20) {
            items.append(CommandPaletteItem(id: "in:\(entry.id)", category: "Inbox", title: entry.title, subtitle: "\(entry.badge) · from \(entry.sender)", icon: entry.needsAttention ? "bell.badge.fill" : "envelope", shortcut: nil, destination: .inbox(entry.id)))
        }

        // Tasks
        for task in allTasks.prefix(30) {
            items.append(CommandPaletteItem(id: "task:\(task.id)", category: "Work", title: task.title, subtitle: "\(task.status) · \(task.owner ?? "Unassigned")", icon: "checklist", shortcut: nil, destination: .task(task.id)))
        }

        // Documents
        for doc in allDocuments.prefix(25) {
            items.append(CommandPaletteItem(id: "doc:\(doc.id)", category: "Documents", title: doc.title, subtitle: "v\(doc.version ?? 1) · \(doc.id)", icon: "doc.text", shortcut: nil, destination: .document(doc.id)))
        }

        // Team
        for agent in allAgents {
            items.append(CommandPaletteItem(id: "agent:\(agent.id)", category: "Team", title: agent.display_name, subtitle: "\(agent.roleLabel) · \(agent.status)", icon: agent.isHuman ? "person.crop.circle" : "cpu", shortcut: nil, destination: .agent(agent.id)))
        }

        // Appearance
        for mode in OutBuildTheme.AppearancePreference.allCases {
            items.append(CommandPaletteItem(id: "theme:\(mode.rawValue)", category: "Appearance", title: "Theme: \(mode.label)", subtitle: "Switch macOS appearance", icon: "circle.lefthalf.filled", shortcut: nil, destination: .setAppearance(mode)))
        }

        return items
    }

    // MARK: - Project & Profile Lifecycle

    func chooseProject() {
        let dialog = NSOpenPanel()
        dialog.title = "Open an OutBuild Project"
        dialog.prompt = "Open"
        dialog.message = "Select a directory initialized with OutBuild."
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.allowsMultipleSelection = false
        guard dialog.runModal() == .OK, let selection = dialog.url else { return }
        Task { await openInteractive(selection) }
    }

    /// Strict programmatic entry point (keeps selectedProfile == nil per NativeWorkspaceTests).
    func open(_ selection: URL) async {
        guard !busy else { return }
        let standardized = selection.standardizedFileURL.resolvingSymlinksInPath()
        resetProjectState(for: standardized)
        recordRecentProject(standardized)
        await refresh()
    }

    /// User-friendly interactive UI entry point: opens project and auto-selects your remembered or human profile.
    func openInteractive(_ selection: URL) async {
        await open(selection)
        guard error == nil, selectedProfile == nil, let preferred = preferredLocalProfile else { return }
        await selectProfile(preferred.id)
    }

    func selectProfile(_ id: String) async {
        guard !busy else { return }
        selectedProfile = profiles.first { $0.id == id }
        if let project {
            rememberProfileID(selectedProfile?.id, for: project)
        }
        status = nil
        actions = [:]
        verification = nil
        notice = nil
        await refresh()
    }

    func refresh() async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            async let view = client.workspace()
            async let known: Profiles = client.request(["profile", "list"])
            let ((stateValue, openActions), knownValue) = try await (view, known)
            status = stateValue
            actions = openActions
            lastRefreshedAt = Date()
            profiles = knownValue.profiles.values.filter {
                URL(fileURLWithPath: $0.project_root).standardizedFileURL.resolvingSymlinksInPath().path
                    == client.project.path
            }.sorted { $0.actor < $1.actor }
            hydrateRichDetails(using: client)
        } catch {
            self.error = error.localizedDescription
            status = nil
            actions = [:]
        }
    }

    private func hydrateRichDetails(using activeClient: OutBuildClient) {
        hydrationGeneration += 1
        let generation = hydrationGeneration
        let targetPath = activeClient.project.path
        let targetProfileID = activeClient.profile?.id
        hydratingDetails = true
        Task {
            let bundle = await activeClient.fetchRichBundle()
            guard self.hydrationGeneration == generation,
                  self.project?.path == targetPath,
                  self.selectedProfile?.id == targetProfileID else {
                return
            }
            self.detailedTasks = bundle.tasks
            self.inboxMessages = bundle.inboxMessages
            self.documents = bundle.documents
            self.detailedAgents = bundle.agents
            self.detailedApprovals = bundle.approvals
            self.historyEntries = bundle.history
            self.hydratingDetails = false
            self.ensureInitialSelections()
        }
    }

    private func ensureInitialSelections() {
        if selectedInboxID == nil { selectedInboxID = allInboxEntries.first?.id }
        if selectedTaskID == nil { selectedTaskID = allTasks.first?.id }
        if selectedDocumentID == nil {
            selectedDocumentID = allDocuments.first(where: { $0.id == "project-context" })?.id ?? allDocuments.first?.id
        }
        if selectedAgentID == nil { selectedAgentID = allAgents.first?.id }
        if selectedApprovalID == nil { selectedApprovalID = allApprovals.first?.id }
        if selectedHistoryID == nil { selectedHistoryID = historyEntries.first?.id }
    }

    func verify() async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        verification = nil
        defer { busy = false }
        do {
            verification = try await client.request(["verify"])
            if let v = verification, v.verified {
                notice = "Verified \(v.events) signed events · head \(String(v.head.prefix(12)))"
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func acknowledge(_ id: String) async {
        guard canAcknowledge, actions[id]?.status == "PENDING", let client else { return }
        busy = true
        error = nil
        notice = nil
        do {
            let receipt: Receipt = try await client.request(["message", "ack", "--id", id])
            lastReceipt = receipt
            notice = "Signed by \(receipt.actor) · event #\(receipt.sequence)"
            busy = false
            await refresh()
        } catch {
            self.error = error.localizedDescription
            busy = false
        }
    }

    /// 1-click user-friendly flow: activates the chosen profile if currently Read-Only, then signs & acknowledges.
    func acknowledgeAs(actionID: String, profileID: String) async {
        if selectedProfile?.id != profileID {
            await selectProfile(profileID)
        }
        await acknowledge(actionID)
    }

    func jump(to destination: CommandDestination) {
        switch destination {
        case .section(let sec):
            section = sec
        case .inbox(let id):
            section = .inbox
            selectedInboxID = id
        case .task(let id):
            section = .work
            selectedTaskID = id
        case .document(let id):
            section = .documents
            selectedDocumentID = id
        case .agent(let id):
            section = .team
            selectedAgentID = id
        case .approval(let id):
            section = .approvals
            selectedApprovalID = id
        case .profile(let id):
            Task { await selectProfile(id) }
        case .openProject:
            chooseProject()
        case .revealInFinder:
            revealProjectInFinder()
        case .refresh:
            Task { await refresh() }
        case .verifyHistory:
            section = .timeline
            Task { await verify() }
        case .setAppearance(let pref):
            UserDefaults.standard.set(pref.rawValue, forKey: "dev.outbuild.desktop.appearance")
        }
    }

    // MARK: - Helpers

    func revealProjectInFinder() {
        guard let project else { return }
        NSWorkspace.shared.activateFileViewerSelecting([project])
    }

    func revealPathInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func copyToClipboard(_ value: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        notice = "Copied \(label)"
    }

    func dismissNotice() { notice = nil }
    func dismissError() { error = nil }

    func clearRecentProjects() {
        recentProjects = []
        UserDefaults.standard.removeObject(forKey: Self.recentProjectsKey)
    }

    private func resetProjectState(for url: URL) {
        project = url
        status = nil
        actions = [:]
        profiles = []
        selectedProfile = nil
        verification = nil
        notice = nil
        lastReceipt = nil
        detailedTasks = [:]
        inboxMessages = [:]
        documents = [:]
        detailedAgents = [:]
        detailedApprovals = [:]
        historyEntries = []
        selectedInboxID = nil
        selectedTaskID = nil
        selectedDocumentID = nil
        selectedAgentID = nil
        selectedApprovalID = nil
        selectedHistoryID = nil
    }

    private func loadRecentProjects() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.recentProjectsKey) ?? []
        recentProjects = saved
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func recordRecentProject(_ url: URL) {
        var updated = recentProjects.filter { $0.path != url.path }
        updated.insert(url, at: 0)
        if updated.count > 8 { updated = Array(updated.prefix(8)) }
        recentProjects = updated
        UserDefaults.standard.set(updated.map(\.path), forKey: Self.recentProjectsKey)
    }

    private func rememberedProfileID(for url: URL) -> String? {
        let dict = UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String]
        return dict?[url.path]
    }

    private func rememberProfileID(_ id: String?, for url: URL) {
        var dict = (UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String]) ?? [:]
        if let id, !id.isEmpty {
            dict[url.path] = id
        } else {
            dict.removeValue(forKey: url.path)
        }
        UserDefaults.standard.set(dict, forKey: Self.rememberedProfilesKey)
    }

    private func compareTasks(_ lhs: DetailedTask, _ rhs: DetailedTask) -> Bool {
        let lp = taskRank(lhs.status)
        let rp = taskRank(rhs.status)
        if lp != rp { return lp < rp }
        let lSeq = lhs.updated_sequence ?? lhs.created_sequence ?? 0
        let rSeq = rhs.updated_sequence ?? rhs.created_sequence ?? 0
        if lSeq != rSeq { return lSeq > rSeq }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }

    private func taskRank(_ status: String) -> Int {
        switch status.uppercased() {
        case "IN_PROGRESS": return 0
        case "REVIEW": return 1
        case "BLOCKED": return 2
        case "OFFERED": return 3
        case "OPEN": return 4
        case "COMPLETED": return 5
        default: return 6
        }
    }

    private func compareAgents(_ lhs: DetailedAgent, _ rhs: DetailedAgent) -> Bool {
        if lhs.isHuman != rhs.isHuman { return lhs.isHuman }
        if lhs.status != rhs.status { return lhs.status == "ACTIVE" }
        return lhs.display_name.localizedCaseInsensitiveCompare(rhs.display_name) == .orderedAscending
    }

    private func compareApprovals(_ lhs: DetailedApproval, _ rhs: DetailedApproval) -> Bool {
        if lhs.status != rhs.status { return lhs.status == "PENDING" }
        let lSeq = lhs.updated_sequence ?? lhs.created_sequence ?? 0
        let rSeq = rhs.updated_sequence ?? rhs.created_sequence ?? 0
        if lSeq != rSeq { return lSeq > rSeq }
        return lhs.id < rhs.id
    }
}
