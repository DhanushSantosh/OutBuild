import AppKit
import SwiftUI

enum WorkspaceSection: String, CaseIterable, Identifiable, Hashable {
    case inbox = "Inbox"
    case work = "Work"
    case invocations = "Invocations"
    case documents = "Documents"
    case activity = "Activity"
    case agents = "Agents & Runtimes"
    case approvals = "Approvals"
    case project = "Project"

    var id: Self { self }

    var icon: String {
        switch self {
        case .inbox: return "tray"
        case .work: return "checklist"
        case .invocations: return "bolt.horizontal"
        case .documents: return "doc.text"
        case .activity: return "waveform.path.ecg"
        case .agents: return "cpu"
        case .approvals: return "checkmark.shield"
        case .project: return "slider.horizontal.3"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .inbox: return "1"
        case .work: return "2"
        case .invocations: return "3"
        case .documents: return "4"
        case .activity: return "5"
        case .agents: return "6"
        case .approvals: return "7"
        case .project: return "8"
        }
    }
}

enum WorkspaceSheet: Identifiable, Hashable {
    case composeMessage(replyTo: String? = nil, taskID: String? = nil)
    case createTask
    case lockWorktree
    case requestInvocation(target: String? = nil, taskID: String? = nil)
    case createDocument
    case editDocument(id: String)
    case saveDraft(existingID: String? = nil)
    case registerAgent
    case registerRuntime
    case configureRuntime(id: String)
    case addProvider
    case requestApproval
    case setEnv(key: String? = nil, value: String? = nil)
    case initProject

