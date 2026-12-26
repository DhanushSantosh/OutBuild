import AppKit
import SwiftUI

enum WorkspaceSection: String, CaseIterable, Identifiable, Hashable {
    case overview = "Overview"
    case inbox = "Inbox"
    case work = "Work"
    case documents = "Documents"
    case activity = "Activity"
    case agents = "Agents"
    case approvals = "Approvals"
    case project = "Project"

    var id: Self { self }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .inbox: return "tray"
        case .work: return "checklist"
        case .documents: return "doc.text"
        case .activity: return "waveform.path.ecg"
        case .agents: return "person.2"
        case .approvals: return "checkmark.shield"
        case .project: return "slider.horizontal.3"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .overview: return "8"
        case .inbox: return "1"
        case .work: return "2"
        case .documents: return "3"
        case .activity: return "4"
        case .agents: return "5"
        case .approvals: return "6"
        case .project: return "7"
        }
    }
}

enum WorkspaceSheet: Identifiable, Hashable {
    case composeMessage(replyTo: String? = nil, taskID: String? = nil)
    case createTask
    case lockWorktree
    case createDocument
    case editDocument(id: String)
    case saveDraft(existingID: String? = nil)
    case registerAgent
    case inviteAgent
    case addProvider
    case renameAgent(id: String)
    case requestApproval
    case initProject
    case upgradeProjects

    var id: String {
        switch self {
        case .composeMessage(let r, let t): return "compose:\(r ?? ""):\(t ?? "")"
        case .createTask: return "createTask"
        case .lockWorktree: return "lockWorktree"
        case .createDocument: return "createDocument"
        case .editDocument(let id): return "editDocument:\(id)"
        case .saveDraft(let id): return "saveDraft:\(id ?? "new")"
        case .registerAgent: return "registerAgent"
        case .inviteAgent: return "inviteAgent"
        case .upgradeProjects: return "upgradeProjects"
        case .addProvider: return "addProvider"
        case .renameAgent(let id): return "renameAgent:\(id)"
        case .requestApproval: return "requestApproval"
        case .initProject: return "initProject"
        }
    }
}

@MainActor
final class Workspace: ObservableObject {
    // MARK: - Workspace Contract

    @Published private(set) var project: URL?
    @Published private(set) var status: ProjectStatus?
    @Published private(set) var actions: [String: OpenAction] = [:]
    @Published private(set) var selectedProfile: LocalProfile?
    @Published private(set) var verification: Verification?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var error: String?

    // MARK: - Control-Plane State

    @Published private(set) var detailedTasks: [String: DetailedTask] = [:]
    @Published private(set) var allMessagesMap: [String: InboxMessage] = [:]
    @Published private(set) var inboxMessages: [String: InboxMessage] = [:]
    /// Whether inboxMessages holds the whole inbox (every page was read).
    private(set) var inboxComplete = false
    @Published private(set) var documents: [String: GovernedDocument] = [:]
    @Published private(set) var drafts: [LocalDraft] = []
    @Published private(set) var artifacts: [String: DetailedArtifact] = [:]
    @Published private(set) var providerListings: [String: ProviderListing] = [:]
    @Published private(set) var detailedAgents: [String: DetailedAgent] = [:]
    @Published private(set) var grants: [String: AgentGrant] = [:]
    /// Whether this project has the current skills. Nil until it was checked.
    @Published private(set) var skillsAreCurrent: Bool?
    @Published private(set) var detailedApprovals: [String: DetailedApproval] = [:]
    @Published private(set) var projectSettings: DetailedProjectSettings?
    @Published private(set) var detailedIntegrity: DetailedIntegrity?
    @Published private(set) var historyEntries: [HistoryEntry] = []

    // On-Demand Diagnostics & System State
    @Published private(set) var doctorReport: DoctorReport?
    @Published private(set) var resolvedConfigJSON: String?
    @Published private(set) var upgradePlanJSON: String?
    @Published private(set) var agentInstructionsText: String?
    @Published private(set) var cliVersion: OutBuildSystemClient.CLIVersion?
    @Published private(set) var cliCatalog: [CatalogCommand] = []
    @Published private(set) var hydratingDetails = false
    @Published private(set) var lastRefreshedAt: Date?
    @Published private(set) var lastReceipt: Receipt?
    @Published private(set) var recentProjects: [URL] = []
    @Published private(set) var knownProjects: [DiscoveredProject] = []
    @Published private(set) var projectProbes: [String: ProjectSummaryProbe] = [:]
    @Published private(set) var loadingProjects = false
    /// True once project discovery has finished at least once.
    @Published private(set) var projectsLoaded = false
    /// An empty list only means "no projects" once discovery has finished.
    var hasNoProjects: Bool { projectsLoaded && !loadingProjects && knownProjects.isEmpty }
    /// With no project open, Home is the centred welcome page, whether or not
    /// this Mac has projects.
    var opensWelcomeHome: Bool { project == nil }

    // Live Streams & Managed Processes
    @Published private(set) var watchActive = false
    @Published private(set) var liveStreamEvents: [LiveStreamEvent] = []
    let processController = ManagedProcessController()

    // Navigation, Selection, Sheets & Inspector
    @Published var showProjectsHub = false
    @Published var showProjectSidebar = true
    // Restore navigation only. The owner is resolved independently on each open.
    private struct Stop {
        let section: WorkspaceSection
        let item: String?
        let surface: InboxSurface
        let filter: InboxView.Filter
        let work: WorkView.Filter
        let document: DocumentsView.Mode
        let team: TeamView.Tab
        let project: ProjectOpsView.Tab
        let openTask: String?
    }
    private struct ProjectNavigation {
        let current: Stop
        let back: [Stop]
        let forward: [Stop]
    }
    private var savedNavigation: [String: ProjectNavigation] = [:]
    @Published private var back: [Stop] = []
    @Published private var forward: [Stop] = []
    var navBackStack: [WorkspaceSection] { back.map(\.section) }
    var navForwardStack: [WorkspaceSection] { forward.map(\.section) }
    private var isNavigatingHistory = false
    @Published var section: WorkspaceSection = .inbox {
        didSet {
            if oldValue != section {
                if !isNavigatingHistory { recordVisit(stop(for: oldValue)) }
                if oldValue == .work {
                    workPath = []
                    pendingTaskNavigation = nil
                }
                searchQuery = ""
                showInspector = false
                expandedEvidence = false
            }
        }
    }
    @Published var workFilter = WorkView.Filter.active
    @Published var documentMode = DocumentsView.Mode.docs
    @Published var teamTab = TeamView.Tab.team
    @Published var projectTab = ProjectOpsView.Tab.overview
    enum InboxSurface: String, CaseIterable {
        case discussion = "Discussion"
        case evidence = "Evidence"
        case timeline = "Timeline"
    }
    @Published var inboxSurface = InboxSurface.discussion
    var expandedEvidence: Bool {
        get { inboxSurface == .evidence }
        set { inboxSurface = newValue ? .evidence : .discussion }
    }
    @Published var replyDrafts: [ReplyKey: String] = [:]
    @Published var browsingInbox = false
    @Published var inboxFilter = InboxView.Filter.all
    @Published var searchQuery = ""
    @Published var showInspector = false
    @Published var showCommandPalette = false
    @Published var globalSearchScope: GlobalSearchScope = .all
    @Published private(set) var globalSearchSession = UUID()
    @Published var selectedCLICommand: CatalogCommand?
    @Published var activeSheet: WorkspaceSheet?
    /// The owner action whose sheet is showing.
    @Published private(set) var elevatedRequest: SigningOperation?
    /// The owner action that is running in this project, with or without a sheet.
    @Published private(set) var activeSigning: SigningOperation?

    @Published var selectedInboxID: String?
    @Published var selectedTaskID: String?
    @Published var workPath: [String] = []
    @Published private(set) var pendingTaskNavigation: String?
    @Published var selectedDocumentID: String?
    @Published var selectedDraftID: String?
    @Published var selectedArtifactID: String?
    @Published var selectedAgentID: String?
    @Published var selectedProviderID: String?
    @Published var selectedApprovalID: String?
    @Published var selectedHistoryID: String?

    private static let recentProjectsKey = "dev.outbuild.desktop.recentProjects"
    private static let rememberedProfilesKey = "dev.outbuild.desktop.rememberedProfiles"
    private var hydrationGeneration = 0
    private var discoveryGeneration = 0
    private var watchTask: Task<Void, Never>?

