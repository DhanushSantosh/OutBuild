import AppKit
import SwiftUI

struct IndexedAction: Identifiable, Hashable {
    let id: String
    let subject: String
    let from: String
    let status: String
}

struct IndexedAgent: Identifiable, Hashable {
    let id: String
    let displayName: String
    let status: String
}

enum InspectorSelection: Hashable {
    case action(String)
    case work(String)
    case approval(String)
    case agent(String)
}

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var project: URL?
    @Published private(set) var status: ProjectStatus?
    @Published private(set) var actions: [String: OpenAction] = [:]
    @Published private(set) var profiles: [LocalProfile] = []
    @Published private(set) var selectedProfile: LocalProfile?
    @Published private(set) var verification: Verification?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var error: String?
    @Published private(set) var lastRefreshedAt: Date?
    @Published private(set) var lastReceipt: Receipt?
    @Published private(set) var recentProjects: [URL] = []

    @Published var searchQuery = ""
    @Published var inspectorSelection: InspectorSelection?

    private static let recentProjectsKey = "dev.outbuild.desktop.recentProjects"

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

    // MARK: - Sorted Projections

    var sortedActions: [IndexedAction] {
        actions
            .map { IndexedAction(id: $0.key, subject: $0.value.subject, from: $0.value.from, status: $0.value.status) }
            .sorted { lhs, rhs in
                if lhs.status != rhs.status {
                    return lhs.status == "PENDING"
                }
                return lhs.id < rhs.id
            }
    }

    var pendingActionCount: Int {
        actions.values.filter { $0.status == "PENDING" }.count
    }

    var sortedTasks: [WorkItem] {
        guard let status else { return [] }
        return status.tasks.values
            .filter { !$0.archived }
            .sorted { lhs, rhs in
                let lp = taskRank(lhs.status)
                let rp = taskRank(rhs.status)
                if lp != rp { return lp < rp }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    var activeWorkCount: Int {
        sortedTasks.filter { $0.status == "IN_PROGRESS" || $0.status == "REVIEW" || $0.status == "OPEN" || $0.status == "OFFERED" }.count
    }

    var sortedApprovals: [Approval] {
        guard let status else { return [] }
        return status.approvals.values.sorted { lhs, rhs in
            if lhs.status != rhs.status { return lhs.status == "PENDING" }
            return lhs.id < rhs.id
        }
    }

    var pendingApprovals: [Approval] {
        sortedApprovals.filter { $0.status == "PENDING" }
    }

    var sortedAgents: [IndexedAgent] {
        guard let status else { return [] }
        return status.agents
            .map { IndexedAgent(id: $0.key, displayName: $0.value.display_name, status: $0.value.status) }
            .sorted { lhs, rhs in
                if lhs.status != rhs.status { return lhs.status == "ACTIVE" }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
    }

    private func taskRank(_ status: String) -> Int {
        switch status.uppercased() {
        case "IN_PROGRESS": return 0
        case "REVIEW": return 1
        case "OFFERED": return 2
        case "BLOCKED": return 3
        case "OPEN": return 4
        case "COMPLETED": return 5
        default: return 6
        }
    }

    // MARK: - Project & Profile Lifecycle

    func chooseProject() {
        let dialog = NSOpenPanel()
        dialog.title = "Open an OutBuild Project"
        dialog.prompt = "Open Project"
        dialog.message = "Select a local directory initialized with OutBuild (.outbuild-project)."
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.allowsMultipleSelection = false
        guard dialog.runModal() == .OK, let selection = dialog.url else { return }
        Task { await open(selection) }
    }

    func open(_ selection: URL) async {
        guard !busy else { return }
        let standardized = selection.standardizedFileURL.resolvingSymlinksInPath()
        project = standardized
        status = nil
        actions = [:]
        profiles = []
        selectedProfile = nil
        verification = nil
        notice = nil
        lastReceipt = nil
        inspectorSelection = nil
        recordRecentProject(standardized)
        await refresh()
    }

    func selectProfile(_ id: String) async {
        guard !busy else { return }
        selectedProfile = profiles.first { $0.id == id }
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
        } catch {
            self.error = error.localizedDescription
            status = nil
            actions = [:]
        }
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
                notice = "Verified \(v.events) signed events at head \(String(v.head.prefix(12)))."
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
            notice = "Acknowledged by \(receipt.actor) at event #\(receipt.sequence)."
            busy = false
            await refresh()
        } catch {
            self.error = error.localizedDescription
            busy = false
        }
    }

    // MARK: - macOS System Utilities

    func revealProjectInFinder() {
        guard let project else { return }
        NSWorkspace.shared.activateFileViewerSelecting([project])
    }

    func copyToClipboard(_ value: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        notice = "Copied \(label) to clipboard."
    }

    func dismissNotice() {
        notice = nil
    }

    func dismissError() {
        error = nil
    }

    func clearRecentProjects() {
        recentProjects = []
        UserDefaults.standard.removeObject(forKey: Self.recentProjectsKey)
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
        if updated.count > 8 {
            updated = Array(updated.prefix(8))
        }
        recentProjects = updated
        UserDefaults.standard.set(updated.map(\.path), forKey: Self.recentProjectsKey)
    }
}
