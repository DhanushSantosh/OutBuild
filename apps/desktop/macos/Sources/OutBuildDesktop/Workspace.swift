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
    case inviteAgent(AgentInviteDraft? = nil)
    /// The last step of adding a project; it can be skipped.
    case inviteFirstAgent
    case addProvider
    case renameAgent(id: String)
    case requestApproval
    case addProject(URL)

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
        case .inviteFirstAgent: return "inviteFirstAgent"
        case .addProvider: return "addProvider"
        case .renameAgent(let id): return "renameAgent:\(id)"
        case .requestApproval: return "requestApproval"
        case .addProject(let folder): return "addProject:\(folder.path)"
        }
    }
}

@MainActor
final class Workspace: ObservableObject {
    // MARK: - Workspace Contract

    @Published private(set) var project: URL?
    @Published private(set) var projectID: String?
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
    @Published private(set) var agentInstructionsText: String?
    @Published private(set) var cliVersion: OutBuildSystemClient.CLIVersion?
    @Published private(set) var hydratingDetails = false
    @Published private(set) var lastRefreshedAt: Date?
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

    // Owner Profile, Setup & Guide (RFC 0055)
    @Published private(set) var ownerProfile = OwnerProfileState.loading
    /// The setup step that is showing, or nil.
    @Published private(set) var setup: SetupStep?
    /// The step Show Me is pointing at.
    @Published var guideStep: GuideStep?
    @Published private(set) var guideHidden = false
    @Published private(set) var guideCheckedHistory = false
    /// Help brings the guide back even when it is finished.
    @Published private(set) var guidePinned = false
    private var invitesFirstAgent = false

    // Live Streams & Managed Processes
    @Published private(set) var watchActive = false
    @Published private(set) var liveStreamEvents: [LiveStreamEvent] = []