    init() {
        loadRecentProjects()
    }

    var client: OutBuildClient? {
        project.map {
            OutBuildClient(executable: OutBuildClient.installedCLI, project: $0, profile: selectedProfile)
        }
    }

    var canAcknowledge: Bool {
        canMutate
    }

    var canMutate: Bool {
        guard !busy, activeSigning == nil, let status, let selectedProfile, status.integrity.verified else { return false }
        return selectedProfile.actor == status.acting_as.actor
            && ["LOCAL", "ONLINE"].contains(status.integrity.connectivity)
    }

    var currentActor: String {
        selectedProfile?.actor ?? status?.acting_as.actor ?? "OutBuild"
    }

    // MARK: - Sorted Projections

    var pendingActionCount: Int {
        actions.values.filter { $0.status == "PENDING" }.count
    }

    var pendingApprovals: [DetailedApproval] {
        allApprovals.filter { $0.status == "PENDING" }
    }

    var totalAttentionCount: Int {
        allInboxEntries.filter(\.needsAttention).count
    }

    var globalAttentionBadgeCount: Int {
        let missing = knownProjects.filter { !$0.existsOnDisk }.count
        return (project != nil ? totalAttentionCount : 0) + missing
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    var selectedItemID: String? { stop(for: section).item }

    private func stop(for section: WorkspaceSection) -> Stop {
        let item: String? = switch section {
        case .inbox: selectedInboxID
        case .documents: selectedDocumentID
        case .work: selectedTaskID
        case .agents: selectedAgentID
        case .activity: selectedHistoryID
        case .approvals: selectedApprovalID
        default: nil
        }
        return Stop(section: section, item: item, surface: inboxSurface, filter: inboxFilter,
                    work: workFilter, document: documentMode, team: teamTab, project: projectTab,
                    openTask: section == .work ? pendingTaskNavigation ?? workPath.last : nil)
    }

    private func recordVisit(_ previous: Stop) {
        back.append(previous)
        if back.count > 30 { back.removeFirst() }
        forward.removeAll()
    }

    private func restore(_ target: Stop) {
        isNavigatingHistory = true
        defer { isNavigatingHistory = false }
        section = target.section
        workFilter = target.work
        documentMode = target.document
        teamTab = target.team
        projectTab = target.project
        searchQuery = ""
        switch section {
        case .inbox:
            selectedInboxID = target.item
            inboxFilter = target.filter
            inboxSurface = target.surface
        case .documents: selectedDocumentID = target.item
        case .work:
            selectedTaskID = target.item
            workPath = target.openTask.map { [$0] } ?? []
        case .agents: selectedAgentID = target.item
        case .activity: selectedHistoryID = target.item
        case .approvals: selectedApprovalID = target.item
        default: break
        }
    }

    /// Opens a task from the Work list as a step in back/forward history, so
    /// the toolbar's back button returns to the list.
    func openTaskDetail(_ id: String) {
        selectedTaskID = id
        guard workPath.last != id else { return }
        if section == .work { recordVisit(stop(for: section)) }
        workPath = [id]
    }

    func goBack() {
        guard let target = back.popLast() else { return }
        showProjectsHub = false
        forward.append(stop(for: section))
        restore(target)
    }

    func goForward() {
        guard let target = forward.popLast() else { return }
        showProjectsHub = false
        back.append(stop(for: section))
        restore(target)
    }

    func loadGlobalSystemInfo() async {
        if cliVersion == nil {
            cliVersion = await OutBuildSystemClient.fetchVersion()
        }
        if cliCatalog.isEmpty, let fetched = try? await OutBuildSystemClient.commandCatalog() {
            cliCatalog = fetched
        }
    }

    var awaitingReplies: [InboxEntry] {
        allMessagesMap.values.filter { $0.kind == "ACTION" && $0.from == currentActor }.flatMap { msg in
            msg.recipientList.filter { $0.principal != currentActor && ["PENDING", "ACCEPTED"].contains($0.status) }.map { recipient in
                InboxEntry(id: "waiting:\(msg.id):\(recipient.principal)", target: .message(id: msg.id),
                           kind: "Sent action", title: msg.subject, sender: recipient.principal,
                           preview: msg.cleanBody, status: recipient.status, needsAttention: false,
                           isUnread: false, date: msg.createdDate, taskID: msg.task_id)
            }
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    var allInboxEntries: [InboxEntry] {
        var entries: [InboxEntry] = []
        var seenIDs = Set<String>()

        for task in detailedTasks.values where task.requiresReview(by: currentActor) {
            entries.append(InboxEntry(
                id: "review:\(task.id)", target: .review(id: task.id), kind: "Review",
                title: task.title, sender: task.owner ?? "Unassigned", preview: task.cleanSummary,
                status: task.status, needsAttention: true, isUnread: false, date: task.updatedDate,
                taskID: task.id
            ))
        }

        for approval in pendingApprovals {
            entries.append(InboxEntry(
                id: "approval:\(approval.id)",
                target: .approval(id: approval.id),
                kind: "\(approval.tier) APPROVAL",
                title: approval.action,
                sender: approval.requester ?? "agent",
                preview: approval.reason ?? "Requires explicit sign-off.",
                status: approval.status,
                needsAttention: true,
                isUnread: true,
                date: approval.createdDate,
                taskID: nil
            ))
        }

        for (id, action) in actions {
            seenIDs.insert(id)
            let full = inboxMessages[id] ?? allMessagesMap[id]
            let pending = action.status == "PENDING"
            entries.append(InboxEntry(
                id: "action:\(id)",
                target: .action(id: id),
                kind: full?.kind ?? "ACTION",
                title: action.subject,
                sender: action.from,
                preview: full?.cleanBody.isEmpty == false ? full!.cleanBody : "Open action addressed to \(currentActor).",
                status: action.status,
                needsAttention: pending || action.status == "ACCEPTED",
                isUnread: pending,
                date: full?.createdDate,
                taskID: full?.task_id ?? action.task_id
            ))
        }

        // The paged inbox is authoritative only when every page was read;
        // otherwise keep the full message map so nothing older is hidden.
        let sourceMessages = inboxComplete ? inboxMessages : allMessagesMap.merging(inboxMessages) { _, inbox in inbox }
        for msg in sourceMessages.values where !seenIDs.contains(msg.id) {
            seenIDs.insert(msg.id)
            let recipStatus = msg.recipientStatus(for: currentActor)
            let attention = (msg.kind == "ACTION" || msg.kind == "BLOCKER" || msg.kind == "CONTRACT" || msg.kind == "DECISION")
                && (recipStatus == "PENDING" || recipStatus == "UNREAD")
            entries.append(InboxEntry(
                id: "msg:\(msg.id)",
                target: .message(id: msg.id),
                kind: msg.kind,
                title: msg.subject,
                sender: msg.from,
                preview: msg.cleanBody.isEmpty ? "No message body." : msg.cleanBody,
                status: recipStatus,
                needsAttention: attention,
                isUnread: recipStatus == "PENDING" || recipStatus == "UNREAD",
                date: msg.createdDate,
                taskID: msg.task_id
            ))
        }

        return entries.sorted { lhs, rhs in
            if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention }
            return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast)
        }
    }

    var allTasks: [DetailedTask] {
        if !detailedTasks.isEmpty {
            return detailedTasks.values.sorted { ($0.updated_sequence ?? 0) > ($1.updated_sequence ?? 0) }
        }
        return (status?.tasks.values ?? Dictionary<String, WorkItem>().values).map { item in
            DetailedTask(
                id: item.id, title: item.title, summary: nil, status: item.status, owner: item.owner,
                repository: nil, branch: nil, worktree: nil, resources: nil, external_ref: nil,
                risk: nil, lease_until: nil, stale_until: nil, reviewer: nil, handoff_to: nil, offers: nil,
                completed_at: nil, created_at: nil, updated_at: nil, created_sequence: nil,
                updated_sequence: nil, archived: item.archived
            )
        }.sorted { $0.id < $1.id }
    }

    var allDocuments: [GovernedDocument] {
        documents.values.sorted { ($0.updated_sequence ?? 0) > ($1.updated_sequence ?? 0) }
    }

    var allArtifacts: [DetailedArtifact] {
        artifacts.values.sorted { ($0.created_sequence ?? 0) > ($1.created_sequence ?? 0) }
    }

    var allAgents: [DetailedAgent] {
        if !detailedAgents.isEmpty {
            return detailedAgents.values.sorted { lhs, rhs in
                if lhs.isHuman != rhs.isHuman { return lhs.isHuman }
                return lhs.display_name.localizedCaseInsensitiveCompare(rhs.display_name) == .orderedAscending
            }
        }
        return (status?.agents ?? [:]).map { key, value in
            DetailedAgent(
                id: key, display_name: value.display_name, status: value.status, role: nil,
                principal_type: nil, public_key: nil, key_fingerprint: nil, elevated_key_fingerprint: nil,
                scopes: nil, capabilities: nil, created_at: nil, updated_at: nil
            )
        }.sorted { $0.display_name < $1.display_name }
    }

    /// Invitations an agent can still use, soonest to expire first.
    var openInvitations: [AgentGrant] {
        grants.values.filter { $0.isUsable() }.sorted { $0.expires_at < $1.expires_at }
    }

    /// The provider's name, or the first numbered one that is free.
    func suggestedAgentID(for provider: String) -> String {
        let taken = Set(allAgents.map(\.id)).union(openInvitations.map(\.id))
        guard taken.contains(provider) else { return provider }
        return (2...).lazy.map { "\(provider)-\($0)" }.first { !taken.contains($0) } ?? provider
    }

    var allProviders: [ProviderListing] {
        providerListings.values.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return !lhs.isBuiltIn }
            return lhs.name < rhs.name
        }
    }

    var allApprovals: [DetailedApproval] {
        if !detailedApprovals.isEmpty {
            return detailedApprovals.values.sorted { lhs, rhs in
                if (lhs.status == "PENDING") != (rhs.status == "PENDING") { return lhs.status == "PENDING" }
                return (lhs.updated_sequence ?? 0) > (rhs.updated_sequence ?? 0)
            }
        }
        return (status?.approvals.values ?? Dictionary<String, Approval>().values).map { item in
            DetailedApproval(
                id: item.id, tier: item.tier, action: item.action, subject: nil, subject_digest: nil,
                reason: nil, status: item.status, requester: nil, approver: nil, affected: nil,
                expires_at: nil, created_at: nil, updated_at: nil, created_sequence: nil, updated_sequence: nil
            )
        }.sorted { $0.id < $1.id }
    }

    // MARK: - Command Palette Catalog (`⌘K`)

    var commandPaletteItems: [CommandPaletteItem] {
        var items: [CommandPaletteItem] = []

        // Global Projects
        let availableCount = knownProjects.filter(\.existsOnDisk).count
        let missingCount = knownProjects.count - availableCount
        let projectsSummary = missingCount > 0
            ? "\(availableCount) available · \(missingCount) missing"
            : "\(availableCount) \(availableCount == 1 ? "project" : "projects") on this Mac"
        items.append(CommandPaletteItem(id: "proj:hub", category: "Projects", title: "All OutBuild Projects", subtitle: projectsSummary, icon: "square.grid.2x2", shortcut: "⌘0", destination: .showProjectsHub))
        for item in knownProjects where item.existsOnDisk {
            let isCurrent = item.id == project?.path
            items.append(CommandPaletteItem(
                id: "proj:\(item.id)",
                category: "Projects",
                title: isCurrent ? "\(item.name) (Current)" : "Switch to \(item.name)",
                subtitle: item.compactPath,
                icon: isCurrent ? "checkmark.circle" : "folder",
                shortcut: nil,
                destination: .switchProject(item.url)
            ))
        }

        // Create & Operations
        if project != nil {
            items.append(CommandPaletteItem(id: "act:compose", category: "Create", title: "Compose Message", subtitle: "Post FYI, ACTION, CONTRACT, BLOCKER, or DECISION", icon: "square.and.pencil", shortcut: "⌘N", destination: .composeMessage))
            items.append(CommandPaletteItem(id: "act:task", category: "Create", title: "New Task", subtitle: "Create a work item with branch and declared resources", icon: "plus.circle", shortcut: nil, destination: .createTask))
            items.append(CommandPaletteItem(id: "act:doc", category: "Create", title: "New Governed Document", subtitle: "Author a versioned spec or context document", icon: "doc.badge.plus", shortcut: nil, destination: .createDocument))
            items.append(CommandPaletteItem(id: "act:approval", category: "Create", title: "Request Approval", subtitle: "Create an Orchestrator or Human governance gate", icon: "checkmark.shield", shortcut: nil, destination: .requestApproval))
        }

        // Navigation
        for sec in ProjectPage.allCases {
            items.append(CommandPaletteItem(
                id: "nav:\(sec.rawValue)",
                category: "Navigate",
                title: sec.rawValue,
                subtitle: "Switch section",
                icon: sec.icon,
                shortcut: sec.shortcut.map { "⌘\($0.character)" },
                destination: .page(sec)
            ))
        }

        // Workspace Commands
        items.append(CommandPaletteItem(id: "cmd:open", category: "Workspace", title: "Open OutBuild Project…", subtitle: "Attach an existing project directory", icon: "folder", shortcut: "⌘O", destination: .openProject))
        items.append(CommandPaletteItem(id: "cmd:init", category: "Workspace", title: "Initialize New Project…", subtitle: "Run outbuild init in a folder", icon: "folder.badge.plus", shortcut: "⌘⇧N", destination: .initProject))
        if project != nil {
            items.append(CommandPaletteItem(id: "cmd:refresh", category: "Workspace", title: "Refresh Workspace", subtitle: "Reload full control-plane state", icon: "arrow.clockwise", shortcut: "⌘R", destination: .refresh))
            items.append(CommandPaletteItem(id: "cmd:verify", category: "Workspace", title: "Verify Signed History", subtitle: "Cryptographically verify the event chain", icon: "checkmark.seal", shortcut: "⌘⇧V", destination: .verifyHistory))
            items.append(CommandPaletteItem(id: "cmd:doctor", category: "Workspace", title: "Run Project Doctor", subtitle: "Check integrity, schema, and configuration health", icon: "stethoscope", shortcut: nil, destination: .runDoctor))
            items.append(CommandPaletteItem(id: "cmd:inspector", category: "Workspace", title: "Toggle Inspector", subtitle: "Show or hide technical metadata panel", icon: "sidebar.right", shortcut: "⌘I", destination: .toggleInspector))
            items.append(CommandPaletteItem(id: "cmd:tui", category: "Workspace", title: "Launch OutBuild TUI in Terminal", subtitle: "Open interactive terminal interface", icon: "terminal", shortcut: nil, destination: .launchTUI))
            items.append(CommandPaletteItem(id: "cmd:finder", category: "Workspace", title: "Reveal Project in Finder", subtitle: project?.path ?? "", icon: "arrow.up.forward.app", shortcut: "⌘⇧R", destination: .revealInFinder))
        }

        // Live Entities
        for entry in allInboxEntries {
            items.append(CommandPaletteItem(id: "inbox:\(entry.id)", category: "Inbox", title: entry.title,
                                            subtitle: entry.sender, icon: "tray", shortcut: nil,
                                            destination: .inbox(entry.id)))
        }
        for task in allTasks {
            items.append(CommandPaletteItem(id: "task:\(task.id)", category: "Work", title: task.title, subtitle: "\(task.status) · \(task.owner ?? "Unassigned")", icon: "checklist", shortcut: nil, destination: .task(task.id)))
        }
        for doc in allDocuments {
            items.append(CommandPaletteItem(id: "doc:\(doc.id)", category: "Documents", title: doc.title, subtitle: "v\(doc.version ?? 1) · \(doc.id)", icon: "doc.text", shortcut: nil, destination: .document(doc.id)))
        }
        for agent in allAgents {
            items.append(CommandPaletteItem(id: "agent:\(agent.id)", category: "Team", title: agent.displayLabel, subtitle: "\(agent.roleLabel) · \(agent.status)", icon: agent.isHuman ? "person.crop.circle" : "cpu", shortcut: nil, destination: .agent(agent.id)))
        }

        // Appearance
        for mode in OutBuildTheme.AppearancePreference.allCases {
            items.append(CommandPaletteItem(id: "theme:\(mode.rawValue)", category: "Appearance", title: "Appearance: \(mode.label)", subtitle: "Switch macOS theme", icon: "circle.lefthalf.filled", shortcut: nil, destination: .setAppearance(mode)))
        }

        return items
    }

    // MARK: - Project & Profile Lifecycle (Preserves Codex's NativeWorkspaceTests Contract)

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

    func open(_ selection: URL) async {
        guard !busy else { return }
        stopStreams()
        if let project {
            savedNavigation[project.path] = ProjectNavigation(current: stop(for: section), back: back, forward: forward)
        }
        showProjectsHub = false
        let standardized = selection.standardizedFileURL.resolvingSymlinksInPath()
        resetProjectState(for: standardized)
        recordRecentProject(standardized)
        await refresh()
    }

    func openInteractive(_ selection: URL) async {
        await open(selection)
        Task { await refreshKnownProjects() }
    }

    /// Passive global discovery of all OutBuild-enabled projects via `outbuild profile list --json`,
    /// merged with locally opened recent directories.
    /// Strictly passive: inspects only static `.outbuild/config.json` metadata on disk and never
    /// launches, opens, or migrates unopened projects.
    func refreshKnownProjects() async {
        discoveryGeneration += 1
        let generation = discoveryGeneration
        loadingProjects = true
        defer { if discoveryGeneration == generation { loadingProjects = false } }

        var globalResult = await OutBuildSystemClient.fetchGlobalProfiles()
        guard discoveryGeneration == generation else { return }
        let autoRelocated = await autoRelocateMovedProjects(from: globalResult)
        guard discoveryGeneration == generation else { return }
        if !autoRelocated.isEmpty {
            globalResult = await OutBuildSystemClient.fetchGlobalProfiles() ?? globalResult
            guard discoveryGeneration == generation else { return }
            notice = "Updated folder for \(autoRelocated.joined(separator: ", "))."
        }

        let activeProfileName = globalResult?.active
        let allRecords = Array((globalResult?.profiles ?? [:]).values)

        var byPath: [String: (url: URL, projectID: String?, profiles: [GlobalProfileRecord], registered: Bool, isDefault: Bool)] = [:]
        for record in allRecords {
            let url = URL(fileURLWithPath: record.project_root, isDirectory: true)
                .standardizedFileURL.resolvingSymlinksInPath()
            let key = url.path
            var entry = byPath[key] ?? (url: url, projectID: record.project_id, profiles: [], registered: true, isDefault: false)
            entry.profiles.append(record)
            if entry.projectID == nil { entry.projectID = record.project_id }
            if record.name == activeProfileName { entry.isDefault = true }
            byPath[key] = entry
        }

        for recent in recentProjects where !Self.isTransientTempPath(recent) {
            let url = recent.standardizedFileURL.resolvingSymlinksInPath()
            if byPath[url.path] == nil {
                byPath[url.path] = (url: url, projectID: nil, profiles: [], registered: false, isDefault: false)
            }
        }

        let fm = FileManager.default
        let discovered = byPath.values.map { item -> DiscoveredProject in
            var isDir: ObjCBool = false
            let exists = fm.fileExists(atPath: item.url.path, isDirectory: &isDir) && isDir.boolValue
            let passive = exists ? OutBuildSystemClient.inspectPassiveConfig(at: item.url) : (hasConfig: false, config: nil)
            return DiscoveredProject(
                id: item.url.path,
                url: item.url,
                name: item.url.lastPathComponent,
                projectID: item.projectID ?? passive.config?.project_id,
                profiles: item.profiles.sorted { $0.actor.localizedCaseInsensitiveCompare($1.actor) == .orderedAscending },
                existsOnDisk: exists,
                hasOutBuildConfig: passive.hasConfig,
                runtimeMode: passive.config?.runtime_mode,
                authorityURL: passive.config?.authority_url,
                owner: passive.config?.owner,
                schemaVersion: passive.config?.schema_version,
                isRegistered: item.registered,
                isDefaultActive: item.isDefault
            )
        }.sorted { lhs, rhs in
            let comparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
        let projectsByPath = Dictionary(uniqueKeysWithValues: discovered.map { ($0.id, $0) })
        knownProjects = ProjectOrder().ordered(discovered.map(\.id)).compactMap { projectsByPath[$0] }
        projectsLoaded = true
    }

    func moveProject(_ source: String, onto target: String) -> Bool {
        let byPath = Dictionary(uniqueKeysWithValues: knownProjects.map { ($0.id, $0) })
        guard source != target, byPath[source]?.existsOnDisk == true,
              byPath[target]?.existsOnDisk == true else { return false }
        let paths = ProjectOrder().move(source, onto: target, in: knownProjects.map(\.id))
        knownProjects = paths.compactMap { byPath[$0] }
        return true
    }

    /// Passively detects moved or renamed projects when a registered project's directory is missing
    /// and exactly one matching `.outbuild/config.json` with the same `project_id` exists in recent
    /// folders or immediate sibling directories of the old path. Never starts daemons or migrates state.
    private func autoRelocateMovedProjects(from globalResult: GlobalProfilesResult?) async -> [String] {
        guard let profiles = globalResult?.profiles else { return [] }
        let records = profiles.values
        let fm = FileManager.default

        var missingByProjectID: [String: URL] = [:]
        var hasExistingRootForID = Set<String>()
        for record in records {
            guard let projectID = record.project_id, !projectID.isEmpty else { continue }
            let url = URL(fileURLWithPath: record.project_root, isDirectory: true)
                .standardizedFileURL.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue {
                hasExistingRootForID.insert(projectID)
                missingByProjectID.removeValue(forKey: projectID)
            } else if !hasExistingRootForID.contains(projectID) {
                missingByProjectID[projectID] = url
            }
        }
        guard !missingByProjectID.isEmpty else { return [] }

        var relocatedNames: [String] = []
        for (projectID, oldURL) in missingByProjectID {
            var candidateDirs: [URL] = []
            if let current = project { candidateDirs.append(current) }
            candidateDirs.append(contentsOf: recentProjects.filter { !Self.isTransientTempPath($0) })
            let parent = oldURL.deletingLastPathComponent()
            var parentIsDir: ObjCBool = false
            if fm.fileExists(atPath: parent.path, isDirectory: &parentIsDir), parentIsDir.boolValue,
               let children = try? fm.contentsOfDirectory(
                   at: parent,
                   includingPropertiesForKeys: [.isDirectoryKey],
                   options: [.skipsHiddenFiles]
               ) {
                candidateDirs.append(contentsOf: children)
            }

            var seenPaths = Set<String>()
            var matched: [URL] = []
            for candidate in candidateDirs {
                let standardized = candidate.standardizedFileURL.resolvingSymlinksInPath()
                guard seenPaths.insert(standardized.path).inserted else { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let passive = OutBuildSystemClient.inspectPassiveConfig(at: standardized)
                if passive.config?.project_id == projectID {
                    matched.append(standardized)
                }
            }

            guard matched.count == 1, let destination = matched.first else { continue }
            if let result = try? await OutBuildSystemClient.relocateProject(projectID: projectID, to: destination) {
                let resolvedURL = URL(fileURLWithPath: result.project_root, isDirectory: true)
                    .standardizedFileURL.resolvingSymlinksInPath()
                migrateRememberedProfile(from: oldURL, to: resolvedURL)
                ProjectOrder().relocate(oldURL.path, to: resolvedURL.path)
                removeRecentProject(oldURL)
                relocatedNames.append(resolvedURL.lastPathComponent)
            }
        }
        return relocatedNames
    }

    func removeRecentProject(_ url: URL) {
        let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
        let updated = recentProjects.filter { $0.standardizedFileURL.resolvingSymlinksInPath().path != standardized.path }
        recentProjects = updated
        savedNavigation.removeValue(forKey: standardized.path)
        projectProbes.removeValue(forKey: standardized.path)
        clearRememberedProfile(for: url)
        UserDefaults.standard.set(updated.map(\.path), forKey: Self.recentProjectsKey)
        knownProjects.removeAll { !$0.isRegistered && $0.id == standardized.path }
    }

    func relocateProject(_ item: DiscoveredProject) {
        guard let projectID = item.projectID, !projectID.isEmpty else {
            error = "Cannot update folder: this entry has no registered OutBuild project ID."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Update Folder"
        panel.message = "Select the moved or renamed folder for \(item.name) (\(projectID))."
        if FileManager.default.fileExists(atPath: item.url.deletingLastPathComponent().path) {
            panel.directoryURL = item.url.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task { await applyRelocateProject(item, projectID: projectID, to: destination) }
    }

    func applyRelocateProject(_ item: DiscoveredProject, projectID: String, to destination: URL) async {
        error = nil
        notice = nil
        do {
            let result = try await OutBuildSystemClient.relocateProject(projectID: projectID, to: destination)
            let resolvedURL = URL(fileURLWithPath: result.project_root, isDirectory: true)
                .standardizedFileURL.resolvingSymlinksInPath()
            migrateRememberedProfile(from: item.url, to: resolvedURL)
            ProjectOrder().relocate(item.url.path, to: resolvedURL.path)
            removeRecentProject(item.url)
            let wasOpen = project?.standardizedFileURL.resolvingSymlinksInPath().path == item.id
            await refreshKnownProjects()
            if wasOpen {
                await openInteractive(resolvedURL)
            }
            let count = result.profiles_updated.count
            notice = "Updated folder for \(resolvedURL.lastPathComponent) (\(count) \(count == 1 ? "profile" : "profiles"))."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func removeProject(_ item: DiscoveredProject) async {
        guard !busy else {
            error = "Wait for the current operation to finish before removing a project."
            return
        }
        busy = true
        defer { busy = false }
        error = nil
        notice = nil
        guard item.isRegistered, let projectID = item.projectID, !projectID.isEmpty else {
            removeRecentProject(item.url)
            notice = "Removed \(item.name) from recent folders."
            return
        }
        do {
            let result = try await OutBuildSystemClient.removeProjectRegistration(projectID: projectID)
            removeRecentProject(item.url)
            clearRememberedProfiles(forProjectID: projectID)
            replyDrafts = replyDrafts.filter { $0.key.project.path != item.id }
            let wasOpen = project?.standardizedFileURL.resolvingSymlinksInPath().path == item.id
            if wasOpen {
                stopStreams()
                resetProjectState(for: nil)
                showProjectsHub = true
            }
            await refreshKnownProjects()
            let count = result.profiles_removed.count
            notice = "Removed \(item.name) (\(count) \(count == 1 ? "profile" : "profiles") and saved credentials)."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func refresh() async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        hydrationGeneration += 1
        hydratingDetails = false
        defer { busy = false }
        do {
            async let view = client.workspace()
            async let known: Profiles = client.request(["profile", "list"])
            let ((stateValue, openActions), knownValue) = try await (view, known)
            status = stateValue
            actions = openActions
            lastRefreshedAt = Date()
            let owner = LocalProfile.owner(in: client.project, among: Array(knownValue.profiles.values))
            guard let owner, owner.actor == stateValue.acting_as.actor else {
                throw OutBuildClient.Failure(message: "Cannot verify the owner profile for this project. Check the project folder and launch OutBuild from your owner session.")
            }
            selectedProfile = owner
            recordOpenedProjectTelemetry(for: client.project, status: stateValue, openActions: openActions)
            if let ownerClient = self.client { hydrateFullControlPlane(using: ownerClient) }
        } catch {
            self.error = error.localizedDescription
            selectedProfile = nil
            status = nil
            actions = [:]
            recordFailedProjectTelemetry(for: client.project, errorMessage: error.localizedDescription)
        }
    }

    private func recordOpenedProjectTelemetry(for url: URL, status: ProjectStatus, openActions: [String: OpenAction]) {
        let pendingActions = openActions.values.filter { $0.status == "PENDING" }.count
        let pendingApprovalCount = status.approvals.values.filter { $0.status == "PENDING" }.count
        let activeTasks = status.tasks.values.filter {
            !$0.archived && $0.status != "COMPLETED" && $0.status != "CANCELLED"
        }.count
        projectProbes[url.path] = ProjectSummaryProbe(
            verified: status.integrity.verified,
            connectivity: status.integrity.connectivity,
            eventCount: status.integrity.event_count,
            openActionCount: pendingActions,
            pendingApprovalCount: pendingApprovalCount,
            activeTaskCount: activeTasks,
            agentCount: status.agents.count,
            errorMessage: nil
        )
    }

    private func recordFailedProjectTelemetry(for url: URL, errorMessage: String) {
        projectProbes[url.path] = ProjectSummaryProbe(
            verified: false,
            connectivity: "OFFLINE",
            eventCount: 0,
            openActionCount: 0,
            pendingApprovalCount: 0,
            activeTaskCount: 0,
            agentCount: 0,
            errorMessage: errorMessage
        )
    }

    private func hydrateFullControlPlane(using activeClient: OutBuildClient) {
        hydrationGeneration += 1
        let generation = hydrationGeneration
        let targetPath = activeClient.project.path
        let targetProfileID = activeClient.profile?.id
        hydratingDetails = true
        Task {
            let bundle = await activeClient.fetchFullHydrationBundle()
            guard self.hydrationGeneration == generation,
                  self.project?.path == targetPath,
                  self.selectedProfile?.id == targetProfileID else {
                return
            }
            if let st = bundle.fullState {
                self.detailedTasks = st.tasks ?? [:]
                self.allMessagesMap = st.messages ?? [:]
                self.documents = st.documents ?? [:]
                self.artifacts = st.artifacts ?? [:]
                self.detailedAgents = st.agents ?? [:]
                self.grants = st.grants ?? [:]
                self.detailedApprovals = st.approvals ?? [:]
                self.projectSettings = st.project_settings
                self.detailedIntegrity = st.integrity
            }
            self.inboxMessages = bundle.inboxMessages
            self.inboxComplete = bundle.inboxComplete
            self.providerListings = bundle.providerListings
            self.drafts = bundle.drafts
            self.historyEntries = bundle.history
            self.hydratingDetails = false
            self.ensureInitialSelections()
        }
    }

    private func ensureInitialSelections() {
        if selectedInboxID == nil { selectedInboxID = allInboxEntries.first?.id }
        if selectedTaskID == nil {
            selectedTaskID = allTasks.first(where: { !$0.isArchived && $0.status != "COMPLETED" && $0.status != "CANCELLED" })?.id ?? allTasks.first?.id
        }
        if selectedDocumentID == nil {
            selectedDocumentID = allDocuments.first(where: { $0.id == "project-context" })?.id ?? allDocuments.first?.id
        }
        if selectedDraftID == nil { selectedDraftID = drafts.first?.id }
        if selectedArtifactID == nil { selectedArtifactID = allArtifacts.first?.id }
        if selectedAgentID == nil { selectedAgentID = allAgents.first?.id }
        if selectedProviderID == nil { selectedProviderID = allProviders.first?.id }
        if selectedApprovalID == nil { selectedApprovalID = allApprovals.first?.id }
        if selectedHistoryID == nil { selectedHistoryID = historyEntries.first?.id }
    }

    // MARK: - Core Actions (`verify`, `acknowledge`)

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
            notice = "Acknowledged by \(receipt.actor) · #\(receipt.sequence)"
            busy = false
            await refresh()
        } catch {
            self.error = error.localizedDescription
            busy = false
        }
    }

    /// Verifies part of the history. `to` 0 means the latest event.
    func verify(from: UInt64, to: UInt64) async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let _: Verification = try await client.request(["verify", "--from", String(from), "--to", String(to)])
            notice = "Verified signed events \(from) to \(to == 0 ? "the latest" : String(to))"
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Generic Mutation Executor

    private func runMutation(_ label: String, requiresProfile: Bool = true, _ work: (OutBuildClient) async throws -> AnyJSON) async -> Bool {
        guard !busy, activeSigning == nil else { return false }
        guard let client else {
            error = "Open an OutBuild project first."
            return false
        }
        if requiresProfile && !canMutate {
            error = "A connected, verified owner session is required to perform writes."
            return false
        }
        busy = true
        error = nil
        do {
            _ = try await work(client)
            notice = label
            busy = false
            await refresh()
            return true
        } catch {
            self.error = error.localizedDescription
            busy = false
            return false
        }
    }

    // MARK: - Messages Parity

    func postMessage(kind: String, to: [String], subject: String, body: String, taskID: String? = nil, requestApproval: Bool = false, approvalReason: String? = nil) async -> Bool {
        await runMutation("Posted \(kind) message") { client in
            try await client.postMessage(kind: kind, to: to, subject: subject, body: body, taskID: taskID, requestApproval: requestApproval, approvalReason: approvalReason)
        }
    }

    func respondToMessage(id: String, verb: String) async -> Bool {
        await runMutation("Message \(verb) recorded") { client in
            try await client.respondToMessage(id: id, verb: verb)
        }
    }

    // MARK: - Tasks Parity

    func createTask(id: String?, title: String, summary: String, branch: String, repository: String, worktree: String, resources: [String], risk: String, externalRef: String) async -> Bool {
        await runMutation("Created task \(title)") { client in
            try await client.createTask(id: id, title: title, summary: summary, branch: branch, repository: repository, worktree: worktree, resources: resources, risk: risk, externalRef: externalRef)
        }
    }

    func transitionTask(id: String, verb: String, summary: String? = nil) async -> Bool {
        await runMutation("Task \(verb): \(id)") { client in
            try await client.transitionTask(id: id, verb: verb, summary: summary)
        }
    }

    /// Sends a task to a named reviewer; task review requires one (R7).
    func reviewTask(id: String, reviewer: String, summary: String) async -> Bool {
        await runMutation("Sent \(id) to \(reviewer) for review") { client in
            try await client.reviewTask(id: id, reviewer: reviewer, summary: summary)
        }
    }

    /// Active principals who can review task: everyone but its holder, with
    /// owners and orchestrators first, since an elevated task needs one.
    func reviewCandidates(for task: DetailedTask) -> [DetailedAgent] {
        func rank(_ agent: DetailedAgent) -> Int {
            switch (agent.role ?? "").uppercased() {
            case "OWNER": return 0
            case "ORCHESTRATOR": return 1
            default: return 2
            }
        }
        return allAgents
            .filter { $0.status.uppercased() == "ACTIVE" && $0.id != task.owner }
            .sorted { (rank($0), $0.id) < (rank($1), $1.id) }
    }

    func claimTask(id: String, duration: String, worktree: String? = nil) async -> Bool {
        await runMutation("Claimed task \(id)") { client in
            try await client.claimTask(id: id, duration: duration, worktree: worktree)
        }
    }

    func offerTask(id: String, to actor: String) async -> Bool {
        await runMutation("Offered \(id) to \(actor)") { client in
            try await client.offerTask(id: id, to: actor)
        }
    }

    func renewTask(id: String, progress: String) async -> Bool {
        await runMutation("Renewed lease on \(id)") { client in
            try await client.renewTask(id: id, progress: progress)
        }
    }

    func handoffTask(id: String, to actor: String, summary: String, accept: Bool = false) async -> Bool {
        await runMutation(accept ? "Accepted handoff for \(id)" : "Handed off \(id) to \(actor)") { client in
            try await client.handoffTask(id: id, to: actor, summary: summary, accept: accept)
        }
    }

    func lockWorktree(worktree: String, note: String, duration: String) async -> Bool {
        await runMutation("Locked worktree \(worktree)") { client in
            try await client.lockWorktree(worktree: worktree, note: note, duration: duration)
        }
    }


    // MARK: - Documents, Drafts, Artifacts Parity

    func createDocument(id: String, title: String, body: String, tags: [String], notify: [String], decision: Bool = false) async -> Bool {
        await runMutation("Created document \(title)") { client in
            try await client.createDocument(id: id, title: title, body: body, tags: tags, notify: notify, decision: decision)
        }
    }

    func updateDocument(id: String, title: String, body: String, baseVersion: Int, tags: [String]) async -> Bool {
        await runMutation("Updated document \(id)") { client in
            try await client.updateDocument(id: id, title: title, body: body, baseVersion: baseVersion, tags: tags)
        }
    }

    func supersedeDocument(id: String, replacementID: String) async -> Bool {
        await runMutation("Superseded \(id) with \(replacementID)") { client in
            try await client.supersedeDocument(id: id, replacementID: replacementID)
        }
    }

    func notifyDocument(id: String, principals: [String]) async -> Bool {
        await runMutation("Notified \(principals.joined(separator: ", "))") { client in
            try await client.notifyDocument(id: id, principals: principals)
        }
    }

    func saveDraft(id: String, kind: String, body: String) async -> Bool {
        await runMutation("Saved local draft \(id)") { client in
            try await client.saveDraft(id: id, kind: kind, body: body)
        }
    }

    func deleteDraft(id: String) async -> Bool {
        await runMutation("Deleted draft \(id)") { client in
            try await client.deleteDraft(id: id)
        }
    }

    func addArtifactFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Artifact to OutBuild"
        panel.prompt = "Add Artifact"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            _ = await self.runMutation("Added artifact \(url.lastPathComponent)") { client in
                try await client.addArtifact(path: url.path)
            }
        }
    }

    func verifyArtifact(sha256: String) async -> Bool {
        await runMutation("Verified artifact \(String(sha256.prefix(12)))", requiresProfile: false) { client in
            try await client.verifyArtifact(sha256: sha256)
        }
    }

    // MARK: - Agents, Providers Parity

    func registerAgent(id: String, displayName: String, provider: String, principalType: String) async -> Bool {
        await runMutation("Registered \(displayName)") { client in
            try await client.registerAgent(id: id, displayName: displayName, provider: provider, principalType: principalType)
        }
    }

    /// Returns the invitation once. Nothing else keeps its token.
    func inviteAgent(id: String, role: String, scopes: [String], expires: String) async -> AgentInvitation? {
        var command = ["agent", "grant", "--id", id, "--role", role, "--expires", expires]
        for scope in scopes { command += ["--scope", scope] }
        return await sign(SigningRequest(
            title: "Invite Agent",
            summary: "Invite \(id) to join as \(role).",
            impact: "Whoever holds the invitation line can join the project once, until it expires.",
            command: command, action: "agent.grant", target: id
        ))?.invitation
    }

    func withdrawInvitation(id: String) async -> Bool {
        await runSigned(SigningRequest(
            title: "Withdraw Invitation",
            summary: "Withdraw the unused invitation for \(id).",
            impact: "The invitation line stops working.",
            command: ["agent", "grant", "--revoke", "--id", id], action: "agent.grant-revoke", target: id
        ))
    }

    func checkSkills() async {
        guard let client else { return }
        let current = try? await client.skillsAreCurrent()
        if client.project == project { skillsAreCurrent = current }
    }

    func installSkills() async {
        _ = await runMutation("Installed OutBuild skills", requiresProfile: false) { client in
            try await client.installSkills()
        }
        await checkSkills()
    }

    func renameAgent(id: String, displayName: String) async -> Bool {
        await runSigned(SigningRequest(
            title: "Rename Agent",
            summary: "Rename \(id) to \(displayName).",
            impact: "Changes the name shown for this agent. Its ID stays the same.",
            command: ["agent", "rename", "--id", id, "--display-name", displayName],
            action: "agent.rename", target: id
        ))
    }

    func suspendAgent(id: String) async -> Bool {
        await runSigned(SigningRequest(
            title: "Suspend Agent",
            summary: "Suspend \(id).",
            impact: "\(id) cannot sign events until you activate it again.",
            command: ["agent", "suspend", "--id", id],
            action: "agent.suspend", target: id
        ))
    }

    func addProvider(name: String, displayName: String, description: String) async -> Bool {
        var command = ["provider", "add", name]
        if !displayName.isEmpty { command += ["--display-name", displayName] }
        if !description.isEmpty { command += ["--description", description] }
        return await runSigned(SigningRequest(
            title: "Add Provider",
            summary: "Add the provider \(name).",
            impact: "Agents of this provider can be registered in the project.",
            command: command, action: "provider.register", target: name
        ))
    }

    func retireProvider(name: String, reason: String) async -> Bool {
        var command = ["provider", "retire", name]
        if !reason.isEmpty { command += ["--reason", reason] }
        return await runSigned(SigningRequest(
            title: "Retire Provider",
            summary: "Retire the provider \(name).",
            impact: "No new agents of this provider can be registered.",
            command: command, action: "provider.retire", target: name
        ))
    }

    // MARK: - Approvals Parity

    func requestApproval(action: String, tier: String, reason: String, affected: [String], expiresIn: String) async -> Bool {
        await runMutation("Requested \(tier) approval") { client in
            try await client.requestApproval(action: action, tier: tier, reason: reason, affected: affected, expiresIn: expiresIn)
        }
    }

    func rejectApproval(id: String) async -> Bool {
        await runMutation("Rejected approval \(id)") { client in
            try await client.rejectApproval(id: id)
        }
    }

    // MARK: - Owner Actions Signed in the App (RFC 0054)

    /// Shows what an owner action will do. Nothing runs until the person
    /// confirms it in the sheet.
    func promptElevated(_ request: SigningRequest) {
        guard activeSigning == nil, let operation = makeSigningOperation(request) else { return }
        elevatedRequest = operation
    }

    /// Runs an action the person already confirmed in its own form. A sheet
    /// appears only if the CLI asks for a passphrase.
    func runSigned(_ request: SigningRequest) async -> Bool {
        await sign(request) != nil
    }

    /// Returns the operation if it succeeded, for callers that need its result.
    private func sign(_ request: SigningRequest) async -> SigningOperation? {
        guard !busy, activeSigning == nil else { return nil }
        guard canMutate else {
            if error == nil { error = "A connected, verified owner session is required to perform writes." }
            return nil
        }
        guard let operation = makeSigningOperation(request) else { return nil }
        operation.onPrompt = { [weak self, weak operation] in
            guard let self, let operation, self.activeSigning === operation else { return }
            self.elevatedRequest = operation
        }
        return await confirmElevated(operation) ? operation : nil
    }

    /// Runs `operation` and reports its result against the project it was
    /// started for, even if another project is open by then.
    @discardableResult
    func confirmElevated(_ operation: SigningOperation) async -> Bool {
        guard canMutate, operation.client.project == project, operation.client.profile == selectedProfile else {
            return false
        }
        activeSigning = operation
        error = nil
        let outcome = await operation.run()
        guard activeSigning === operation else {
            if let message = outcome.message(for: operation.request.title) {
                notice = "\(operation.client.project.lastPathComponent): \(message)"
            }
            return outcome.succeeded
        }
        activeSigning = nil
        let reviewed = operation.onPrompt == nil
        switch outcome {
        case .succeeded:
            if operation.deletion != nil { return true }
            elevatedRequest = nil
            notice = "\(operation.request.title) completed"
            await refresh()
            return true
        case .cancelled:
            elevatedRequest = nil
            return false
        case .failed(let message):
            if !reviewed {
                elevatedRequest = nil
                error = message
            }
            return false
        case .unknown(let message):
            let sheetOpen = elevatedRequest === operation
            await refresh()
            if !sheetOpen { error = message }
            return false
        }
    }

    /// Closes the sheet. After a deletion this also leaves the project.
    func closeElevated(_ operation: SigningOperation) {
        guard elevatedRequest === operation else { return }
        if activeSigning === operation {
            operation.cancel()
            return
        }
        elevatedRequest = nil
        guard let deletion = operation.deletion, deletion.runtimeRemoved else { return }
        let url = operation.client.project
        removeRecentProject(url)
        clearRememberedProfiles(forProjectID: operation.context.projectID)
        stopStreams()
        resetProjectState(for: nil)
        showProjectsHub = true
        Task { await refreshKnownProjects() }
    }

    private func makeSigningOperation(_ request: SigningRequest) -> SigningOperation? {
        guard let client, let profile = client.profile,
              let projectID = OutBuildSystemClient.inspectPassiveConfig(at: client.project).config?.project_id,
              !projectID.isEmpty else {
            error = "A connected, verified owner session is required first."
            return nil
        }
        return SigningOperation(request: request, client: client, context: SigningContext(
            projectID: projectID, actor: profile.actor, action: request.action, target: request.target ?? projectID
        ))
    }

    // MARK: - Doctor, Config, Upgrade, Export, Archive, Profiles, Init

    func runDoctor(fix: Bool = false) async {
        guard let client, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            doctorReport = try await client.runDoctor(fix: fix)
            if fix { notice = "Doctor repair pass completed" }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadProjectDiagnostics() async {
        guard let client else { return }
        async let doc = try? client.runDoctor(fix: false)
        async let cfg = try? client.fetchConfig()
        async let upg = try? client.fetchUpgradePlan()
        async let inst = try? client.fetchAgentInstructions()
        async let ver = OutBuildSystemClient.fetchVersion()

        let (d, c, u, i, v) = await (doc, cfg, upg, inst, ver)
        guard !Task.isCancelled, project == client.project, selectedProfile?.id == client.profile?.id else { return }
        doctorReport = d
        resolvedConfigJSON = c?.prettyPrinted
        upgradePlanJSON = u?.prettyPrinted
        agentInstructionsText = i?.instructions
        cliVersion = v
    }

    func archiveProject() async -> Bool {
        await runMutation("Archived completed records") { client in
            try await client.archiveProject()
        }
    }

    func exportProjectWithPanel(format: String) {
        guard let project else { return }
        let panel = NSSavePanel()
        panel.title = "Export OutBuild Project (\(format.uppercased()))"
        panel.nameFieldStringValue = "\(project.lastPathComponent)-outbuild.\(format == "jsonl" ? "jsonl" : "md")"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            do {
                try await OutBuildSystemClient.exportProject(project: project, profile: selectedProfile, format: format, destination: destination)
                notice = "Exported to \(destination.lastPathComponent)"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func initNewProject(at directory: URL, owner: String, mode: String, authorityURL: String, servicePublicKey: String) async -> Bool {
        busy = true
        error = nil
        do {
            _ = try await OutBuildSystemClient.initProject(at: directory, owner: owner, mode: mode, authorityURL: authorityURL, servicePublicKey: servicePublicKey)
            busy = false
            notice = "Initialized OutBuild project at \(directory.lastPathComponent)"
            await openInteractive(directory)
            // The next step for a new owner. It can wait: Agents has it too.
            var setUpKey = SigningRequest.elevatedKey(for: currentActor, replacing: false)
            setUpKey.dismissLabel = "Not Now"
            if canMutate { promptElevated(setUpKey) }
            return true
        } catch {
            self.error = error.localizedDescription
            busy = false
            return false
        }
    }

    func filterHistory(actor: String, grep: String, keyFingerprint: String) async {
        guard let client else { return }
        let generation = hydrationGeneration
        do {
            let results = try await client.searchHistory(actor: actor, keyFingerprint: keyFingerprint, grep: grep)
            guard generation == hydrationGeneration, !Task.isCancelled else { return }
            historyEntries = results
        } catch {
            guard generation == hydrationGeneration, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    // MARK: - Live Streams (`watch`)

    func toggleWatchStream() {
        if watchActive {
            watchTask?.cancel()
            watchTask = nil
            watchActive = false
            return
        }
        guard let project else { return }
        watchActive = true
        watchTask = Task {
            let stream = OutBuildStreamClient.streamLines(
                project: project, profile: selectedProfile, command: ["watch", "--interval", "2s"]
            )
            do {
                for try await line in stream {
                    if Task.isCancelled { break }
                    self.liveStreamEvents.insert(LiveStreamEvent(timestamp: Date(), stream: "watch", line: line), at: 0)
                    if self.liveStreamEvents.count > 200 { self.liveStreamEvents.removeLast() }
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { self.watchActive = false }
        }
    }

    func stopStreams() {
        watchTask?.cancel()
        watchTask = nil
        watchActive = false
        processController.stopAll()
    }

    // MARK: - Navigation & Utilities

    func consumeTaskNavigation() -> String? {
        defer { pendingTaskNavigation = nil }
        return pendingTaskNavigation
    }

    var canFilterCurrentView: Bool {
        showProjectsHub || project == nil || [.overview, .inbox, .work, .documents, .activity, .approvals].contains(section)
    }

    func openGlobalSearch(_ scope: GlobalSearchScope = .all) {
        globalSearchScope = scope == .currentView && !canFilterCurrentView ? .all : scope
        globalSearchSession = UUID()
        showCommandPalette = true
    }

    func jump(to destination: CommandDestination) {
        switch destination {
        case .cliCommand(let command):
            selectedCLICommand = command
        case .filterCurrentView(let query):
            searchQuery = query
        case .showProjectsHub:
            searchQuery = ""
            showInspector = false
            showProjectsHub = true
            Task { await refreshKnownProjects() }
        case .switchProject(let url):
            if project?.path == url.standardizedFileURL.resolvingSymlinksInPath().path {
                showProjectsHub = false
            } else {
                Task { await openInteractive(url) }
            }
        case .section(let sec):
            if let primary = ProjectPage.allCases.first(where: { $0.section == sec && $0.shortcut != nil }) {
                jump(to: .page(primary))
            }
        case .page(let target):
            showProjectsHub = false
            if section == target.section && (page != target || !workPath.isEmpty) {
                recordVisit(stop(for: section))
            }
            section = target.section
            searchQuery = ""
            switch section {
            case .work:
                workPath = []
                pendingTaskNavigation = nil
                workFilter = switch target {
                case .mine: .mine
                case .blockers: .blocked
                case .archive: .archived
                default: .active
                }
            case .documents:
                documentMode = switch target {
                case .decisions: .decisions
                case .artifacts: .artifacts
                case .drafts: .drafts
                default: .docs
                }
            case .agents:
                teamTab = switch target {
                case .providers: .providers
                case .skills: .skills
                default: .team
                }
            case .project: projectTab = target == .audit ? .doctor : .overview
            default: break
            }
        case .inbox(let id):
            if section == .inbox, let previous = selectedInboxID, previous != id {
                recordVisit(stop(for: section))
            }
            showProjectsHub = false
            searchQuery = ""
            section = .inbox
            inboxFilter = .all
            expandedEvidence = false
            selectedInboxID = id
        case .task(let id):
            showProjectsHub = false
            searchQuery = ""
            section = .work
            selectedTaskID = id
            pendingTaskNavigation = id
        case .document(let id):
            showProjectsHub = false
            searchQuery = ""
            if section == .documents, let previous = selectedDocumentID, previous != id {
                recordVisit(stop(for: section))
            }
            section = .documents
            documentMode = .docs
            selectedDocumentID = id
        case .agent(let id):
            showProjectsHub = false
            searchQuery = ""
            section = .agents
            teamTab = .team
            selectedAgentID = id
            showInspector = true
        case .approval(let id):
            showProjectsHub = false
            searchQuery = ""
            section = .approvals
            selectedApprovalID = id
            showInspector = false
        case .composeMessage:
            activeSheet = .composeMessage()
        case .createTask:
            activeSheet = .createTask
        case .createDocument:
            activeSheet = .createDocument
        case .requestApproval:
            activeSheet = .requestApproval
        case .openProject:
            chooseProject()
        case .initProject:
            activeSheet = .initProject
        case .revealInFinder:
            revealProjectInFinder()
        case .refresh:
            if showProjectsHub || project == nil {
                Task { await refreshKnownProjects() }
            } else {
                Task { await refresh() }
            }
        case .verifyHistory:
            showProjectsHub = false
            section = .activity
            Task { await verify() }
        case .runDoctor:
            showProjectsHub = false
            section = .project
            projectTab = .doctor
            Task { await runDoctor(fix: false) }
        case .toggleInspector:
            showInspector.toggle()
        case .launchTUI:
            Task { await openInTerminal(["tui"]) }
        case .setAppearance(let mode):
            UserDefaults.standard.set(mode.rawValue, forKey: "dev.outbuild.desktop.appearance")
            notice = "Appearance: \(mode.label)"
        }
    }

    func openInTerminal(_ command: [String]) async {
        guard let project else { return }
        do {
            try await ManagedProcessController.launchInTerminal(
                project: project, profile: selectedProfile, command: command
            )
            notice = "Opened OutBuild in Terminal"
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Copies a value and asks clipboard managers not to keep it.
    func copySecret(_ value: String, label: String) {
        copyToClipboard(value, label: label)
        NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType"))
    }

    func copyToClipboard(_ value: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        notice = "Copied \(label)"
    }

    func revealProjectInFinder() {
        guard let project else { return }
        NSWorkspace.shared.activateFileViewerSelecting([project])
    }

    func dismissError() { error = nil }
    func dismissNotice() { notice = nil }

    // MARK: - Persistence & Reset

    private func resetProjectState(for standardized: URL?) {
        hydrationGeneration += 1
        hydratingDetails = false
        lastRefreshedAt = nil
        project = standardized
        browsingInbox = false
        section = WorkspaceSection(rawValue: UserDefaults.standard.string(forKey: "dev.outbuild.desktop.landing") ?? "") ?? .inbox
        back = []
        forward = []
        workFilter = .active
        documentMode = .docs
        teamTab = .team
        projectTab = .overview
        selectedCLICommand = nil
        activeSheet = nil
        showInspector = false
        expandedEvidence = false
        inboxFilter = .all
        searchQuery = ""
        selectedProfile = nil
        status = nil
        actions = [:]
        verification = nil
        detailedTasks = [:]
        allMessagesMap = [:]
        inboxMessages = [:]
        inboxComplete = false
        documents = [:]
        drafts = []
        artifacts = [:]
        providerListings = [:]
        detailedAgents = [:]
        grants = [:]
        skillsAreCurrent = nil
        detailedApprovals = [:]
        projectSettings = nil
        detailedIntegrity = nil
        historyEntries = []
        liveStreamEvents = []
        doctorReport = nil
        resolvedConfigJSON = nil
        upgradePlanJSON = nil
        agentInstructionsText = nil
        lastReceipt = nil
        activeSigning?.projectChanged()
        activeSigning = nil
        elevatedRequest = nil
        selectedInboxID = nil
        selectedTaskID = nil
        workPath = []
        pendingTaskNavigation = nil
        selectedDocumentID = nil
        selectedDraftID = nil
        selectedArtifactID = nil
        selectedAgentID = nil
        selectedProviderID = nil
        selectedApprovalID = nil
        selectedHistoryID = nil
        if let standardized, let saved = savedNavigation.removeValue(forKey: standardized.path) {
            back = saved.back
            forward = saved.forward
            restore(saved.current)
        }
        notice = nil
        error = nil
    }

    private static func isTransientTempPath(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/var/folders/")
            || path.hasPrefix("/private/var/folders/")
            || path.hasPrefix("/tmp/")
            || path.hasPrefix("/private/tmp/")
            || path.hasPrefix(tempRoot)
    }

    private func loadRecentProjects() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.recentProjectsKey) ?? []
        let filtered = paths
            .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath() }
            .filter { FileManager.default.fileExists(atPath: $0.path) && !Self.isTransientTempPath($0) }
        var deduped: [URL] = []
        var seen = Set<String>()
        for item in filtered where seen.insert(item.path).inserted {
            deduped.append(item)
        }
        recentProjects = deduped
        if deduped.map(\.path) != paths {
            UserDefaults.standard.set(deduped.map(\.path), forKey: Self.recentProjectsKey)
        }
    }

    private func recordRecentProject(_ url: URL) {
        let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
        guard !Self.isTransientTempPath(standardized) else { return }
        var updated = recentProjects.filter { $0.path != standardized.path }
        updated.insert(standardized, at: 0)
        if updated.count > 8 { updated = Array(updated.prefix(8)) }
        recentProjects = updated
        UserDefaults.standard.set(updated.map(\.path), forKey: Self.recentProjectsKey)
    }

    private func clearRememberedProfile(for url: URL) {
        let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
        var dict = UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String] ?? [:]
        let changed = dict.removeValue(forKey: url.path) != nil
            || dict.removeValue(forKey: standardized.path) != nil
        if changed {
            UserDefaults.standard.set(dict, forKey: Self.rememberedProfilesKey)
        }
    }

    private func clearRememberedProfiles(forProjectID projectID: String) {
        var dict = UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String] ?? [:]
        let prefix = projectID + ":"
        let beforeCount = dict.count
        dict = dict.filter { !$0.value.hasPrefix(prefix) }
        if dict.count != beforeCount {
            UserDefaults.standard.set(dict, forKey: Self.rememberedProfilesKey)
        }
    }

    private func migrateRememberedProfile(from oldURL: URL, to newURL: URL) {
        let oldStd = oldURL.standardizedFileURL.resolvingSymlinksInPath()
        let newStd = newURL.standardizedFileURL.resolvingSymlinksInPath()
        var dict = UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String] ?? [:]
        let saved = dict.removeValue(forKey: oldURL.path) ?? dict.removeValue(forKey: oldStd.path)
        if let saved, !saved.isEmpty {
            dict[newStd.path] = saved
        }
        UserDefaults.standard.set(dict, forKey: Self.rememberedProfilesKey)
    }

}

extension Workspace {
    func timeline(for task: String) -> [HistoryEntry] {
        let linked = Set(messages(for: task).map(\.id))
        return historyEntries.filter { $0.belongs(to: task, messages: linked) }
    }

    func messages(for task: String) -> [InboxMessage] {
        guard !task.isEmpty else { return [] }
        return allMessagesMap.merging(inboxMessages) { _, inbox in inbox }.values
            .filter { $0.task_id == task }
            .sorted { ($0.created_sequence ?? 0) < ($1.created_sequence ?? 0) }
    }

    func sendReply(_ reply: PendingReply) async -> Bool {
        guard canMutate, project == reply.key.project, currentActor == reply.key.actor,
              replyDrafts[reply.key] == reply.body,
              !reply.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard await postMessage(kind: "FYI", to: [reply.recipient], subject: reply.subject,
                                body: reply.body, taskID: reply.task) else { return false }
        if replyDrafts[reply.key] == reply.body { replyDrafts[reply.key] = nil }
        return true
    }
}