    var id: String {
        switch self {
        case .composeMessage(let r, let t): return "compose:\(r ?? ""):\(t ?? "")"
        case .createTask: return "createTask"
        case .lockWorktree: return "lockWorktree"
        case .requestInvocation(let tgt, let t): return "requestInvocation:\(tgt ?? ""):\(t ?? "")"
        case .createDocument: return "createDocument"
        case .editDocument(let id): return "editDocument:\(id)"
        case .saveDraft(let id): return "saveDraft:\(id ?? "new")"
        case .registerAgent: return "registerAgent"
        case .registerRuntime: return "registerRuntime"
        case .configureRuntime(let id): return "configureRuntime:\(id)"
        case .addProvider: return "addProvider"
        case .requestApproval: return "requestApproval"
        case .setEnv(let k, _): return "setEnv:\(k ?? "new")"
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
    @Published private(set) var profiles: [LocalProfile] = []
    @Published private(set) var selectedProfile: LocalProfile?
    @Published private(set) var verification: Verification?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var error: String?

    // MARK: - Control-Plane State

    @Published private(set) var detailedTasks: [String: DetailedTask] = [:]
    @Published private(set) var allMessagesMap: [String: InboxMessage] = [:]
    @Published private(set) var inboxMessages: [String: InboxMessage] = [:]
    @Published private(set) var documents: [String: GovernedDocument] = [:]
    @Published private(set) var drafts: [LocalDraft] = []
    @Published private(set) var artifacts: [String: DetailedArtifact] = [:]
    @Published private(set) var invocations: [String: DetailedInvocation] = [:]
    @Published private(set) var invocationDeliveries: [String: DetailedInvocationDelivery] = [:]
    @Published private(set) var invocationPolicies: [String: DetailedInvocationPolicy] = [:]
    @Published private(set) var runtimes: [String: DetailedRuntime] = [:]
    @Published private(set) var providerListings: [String: ProviderListing] = [:]
    @Published private(set) var detailedAgents: [String: DetailedAgent] = [:]
    @Published private(set) var detailedApprovals: [String: DetailedApproval] = [:]
    @Published private(set) var envEntries: [String: DetailedEnvEntry] = [:]
    @Published private(set) var projectSettings: DetailedProjectSettings?
    @Published private(set) var detailedIntegrity: DetailedIntegrity?
    @Published private(set) var historyEntries: [HistoryEntry] = []

    // On-Demand Diagnostics & System State
    @Published private(set) var doctorReport: DoctorReport?
    @Published private(set) var resolvedConfigJSON: String?
    @Published private(set) var upgradePlanJSON: String?
    @Published private(set) var agentInstructionsText: String?
    @Published private(set) var cliVersionString: String = ""
    @Published private(set) var hydratingDetails = false
    @Published private(set) var lastRefreshedAt: Date?
    @Published private(set) var lastReceipt: Receipt?
    @Published private(set) var recentProjects: [URL] = []
    @Published private(set) var knownProjects: [DiscoveredProject] = []
    @Published private(set) var projectProbes: [String: ProjectSummaryProbe] = [:]
    @Published private(set) var loadingProjects = false

    // Live Streams & Managed Processes
    @Published private(set) var watchActive = false
    @Published private(set) var invocationListenActive = false
    @Published private(set) var liveStreamEvents: [LiveStreamEvent] = []
    let processController = ManagedProcessController()

    // Navigation, Selection, Sheets & Inspector
    @Published var showProjectsHub = false
    @Published var section: WorkspaceSection = .inbox
    @Published var searchQuery = ""
    @Published var showInspector = false
    @Published var showCommandPalette = false
    @Published var activeSheet: WorkspaceSheet?
    @Published var elevatedRequest: ElevatedOperationRequest?

    @Published var selectedInboxID: String?
    @Published var selectedTaskID: String?
    @Published var selectedInvocationID: String?
    @Published var selectedDocumentID: String?
    @Published var selectedDraftID: String?
    @Published var selectedArtifactID: String?
    @Published var selectedAgentID: String?
    @Published var selectedRuntimeID: String?
    @Published var selectedProviderID: String?
    @Published var selectedApprovalID: String?
    @Published var selectedHistoryID: String?

    private static let recentProjectsKey = "dev.outbuild.desktop.recentProjects"
    private static let rememberedProfilesKey = "dev.outbuild.desktop.rememberedProfiles"
    private var hydrationGeneration = 0
    private var watchTask: Task<Void, Never>?
    private var invocationListenTask: Task<Void, Never>?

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
        guard !busy, let status, let selectedProfile, status.integrity.verified else { return false }
        return selectedProfile.actor == status.acting_as.actor
            && ["LOCAL", "ONLINE"].contains(status.integrity.connectivity)
    }

    var isReadOnly: Bool {
        selectedProfile == nil
    }

    var currentActor: String {
        selectedProfile?.actor ?? status?.acting_as.actor ?? "OutBuild"
    }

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

    // MARK: - Sorted Projections

    var pendingActionCount: Int {
        actions.values.filter { $0.status == "PENDING" }.count
    }

    var pendingApprovals: [DetailedApproval] {
        allApprovals.filter { $0.status == "PENDING" }
    }

    var openInvocationCount: Int {
        allInvocations.filter { ["QUEUED", "PENDING", "CLAIMED", "RUNNING", "DEFERRED", "WAITING"].contains($0.status.uppercased()) }.count
    }

    var totalAttentionCount: Int {
        pendingActionCount + pendingApprovals.count
    }

    var allInboxEntries: [InboxEntry] {
        var entries: [InboxEntry] = []
        var seenIDs = Set<String>()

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
                needsAttention: pending,
                isUnread: pending,
                date: full?.createdDate,
                taskID: full?.task_id
            ))
        }

        let sourceMessages = inboxMessages.isEmpty ? allMessagesMap : inboxMessages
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
                risk: nil, lease_until: nil, stale_until: nil, handoff_to: nil, offers: nil,
                completed_at: nil, created_at: nil, updated_at: nil, created_sequence: nil,
                updated_sequence: nil, archived: item.archived
            )
        }.sorted { $0.id < $1.id }
    }

    var allInvocations: [DetailedInvocation] {
        invocations.values.sorted { ($0.updated_sequence ?? 0) > ($1.updated_sequence ?? 0) }
    }

    func deliveries(for invocationID: String) -> [DetailedInvocationDelivery] {
        invocationDeliveries.values
            .filter { $0.invocation_id == invocationID }
            .sorted { $0.attempt < $1.attempt }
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

    var allRuntimes: [DetailedRuntime] {
        runtimes.values.sorted { ($0.status == "ONLINE" ? 0 : 1, $0.id) < ($1.status == "ONLINE" ? 0 : 1, $1.id) }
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

    var allEnvEntries: [DetailedEnvEntry] {
        envEntries.values.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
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
            items.append(CommandPaletteItem(id: "act:invoke", category: "Create", title: "Request Invocation", subtitle: "Dispatch a bounded instruction to an agent runtime", icon: "paperplane", shortcut: nil, destination: .requestInvocation))
            items.append(CommandPaletteItem(id: "act:doc", category: "Create", title: "New Governed Document", subtitle: "Author a versioned spec or context document", icon: "doc.badge.plus", shortcut: nil, destination: .createDocument))
            items.append(CommandPaletteItem(id: "act:approval", category: "Create", title: "Request Approval", subtitle: "Create an Orchestrator or Human governance gate", icon: "checkmark.shield", shortcut: nil, destination: .requestApproval))
        }

        // Navigation
        for sec in WorkspaceSection.allCases {
            items.append(CommandPaletteItem(
                id: "nav:\(sec.rawValue)",
                category: "Navigate",
                title: sec.rawValue,
                subtitle: "Switch section",
                icon: sec.icon,
                shortcut: "⌘\(sec.shortcutKey.character)",
                destination: .section(sec)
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

        // Identity Profiles
        if !profiles.isEmpty {
            items.append(CommandPaletteItem(id: "prof:readonly", category: "Identity", title: "Switch to Read-Only", subtitle: "Browse without an active write identity", icon: "eye", shortcut: nil, destination: .profile("")))
            for profile in profiles {
                items.append(CommandPaletteItem(id: "prof:\(profile.id)", category: "Identity", title: "Act as \(profile.actor)", subtitle: profile.name, icon: "key", shortcut: nil, destination: .profile(profile.id)))
            }
        }

        // Live Entities
        for task in allTasks.prefix(25) {
            items.append(CommandPaletteItem(id: "task:\(task.id)", category: "Work", title: task.title, subtitle: "\(task.status) · \(task.owner ?? "Unassigned")", icon: "checklist", shortcut: nil, destination: .task(task.id)))
        }
        for doc in allDocuments.prefix(20) {
            items.append(CommandPaletteItem(id: "doc:\(doc.id)", category: "Documents", title: doc.title, subtitle: "v\(doc.version ?? 1) · \(doc.id)", icon: "doc.text", shortcut: nil, destination: .document(doc.id)))
        }
        for inv in allInvocations.prefix(15) {
            items.append(CommandPaletteItem(id: "inv:\(inv.id)", category: "Invocations", title: inv.instruction, subtitle: "\(inv.target) · \(inv.status)", icon: "bolt.horizontal", shortcut: nil, destination: .invocation(inv.id)))
        }
        for agent in allAgents {
            items.append(CommandPaletteItem(id: "agent:\(agent.id)", category: "Team", title: agent.display_name, subtitle: "\(agent.roleLabel) · \(agent.status)", icon: agent.isHuman ? "person.crop.circle" : "cpu", shortcut: nil, destination: .agent(agent.id)))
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

    /// Strict programmatic entry point — keeps selectedProfile == nil per NativeWorkspaceTests.
    func open(_ selection: URL) async {
        guard !busy else { return }
        stopStreams()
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
        loadingProjects = true
        defer { loadingProjects = false }

        var globalResult = await OutBuildSystemClient.fetchGlobalProfiles()
        let autoRelocated = await autoRelocateMovedProjects(from: globalResult)
        if !autoRelocated.isEmpty {
            globalResult = await OutBuildSystemClient.fetchGlobalProfiles() ?? globalResult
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
            if lhs.id == project?.path { return true }
            if rhs.id == project?.path { return false }
            if lhs.isRegistered != rhs.isRegistered { return lhs.isRegistered }
            if lhs.isDefaultActive != rhs.isDefaultActive { return lhs.isDefaultActive }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        knownProjects = discovered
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
            let wasOpen = project?.standardizedFileURL.resolvingSymlinksInPath().path == item.id
            if wasOpen {
                stopStreams()
                elevatedRequest = nil
                project = nil
                selectedProfile = nil
                profiles = []
                status = nil
                actions = [:]
                verification = nil
                showProjectsHub = true
            }
            await refreshKnownProjects()
            let count = result.profiles_removed.count
            notice = "Removed \(item.name) (\(count) \(count == 1 ? "profile" : "profiles") and saved credentials)."
        } catch {
            self.error = error.localizedDescription
        }
    }

    func selectProfile(_ id: String) async {
        guard !busy else { return }
        stopStreams()
        elevatedRequest = nil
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
            recordOpenedProjectTelemetry(for: client.project, status: stateValue, openActions: openActions)
            hydrateFullControlPlane(using: client)
        } catch {
            self.error = error.localizedDescription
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
                self.invocations = st.invocations ?? [:]
                self.invocationDeliveries = st.invocation_deliveries ?? [:]
                self.invocationPolicies = st.invocation_policies ?? [:]
                self.runtimes = st.agent_runtimes ?? [:]
                self.detailedAgents = st.agents ?? [:]
                self.detailedApprovals = st.approvals ?? [:]
                self.envEntries = st.env ?? [:]
                self.projectSettings = st.project_settings
                self.detailedIntegrity = st.integrity
            }
            self.inboxMessages = bundle.inboxMessages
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
        if selectedInvocationID == nil { selectedInvocationID = allInvocations.first?.id }
        if selectedDocumentID == nil {
            selectedDocumentID = allDocuments.first(where: { $0.id == "project-context" })?.id ?? allDocuments.first?.id
        }
        if selectedDraftID == nil { selectedDraftID = drafts.first?.id }
        if selectedArtifactID == nil { selectedArtifactID = allArtifacts.first?.id }
        if selectedAgentID == nil { selectedAgentID = allAgents.first?.id }
        if selectedRuntimeID == nil { selectedRuntimeID = allRuntimes.first?.id }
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

    func acknowledgeAs(actionID: String, profileID: String) async {
        if selectedProfile?.id != profileID {
            await selectProfile(profileID)
        }
        guard selectedProfile?.id == profileID else { return }
        await acknowledge(actionID)
    }

    // MARK: - Generic Mutation Executor

    private func runMutation(_ label: String, requiresProfile: Bool = true, _ work: (OutBuildClient) async throws -> AnyJSON) async -> Bool {
        guard !busy else { return false }
        guard let client else {
            error = "Open an OutBuild project first."
            return false
        }
        if requiresProfile && !canMutate {
            error = "Select a signing profile in a verified, connected project to perform writes."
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

    func claimTask(id: String, worktree: String? = nil) async -> Bool {
        await runMutation("Claimed task \(id)") { client in
            try await client.claimTask(id: id, worktree: worktree)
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

    // MARK: - Invocations & Policies Parity

    func requestInvocation(to target: String, instruction: String, expectedResult: String, priority: String, consumerMode: String, taskID: String, runtimeID: String, scopes: [String], expiresIn: String) async -> Bool {
        await runMutation("Requested invocation for \(target)") { client in
            try await client.requestInvocation(to: target, instruction: instruction, expectedResult: expectedResult, priority: priority, consumerMode: consumerMode, taskID: taskID, runtimeID: runtimeID, scopes: scopes, expiresIn: expiresIn)
        }
    }

    func transitionInvocation(id: String, verb: String, summary: String = "", reason: String = "", runtimeID: String = "", retryIn: String = "") async -> Bool {
        await runMutation("Invocation \(verb): \(id)") { client in
            try await client.transitionInvocation(id: id, verb: verb, summary: summary, reason: reason, runtimeID: runtimeID, retryIn: retryIn)
        }
    }

    private var invocationRuntimeID: String? {
        guard let actor = selectedProfile?.actor else { return nil }
        let eligible = runtimes.values.filter { $0.agent_id == actor && $0.status == "ONLINE" }
        if let selectedRuntimeID, eligible.contains(where: { $0.id == selectedRuntimeID }) {
            return selectedRuntimeID
        }
        return eligible.count == 1 ? eligible.first?.id : nil
    }

    func claimNextInvocation(runtimeID: String? = nil) async -> Bool {
        guard let runtimeID = runtimeID ?? invocationRuntimeID else {
            error = "Select an online runtime for your profile in Agents & Runtimes."
            return false
        }
        return await runMutation("Checked next invocation") { client in
            try await client.nextInvocation(runtimeID: runtimeID, claim: true)
        }
    }

    func setInvocationPolicy(agentID: String, mode: String, defaultConsumer: String, trustedActors: [String], allowedScopes: [String], requireHuman: Bool) async -> Bool {
        await runMutation("Updated invocation policy for \(agentID)") { client in
            try await client.setInvocationPolicy(agentID: agentID, mode: mode, defaultConsumer: defaultConsumer, trustedActors: trustedActors, allowedScopes: allowedScopes, requireHumanForSensitive: requireHuman)
        }
    }

    // MARK: - Documents, Drafts, Artifacts Parity

    func createDocument(id: String, title: String, body: String, tags: [String], notify: [String]) async -> Bool {
        await runMutation("Created document \(title)") { client in
            try await client.createDocument(id: id, title: title, body: body, tags: tags, notify: notify)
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
        await runMutation("Saved local draft \(id)", requiresProfile: false) { client in
            try await client.saveDraft(id: id, kind: kind, body: body)
        }
    }

    func deleteDraft(id: String) async -> Bool {
        await runMutation("Deleted draft \(id)", requiresProfile: false) { client in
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

    // MARK: - Agents, Runtimes, Providers Parity

    func registerAgent(id: String, displayName: String, provider: String, principalType: String) async -> Bool {
        await runMutation("Registered \(displayName)") { client in
            try await client.registerAgent(id: id, displayName: displayName, provider: provider, principalType: principalType)
        }
    }

    func renameAgent(id: String, displayName: String) async -> Bool {
        await runMutation("Renamed \(id) to \(displayName)") { client in
            try await client.renameAgent(id: id, displayName: displayName)
        }
    }

    func suspendAgent(id: String) async -> Bool {
        await runMutation("Suspended \(id)") { client in
            try await client.suspendAgent(id: id)
        }
    }

    func saveRuntime(id: String, agentID: String?, kind: String, connector: String, reference: String,
                     maxConcurrent: Int, scopes: [String], capabilities: [String]) async -> Bool {
        let action = agentID == nil ? "Configured" : "Registered"
        return await runMutation("\(action) runtime \(id)") { client in
            try await client.saveRuntime(
                id: id, agentID: agentID, kind: kind, connector: connector, reference: reference,
                maxConcurrent: maxConcurrent, scopes: scopes, capabilities: capabilities
            )
        }
    }

    func runtimeOperation(id: String, verb: String, reason: String = "", health: String = "") async -> Bool {
        await runMutation("Runtime \(verb): \(id)") { client in
            try await client.runtimeOperation(id: id, verb: verb, reason: reason, health: health)
        }
    }

    func verifyRuntimeAdapter(adapter: String, executable: String) async -> Bool {
        await runMutation("Verified adapter \(adapter)", requiresProfile: false) { client in
            try await client.verifyRuntimeAdapter(adapter: adapter, executable: executable)
        }
    }

    func addProvider(name: String, displayName: String, description: String) async -> Bool {
        await runMutation("Added provider \(name)") { client in
            try await client.addProvider(name: name, displayName: displayName, description: description)
        }
    }

    func retireProvider(name: String, reason: String) async -> Bool {
        await runMutation("Retired provider \(name)") { client in
            try await client.retireProvider(name: name, reason: reason)
        }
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

    // MARK: - Elevated / Privileged Operations (8 Commands — Safe Local-Signer Flow)

    func promptElevated(title: String, summary: String, impact: String, command: [String], destructive: Bool = false) {
        elevatedRequest = ElevatedOperationRequest(
            title: title,
            summary: summary,
            impact: impact,
            command: command,
            destructive: destructive
        )
    }

    func executeElevatedDirect(_ req: ElevatedOperationRequest) async -> Bool {
        guard elevatedRequest?.id == req.id else { return false }
        let ok = await runMutation("\(req.title) completed") { client in
            try await client.request(req.command)
        }
        if ok { elevatedRequest = nil }
        return ok
    }

    func launchElevatedInTerminal(_ req: ElevatedOperationRequest) async -> Bool {
        guard elevatedRequest?.id == req.id else { return false }
        guard canMutate, let project, let selectedProfile else {
            error = "Select a signing profile in a verified, connected project first."
            return false
        }

        busy = true
        defer { busy = false }
        error = nil
        do {
            try await ManagedProcessController.launchInTerminal(
                project: project, profile: selectedProfile, command: req.command
            )
            notice = "Opened local signer in Terminal"
            elevatedRequest = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    // MARK: - Env, Doctor, Config, Upgrade, Export, Archive, Profiles, Init

    func setEnv(key: String, value: String) async -> Bool {
        await runMutation("Set env \(key)") { client in
            try await client.setEnv(key: key, value: value)
        }
    }

    func deleteEnv(key: String) async -> Bool {
        await runMutation("Deleted env \(key)") { client in
            try await client.deleteEnv(key: key)
        }
    }

    func runDoctor(fix: Bool = false) async {
        guard let client else { return }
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
        doctorReport = d
        resolvedConfigJSON = c?.prettyPrinted
        upgradePlanJSON = u?.prettyPrinted
        agentInstructionsText = i?.instructions
        cliVersionString = v
    }

    func runProjectUpgrade() async -> Bool {
        await runMutation("Project upgrade completed") { client in
            try await client.runProjectUpgrade()
        }
    }

    func archiveProject() async -> Bool {
        await runMutation("Archived completed records") { client in
            try await client.archiveProject()
        }
    }

    func setDefaultCLIProfile(_ name: String) async -> Bool {
        await runMutation("Default CLI profile set to \(name)", requiresProfile: false) { client in
            try await client.useProfile(name: name)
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
            return true
        } catch {
            self.error = error.localizedDescription
            busy = false
            return false
        }
    }

    func filterHistory(actor: String, grep: String, keyFingerprint: String) async {
        guard let client else { return }
        hydratingDetails = true
        defer { hydratingDetails = false }
        do {
            historyEntries = try await client.searchHistory(actor: actor, keyFingerprint: keyFingerprint, grep: grep)
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Live Streams (`watch`, `invocation listen`)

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

    func toggleInvocationListen() {
        if invocationListenActive {
            invocationListenTask?.cancel()
            invocationListenTask = nil
            invocationListenActive = false
            return
        }
        guard let project, let selectedProfile, let runtimeID = invocationRuntimeID else {
            error = "Select a profile and one of its online runtimes before listening."
            return
        }
        invocationListenActive = true
        invocationListenTask = Task {
            let stream = OutBuildStreamClient.streamLines(
                project: project, profile: selectedProfile,
                command: ["invocation", "listen", "--runtime", runtimeID, "--wait", "10s", "--claim=false"]
            )
            do {
                for try await line in stream {
                    if Task.isCancelled { break }
                    self.liveStreamEvents.insert(LiveStreamEvent(timestamp: Date(), stream: "invocation", line: line), at: 0)
                    if self.liveStreamEvents.count > 200 { self.liveStreamEvents.removeLast() }
                    await self.refresh()
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { self.invocationListenActive = false }
        }
    }

    func stopStreams() {
        watchTask?.cancel()
        watchTask = nil
        watchActive = false
        invocationListenTask?.cancel()
        invocationListenTask = nil
        invocationListenActive = false
        processController.stopAll()
    }

    // MARK: - Navigation & Utilities

    func jump(to destination: CommandDestination) {
        switch destination {
        case .showProjectsHub:
            showProjectsHub = true
            Task { await refreshKnownProjects() }
        case .switchProject(let url):
            Task { await openInteractive(url) }
        case .section(let sec):
            showProjectsHub = false
            section = sec
        case .inbox(let id):
            showProjectsHub = false
            section = .inbox
            selectedInboxID = id
        case .task(let id):
            showProjectsHub = false
            section = .work
            selectedTaskID = id
        case .invocation(let id):
            showProjectsHub = false
            section = .invocations
            selectedInvocationID = id
        case .document(let id):
            showProjectsHub = false
            section = .documents
            selectedDocumentID = id
        case .agent(let id):
            showProjectsHub = false
            section = .agents
            selectedAgentID = id
        case .runtime(let id):
            showProjectsHub = false
            section = .agents
            selectedRuntimeID = id
        case .approval(let id):
            showProjectsHub = false
            section = .approvals
            selectedApprovalID = id
        case .profile(let id):
            Task { await selectProfile(id) }
        case .composeMessage:
            activeSheet = .composeMessage()
        case .createTask:
            activeSheet = .createTask
        case .requestInvocation:
            activeSheet = .requestInvocation()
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

    private func resetProjectState(for standardized: URL) {
        project = standardized
        selectedProfile = nil
        status = nil
        actions = [:]
        profiles = []
        verification = nil
        detailedTasks = [:]
        allMessagesMap = [:]
        inboxMessages = [:]
        documents = [:]
        drafts = []
        artifacts = [:]
        invocations = [:]
        invocationDeliveries = [:]
        invocationPolicies = [:]
        runtimes = [:]
        providerListings = [:]
        detailedAgents = [:]
        detailedApprovals = [:]
        envEntries = [:]
        projectSettings = nil
        detailedIntegrity = nil
        historyEntries = []
        liveStreamEvents = []
        doctorReport = nil
        resolvedConfigJSON = nil
        upgradePlanJSON = nil
        agentInstructionsText = nil
        lastReceipt = nil
        elevatedRequest = nil
        selectedInboxID = nil
        selectedTaskID = nil
        selectedInvocationID = nil
        selectedDocumentID = nil
        selectedDraftID = nil
        selectedArtifactID = nil
        selectedAgentID = nil
        selectedRuntimeID = nil
        selectedProviderID = nil
        selectedApprovalID = nil
        selectedHistoryID = nil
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

    private func rememberedProfileID(for url: URL) -> String? {
        let dict = UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String] ?? [:]
        return dict[url.path]
    }

    private func rememberProfileID(_ id: String?, for url: URL) {
        var dict = UserDefaults.standard.dictionary(forKey: Self.rememberedProfilesKey) as? [String: String] ?? [:]
        if let id, !id.isEmpty {
            dict[url.path] = id
        } else {
            dict.removeValue(forKey: url.path)
        }
        UserDefaults.standard.set(dict, forKey: Self.rememberedProfilesKey)
    }
}