    // Navigation, Selection, Sheets & Inspector
    /// Every navigation sets this, to either value, so each one also leaves the agent.
    @Published var showProjectsHub = false {
        didSet { if showsAgent { showsAgent = false } }
    }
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
    @Published var activeSheet: WorkspaceSheet?
    /// The owner action whose sheet is showing.
    @Published private(set) var elevatedRequest: SigningOperation? {
        didSet {
            guard oldValue != nil, elevatedRequest == nil, invitesFirstAgent else { return }
            invitesFirstAgent = false
            // The passphrase sheet closes first.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                if canMutate, activeSheet == nil, elevatedRequest == nil { activeSheet = .inviteFirstAgent }
            }
        }
    }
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
    private var hydrationGeneration = 0
    private var discoveryGeneration = 0
    private var watchTask: Task<Void, Never>?

    /// OutBuild Agent's chats, which carry on while the person is on other pages.
    let agent: AgentCenter

    init(agent: AgentCenter? = nil) {
        self.agent = agent ?? AgentCenter()
        loadRecentProjects()
        setup = SetupProgress().step
        self.agent.knownProjects = { [weak self] in self?.knownProjects ?? [] }
        self.agent.openProjectID = { [weak self] in self?.projectID }
        self.agent.desk.sign = { [weak self] in
            await self?.sign($0, in: $1) ?? (.failed("OutBuild closed."), nil)
        }
        self.agent.desk.handOver = { [weak self] in await self?.show($0, in: $1) }
        self.agent.desk.changed = { [weak self] project in
            guard let self, project.id == projectID else { return }
            await refresh()
        }
    }

    /// The agent has its own place in the window, outside any project.
    @Published private(set) var showsAgent = false {
        didSet { agent.isOnScreen = showsAgent }
    }

    func openAgent() {
        guard setup == nil else { return }
        showsAgent = true
    }

    /// Opens what a reply links to, in whichever project it is.
    func open(_ link: AgentLink) async {
        if let problem = await openProject(id: link.project) {
            agent.problem = problem
        } else {
            jump(to: link.destination)
        }
    }

    /// Nil once the project with this ID is the open one.
    private func openProject(id: String) async -> String? {
        if id == projectID { return nil }
        guard let item = knownProjects.first(where: { $0.projectID == id && $0.existsOnDisk }) else {
            return "That project isn't on this Mac any more."
        }
        await openInteractive(item.url)
        return projectID == id ? nil : "OutBuild couldn't open that project."
    }

    // MARK: What OutBuild Agent asks the owner to do (RFC 0056)

    /// Signs an owner action the person just allowed on a card, in whichever
    /// project it is. The passphrase window opens only if the CLI asks.
    private func sign(
        _ request: SigningRequest, in project: AgentProject
    ) async -> (outcome: SigningOperation.Outcome, invitation: AgentInvitation?) {
        guard activeSigning == nil, elevatedRequest == nil else {
            return (.failed("Finish the owner action that is open first, then ask again."), nil)
        }
        let operation = SigningOperation(
            request: request,
            client: OutBuildClient(executable: OutBuildClient.installedCLI, project: project.folder, profile: project.profile),
            context: SigningContext(projectID: project.id, actor: project.profile.actor, action: request.action, target: request.target ?? project.id)
        )
        operation.onPrompt = { [weak self, weak operation] in
            guard let self, let operation, activeSigning === operation else { return }
            elevatedRequest = operation
        }
        activeSigning = operation
        let outcome = await operation.run()
        if activeSigning === operation { activeSigning = nil }
        if elevatedRequest === operation { elevatedRequest = nil }
        return (outcome, operation.invitation)
    }

    /// Opens the app's own window for something the person finishes there.
    /// Returns why it couldn't.
    private func show(_ window: AgentHandOver, in project: AgentProject) async -> String? {
        if let problem = await openProject(id: project.id) { return problem }
        guard canMutate, activeSheet == nil, elevatedRequest == nil else {
            return error ?? "The project isn't ready for changes. Check its page, then ask again."
        }
        switch window {
        case .approval(let id): jump(to: .approval(id))
        case .sheet(let request): promptElevated(request)
        case .invite(let draft):
            jump(to: .page(.agents))
            activeSheet = .inviteAgent(draft)
        }
        return nil
    }

    enum AgentTopic {
        case doctor
        case task(DetailedTask)
        case approval(DetailedApproval)
    }

    /// Starts a chat about one thing in this project.
    func askAgent(about topic: AgentTopic) {
        let question = switch topic {
        case .doctor: "Run the doctor on this project. Explain what it found, what I should do first, and offer to fix what you can."
        case .task(let task): "Why is the task “\(task.title)” (\(task.id)) stuck, and what would get it moving again?"
        case .approval(let approval): "Explain the approval request “\(approval.action)” (\(approval.id)). Who wants it and why, and what should I check before I answer?"
        }
        agent.ask(question, scope: projectID)
        openAgent()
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

    var canGoBack: Bool { showsAgent || !back.isEmpty }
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
        if showsAgent { return showsAgent = false }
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
    }

    // MARK: - Owner Profile, Setup & Guide (RFC 0055)

    var suggestedOwner: OwnerProfile { OwnerProfile.suggestion(from: knownProjects) }

    func loadOwnerProfile() async {
        ownerProfile = await OutBuildSystemClient.fetchOwnerProfile()
    }

    func saveOwnerProfile(_ profile: OwnerProfile) async throws {
        try await OutBuildSystemClient.saveOwnerProfile(profile)
        await loadOwnerProfile()
    }

    func clearOwnerProfile() async throws {
        try await OutBuildSystemClient.clearOwnerProfile()
        await loadOwnerProfile()
    }

    func goToSetup(_ step: SetupStep) {
        SetupProgress().save(step)
        error = nil
        setup = step
    }

    func finishSetup() {
        SetupProgress().save(nil)
        error = nil
        setup = nil
    }

    /// Not saved, so setup still shows at the next launch.
    func hideSetupForSnapshots() { setup = nil }

    /// Opening a project leaves setup. It returns at the next launch unless
    /// this was its last step.
    private func leaveSetup() {
        if setup == .project { SetupProgress().save(nil) }
        setup = nil
    }

    func hideGuide() {
        guard let projectID else { return }
        GuideMemory().setHidden(true, projectID)
        guideHidden = true
        guidePinned = false
        guideStep = nil
    }

    /// Brings back the open project's guide, or setup when none is open.
    func reopenGuide() {
        guard let projectID else { return goToSetup(.welcome) }
        GuideMemory().setHidden(false, projectID)
        guideHidden = false
        guidePinned = true
        showProjectsHub = false
        showProjectSidebar = true
    }

    func showGuideStep(_ step: GuideStep) {
        guideStep = nil
        showInspector = false
        jump(to: .page(step.page))
        // The page has to be on screen before anything can point into it.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if page == step.page { guideStep = step }
        }
    }

    func recordHistoryCheck() {
        guard let projectID, status != nil, !guideCheckedHistory else { return }
        GuideMemory().setCheckedHistory(projectID)
        guideCheckedHistory = true
    }

    /// Drops what only this app keeps about a removed project.
    private func forget(projectID: String) {
        agent.forgetIdentity(in: projectID)
        ProjectPhotos.shared.remove(for: projectID)
        GuideMemory().forget(projectID)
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
        items.append(CommandPaletteItem(id: "cmd:agent", category: "Workspace", title: "OutBuild Agent", subtitle: "Ask about any of your projects", icon: AgentCenter.icon, shortcut: "⇧⌘A", destination: .showAgent))
        items.append(CommandPaletteItem(id: "cmd:add", category: "Workspace", title: "Add Project…", subtitle: "Open a project folder, or set up a new one", icon: "folder.badge.plus", shortcut: "⌘O", destination: .addProject))
        if project != nil {
            items.append(CommandPaletteItem(id: "cmd:refresh", category: "Workspace", title: "Refresh Workspace", subtitle: "Reload full control-plane state", icon: "arrow.clockwise", shortcut: "⌘R", destination: .refresh))
            items.append(CommandPaletteItem(id: "cmd:verify", category: "Workspace", title: "Verify Signed History", subtitle: "Cryptographically verify the event chain", icon: "checkmark.seal", shortcut: "⌘⇧V", destination: .verifyHistory))
            items.append(CommandPaletteItem(id: "cmd:doctor", category: "Workspace", title: "Run Project Doctor", subtitle: "Check integrity, schema, and configuration health", icon: "stethoscope", shortcut: nil, destination: .runDoctor))
            items.append(CommandPaletteItem(id: "cmd:inspector", category: "Workspace", title: "Toggle Inspector", subtitle: "Show or hide technical metadata panel", icon: "sidebar.right", shortcut: "⌘I", destination: .toggleInspector))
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

    /// Opens the chosen folder, or sets it up when it isn't a project yet.
    func addProject() {
        let panel = NSOpenPanel()
        panel.title = "Add Project"
        panel.prompt = "Continue"
        panel.message = "Choose your project's folder. OutBuild opens it, or sets it up if it's new."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let gate = ProjectFolderGate()
        panel.delegate = gate
        let response = withExtendedLifetime(gate) { panel.runModal() }
        guard response == .OK, let folder = panel.url else { return }
        addProject(at: folder)
    }

    func addProject(at folder: URL) {
        error = nil
        switch ProjectFolder.check(folder) {
        case .ready:
            Task { await openInteractive(folder) }
        case .needsSetup:
            activeSheet = .addProject(folder.standardizedFileURL.resolvingSymlinksInPath())
            if ownerProfile == .loading { Task { await loadOwnerProfile() } }
        case .refused(let reason):
            error = reason
        }
    }

    /// Goes back to the project if it is open already.
    func show(_ item: DiscoveredProject) {
        if item.id == project?.path {
            showProjectsHub = false
        } else {
            Task { await openInteractive(item.url) }
        }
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
        leaveSetup()
        // A folder that isn't a project must not stay in the list.
        if projectID != nil || OutBuildSystemClient.inspectPassiveConfig(at: standardized).hasConfig {
            recordRecentProject(standardized)
        }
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

        let allRecords = Array((globalResult?.profiles ?? [:]).values)

        var byPath: [String: (url: URL, projectID: String?, profiles: [GlobalProfileRecord], registered: Bool)] = [:]
        for record in allRecords {
            let url = URL(fileURLWithPath: record.project_root, isDirectory: true)
                .standardizedFileURL.resolvingSymlinksInPath()
            let key = url.path
            var entry = byPath[key] ?? (url: url, projectID: record.project_id, profiles: [], registered: true)
            entry.profiles.append(record)
            if entry.projectID == nil { entry.projectID = record.project_id }
            byPath[key] = entry
        }

        for recent in recentProjects where !Self.isTransientTempPath(recent) {
            let url = recent.standardizedFileURL.resolvingSymlinksInPath()
            if byPath[url.path] == nil {
                byPath[url.path] = (url: url, projectID: nil, profiles: [], registered: false)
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
                isRegistered: item.registered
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
            if let id = item.projectID { forget(projectID: id) }
            notice = "Removed \(item.name) from recent folders."
            return
        }
        do {
            let result = try await OutBuildSystemClient.removeProjectRegistration(projectID: projectID)
            removeRecentProject(item.url)
            forget(projectID: projectID)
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

    /// Claims a task for as long as asked, then starts it.
    func takeTask(id: String, duration: String, worktree: String? = nil) async -> Bool {
        guard await runMutation("Claimed task \(id)", { client in
            try await client.claimTask(id: id, duration: duration, worktree: worktree)
        }) else { return false }
        return await runMutation("Took task \(id)") { client in
            try await client.transitionTask(id: id, verb: "start")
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
        await sign(.invite(id: id, role: role, scopes: scopes, expires: expires))?.invitation
    }

    func withdrawInvitation(id: String) async -> Bool { await runSigned(.withdrawInvitation(id: id)) }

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

    func renameAgent(id: String, displayName: String) async -> Bool { await runSigned(.rename(id: id, to: displayName)) }

    func suspendAgent(id: String) async -> Bool { await runSigned(.suspend(id: id)) }

    func addProvider(name: String, displayName: String, description: String) async -> Bool {
        await runSigned(.addProvider(name: name, displayName: displayName, description: description))
    }

    func retireProvider(name: String, reason: String) async -> Bool { await runSigned(.retireProvider(name: name, reason: reason)) }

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
        forget(projectID: operation.context.projectID)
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
        async let inst = try? client.fetchAgentInstructions()
        async let ver = OutBuildSystemClient.fetchVersion()

        let (d, c, i, v) = await (doc, cfg, inst, ver)
        guard !Task.isCancelled, project == client.project, selectedProfile?.id == client.profile?.id else { return }
        doctorReport = d
        resolvedConfigJSON = c?.prettyPrinted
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

    func createProject(at directory: URL, owner: OwnerProfile, server: TeamServer?, photo: Data?) async {
        guard !busy else { return }
        busy = true
        error = nil
        do {
            // First, so the CLI also records the display name on the owner.
            if ownerProfile == .ready(nil) { try await saveOwnerProfile(owner) }
            try await OutBuildSystemClient.initProject(at: directory, owner: owner.id, server: server)
        } catch {
            self.error = error.localizedDescription
            busy = false
            return
        }
        busy = false
        var photoProblem: String?
        if let photo {
            do {
                guard let id = OutBuildSystemClient.inspectPassiveConfig(at: directory).config?.project_id else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try ProjectPhotos.shared.save(photo, for: id)
            } catch {
                photoProblem = "The project was created, but its photo couldn't be saved. Add it again in Project settings."
            }
        }
        await openInteractive(directory)
        guard error == nil else { return }
        notice = "Created \(directory.lastPathComponent)"
        if let photoProblem { error = photoProblem }
        // The next steps for a new owner. Both can wait: the guide has them too.
        var setUpKey = SigningRequest.elevatedKey(for: currentActor, replacing: false)
        setUpKey.dismissLabel = "Not Now"
        if canMutate {
            promptElevated(setUpKey)
            invitesFirstAgent = elevatedRequest != nil
        }
    }

    func changeProjectPhoto(_ png: Data?) {
        guard let projectID else { return }
        if let png {
            do { try ProjectPhotos.shared.save(png, for: projectID) } catch { self.error = error.localizedDescription }
        } else {
            ProjectPhotos.shared.remove(for: projectID)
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
        case .filterCurrentView(let query):
            searchQuery = query
        case .showProjectsHub:
            searchQuery = ""
            showInspector = false
            showProjectsHub = true
            Task { await refreshKnownProjects() }
        case .showAgent:
            openAgent()
        case .switchProject(let url):
            if project?.path == url.standardizedFileURL.resolvingSymlinksInPath().path {
                showProjectsHub = false
            } else {
                Task { await openInteractive(url) }
            }
        case .section(let sec):
            if let primary = ProjectPage.destinations.first(where: { $0.section == sec }) {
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
        case .addProject:
            addProject()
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
            section = .project
            projectTab = .doctor
            Task { await verify() }
        case .runDoctor:
            showProjectsHub = false
            section = .project
            projectTab = .doctor
            Task { await runDoctor(fix: false) }
        case .toggleInspector:
            showInspector.toggle()
        case .setAppearance(let mode):
            UserDefaults.standard.set(mode.rawValue, forKey: "dev.outbuild.desktop.appearance")
            notice = "Appearance: \(mode.label)"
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
        projectID = standardized.flatMap { OutBuildSystemClient.inspectPassiveConfig(at: $0).config?.project_id }
        guideStep = nil
        guidePinned = false
        guideHidden = projectID.map(GuideMemory().isHidden) ?? false
        guideCheckedHistory = projectID.map(GuideMemory().hasCheckedHistory) ?? false
        invitesFirstAgent = false
        browsingInbox = false
        section = WorkspaceSection(rawValue: UserDefaults.standard.string(forKey: "dev.outbuild.desktop.landing") ?? "") ?? .inbox
        back = []
        forward = []
        workFilter = .active
        documentMode = .docs
        teamTab = .team
        projectTab = .overview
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
        agentInstructionsText = nil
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
