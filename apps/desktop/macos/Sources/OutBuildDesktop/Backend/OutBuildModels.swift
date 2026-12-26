import Foundation

// MARK: - Generic JSON Value (for receipts, draft bodies, raw event payloads, and dynamic CLI output)

enum AnyJSON: Decodable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: AnyJSON])
    case array([AnyJSON])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([AnyJSON].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: AnyJSON].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    var prettyPrinted: String {
        func toFoundation(_ value: AnyJSON) -> Any {
            switch value {
            case .string(let s): return s
            case .number(let n): return n
            case .bool(let b): return b
            case .object(let o): return o.mapValues(toFoundation)
            case .array(let a): return a.map(toFoundation)
            case .null: return NSNull()
            }
        }
        if case .string(let s) = self { return s }
        if case .null = self { return "null" }
        let obj = toFoundation(self)
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: self)
        }
        return text
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var intValue: Int? {
        if case .number(let n) = self { return Int(n) }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    subscript(key: String) -> AnyJSON? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }
}

// MARK: - Complete Project State Snapshot (decoded from `outbuild status --json`)

struct FullProjectState: Decodable, Sendable {
    let agents: [String: DetailedAgent]?
    let tasks: [String: DetailedTask]?
    let messages: [String: InboxMessage]?
    let approvals: [String: DetailedApproval]?
    let documents: [String: GovernedDocument]?
    let artifacts: [String: DetailedArtifact]?
    let providers: [String: DetailedProvider]?
    let project_settings: DetailedProjectSettings?
    let integrity: DetailedIntegrity?
    let grants: [String: AgentGrant]?
}

struct DetailedIntegrity: Decodable, Hashable, Sendable {
    let verified: Bool?
    let event_count: Int?
    let head: String?
    let remote: String?
    let sync_state: String?
    let consistency: String?
    let server_sequence: UInt64?
    let cache_sequence: UInt64?
    let connectivity: String?
}

struct DetailedProjectSettings: Decodable, Hashable, Sendable {
    let default_lease: String?
    let stale_grace: String?
    let active_retention: String?
    let summary_limit: Int?
    let artifact_limit_bytes: Int64?
    let require_review: Bool?
    let updated_by: String?
    let updated_at: String?
}

// MARK: - Domain Entities

struct TaskOffer: Decodable, Hashable, Sendable, Identifiable {
    let id: String
    let to: String
    let expires_at: String?
    let status: String
}

struct DetailedTask: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String?
    let status: String
    let owner: String?
    let repository: String?
    let branch: String?
    let worktree: String?
    let resources: [String]?
    let external_ref: String?
    let risk: String?
    let lease_until: String?
    let stale_until: String?
    let reviewer: String?
    let handoff_to: String?
    let offers: [TaskOffer]?
    let completed_at: String?
    let created_at: String?
    let updated_at: String?
    let created_sequence: UInt64?
    let updated_sequence: UInt64?
    let archived: Bool?

    var isArchived: Bool { archived ?? false }
    var declaredResources: [String] { resources ?? [] }
    var offerList: [TaskOffer] { offers ?? [] }
    var cleanSummary: String { (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    var activeLeaseDate: Date? {
        guard let raw = lease_until, !raw.hasPrefix("0001-") else { return nil }
        return OutBuildDates.parse(raw)
    }

    var updatedDate: Date? { updated_at.flatMap(OutBuildDates.parse) }
    var createdDate: Date? { created_at.flatMap(OutBuildDates.parse) }

    /// Nobody holds the task, or its holder let the lease lapse.
    func canTake(at now: Date = Date()) -> Bool {
        guard !isArchived else { return false }
        if ["OPEN", "OFFERED"].contains(status) { return true }
        guard ["CLAIMED", "IN_PROGRESS", "BLOCKED"].contains(status) else { return false }
        let deadline = [stale_until, lease_until].compactMap { $0 }.first { !$0.hasPrefix("0001-") }
        return deadline.flatMap(OutBuildDates.parse).map { now >= $0 } ?? false
    }

    var canRelease: Bool {
        !isArchived && ["CLAIMED", "IN_PROGRESS", "BLOCKED", "REVIEW"].contains(status)
    }
}

struct MessageRecipient: Decodable, Hashable, Sendable {
    let principal: String
    let status: String
    let at: String?
}

struct InboxMessage: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let kind: String
    let from: String
    let to: [String]?
    let subject: String
    let body: String?
    let status: String
    let task_id: String?
    let recipients: [MessageRecipient]?
    let created_at: String?
    let updated_at: String?
    let created_sequence: UInt64?
    let updated_sequence: UInt64?

    var recipientList: [MessageRecipient] { recipients ?? [] }
    var createdDate: Date? { created_at.flatMap(OutBuildDates.parse) }
    var updatedDate: Date? { updated_at.flatMap(OutBuildDates.parse) }
    var cleanBody: String { (body ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    func recipientStatus(for actor: String) -> String {
        recipientList.first(where: { $0.principal == actor })?.status ?? status
    }
}

struct GovernedDocument: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let body: String?
    let status: String?
    let version: Int?
    let author: String?
    let tags: [String]?
    let supersedes: String?
    let created_at: String?
    let updated_at: String?
    let created_sequence: UInt64?
    let updated_sequence: UInt64?

    var cleanBody: String { body ?? "" }
    var tagList: [String] { tags ?? [] }
    var updatedDate: Date? { updated_at.flatMap(OutBuildDates.parse) }
}

struct LocalDraft: Decodable, Identifiable, Hashable, Sendable {
    let project_id: String?
    let id: String
    let kind: String
    let body: AnyJSON?
    let created_at: String?
    let updated_at: String?

    var updatedDate: Date? { updated_at.flatMap(OutBuildDates.parse) }

    var editableText: String {
        if let content = body?["content"]?.stringValue {
            return content
        }
        return body?.prettyPrinted ?? ""
    }
}

struct DraftListResult: Decodable, Sendable {
    let drafts: [LocalDraft]?
    let authoritative: Bool?
}

struct DetailedArtifact: Decodable, Identifiable, Hashable, Sendable {
    let sha256: String
    let size: Int64
    let name: String
    let media_type: String
    let storage: String?
    let created_at: String?
    let created_sequence: UInt64?

    var id: String { sha256 }
    var createdDate: Date? { created_at.flatMap(OutBuildDates.parse) }
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct DeliveryEvidence: Decodable, Hashable, Sendable {
    let stage: String
    let at: String?
}

struct InteractiveSessionState: Decodable, Hashable, Sendable {
    let local: Bool?
    let alive: Bool?
    let busy: Bool?
    let socket_path: String?
}

struct DetailedProvider: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let display_name: String?
    let description: String?
    let status: String
    let added_by: String?
    let retired_by: String?
    let retire_reason: String?
    let created_at: String?
    let updated_at: String?

    var id: String { name }
}

struct ProviderListing: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let display_name: String?
    let description: String?
    let status: String
    let built_in: Bool?
    let active_agents: [String]?
    let added_by: String?
    let retired_by: String?
    let retire_reason: String?
    let created_at: String?
    let updated_at: String?

    var id: String { name }
    var isBuiltIn: Bool { built_in ?? false }
    var agentList: [String] { active_agents ?? [] }
}

struct DetailedAgent: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let display_name: String
    let status: String
    let role: String?
    let principal_type: String?
    let public_key: String?
    let key_fingerprint: String?
    let elevated_key_fingerprint: String?
    let scopes: [String]?
    let capabilities: [String]?
    let created_at: String?
    let updated_at: String?

    var displayLabel: String {
        let name = display_name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? id : name
    }

    var isHuman: Bool { (principal_type ?? "").uppercased() == "HUMAN" }
    var scopeList: [String] { scopes ?? [] }
    var capabilityList: [String] { capabilities ?? [] }
    var roleLabel: String { role ?? "MEMBER" }
}

/// What `outbuild update --check` reports.
struct CLIRelease: Decodable, Equatable, Sendable {
    let current: String
    let latest: String
    let channel: String
    let update_available: Bool
}

/// What upgrading one project would change. `digest` covers all of it, and is
/// what the person's approval is sent as.
struct ProjectUpgradePlan: Decodable, Equatable, Sendable {
    struct Change: Decodable, Equatable, Sendable {
        let component: String
        let from: String
        let to: String
        let operation: String
        let automatic: Bool

        var title: String { operation.prefix(1).uppercased() + operation.dropFirst() }
        var detail: String {
            let name = component.replacingOccurrences(of: "_", with: " ")
            let values = [from, to].filter { !$0.isEmpty }.joined(separator: " → ")
            return values.isEmpty ? name : "\(name): \(values)"
        }
    }
    let project_id: String
    let target_build_id: String
    let requires_confirmation: Bool
    let digest: String
    let actions: [Change]?
    let interrupted: Bool

    var changes: [Change] { actions ?? [] }
    var isPending: Bool { !changes.isEmpty || interrupted }
}

/// An invitation the owner issued. Only one that is unused and in date still
/// admits its agent.
struct AgentGrant: Decodable, Identifiable, Hashable, Sendable {
    let agent_id: String
    let role: String
    let scopes: [String]?
    let expires_at: String
    let status: String

    var id: String { agent_id }
    var expiresDate: Date? { OutBuildDates.parse(expires_at) }

    func isUsable(at now: Date = Date()) -> Bool {
        status == "ISSUED" && (expiresDate ?? .distantPast) > now
    }
}

/// The result of inviting an agent. `env` holds the only copy of its token.
struct AgentInvitation: Decodable, Equatable, Sendable {
    let agent_id: String
    let role: String
    let expires_at: String
    let env: [String]

    var expiresDate: Date? { OutBuildDates.parse(expires_at) }
    var launchLine: String { "export " + env.joined(separator: " ") }
}

struct AgentSkill: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let version: String
    let description: String

    var id: String { name }
    /// "outbuild-task-handoff" reads as "Task handoff".
    var title: String {
        let words = name.replacingOccurrences(of: "outbuild-", with: "").replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// A SKILL.md without the metadata block at its top.
    static func instructions(in file: String) -> String {
        guard file.hasPrefix("---\n"), let end = file.range(of: "\n---\n") else { return file }
        return file[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct DetailedApproval: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let tier: String
    let action: String
    let subject: String?
    let subject_digest: String?
    let reason: String?
    let status: String
    let requester: String?
    let approver: String?
    let affected: [String]?
    let expires_at: String?
    let created_at: String?
    let updated_at: String?
    let created_sequence: UInt64?
    let updated_sequence: UInt64?

    var expiresDate: Date? { expires_at.flatMap(OutBuildDates.parse) }
    var createdDate: Date? { created_at.flatMap(OutBuildDates.parse) }
    var affectedList: [String] { affected ?? [] }
}

struct SignedHistoryPage: Decodable, Sendable {
    let items: [HistoryEntry]?
    let next_cursor: String?
}

struct HistoryEntry: Decodable, Identifiable, Hashable, Sendable {
    struct Event: Decodable, Hashable, Sendable {
        let project_id: String?
        let sequence: UInt64
        let id: String
        let time: String?
        let actor: String
        let actor_key_fingerprint: String?
        let type: String
        let entity_id: String?
        let payload: AnyJSON?
        let hash: String?
        let idempotency_key: String?
    }

    struct AuthorityReceipt: Decodable, Hashable, Sendable {
        let committed_at: String?
        let key_fingerprint: String?
        let signature: String?
    }

    let event: Event
    let receipt: AuthorityReceipt?

    func belongs(to task: String, messages: Set<String>) -> Bool {
        guard !task.isEmpty, let id = event.entity_id else { return false }
        return (event.type.hasPrefix("task.") && id == task)
            || (event.type.hasPrefix("message.") && messages.contains(id))
    }

    var id: String { event.id }
    var date: Date? { event.time.flatMap(OutBuildDates.parse) }
}

struct DoctorFinding: Decodable, Identifiable, Hashable, Sendable {
    let code: String
    let severity: String
    let message: String
    let guidance: String?
    let fixable: Bool?

    var id: String { "\(code)-\(message)" }
}

struct DoctorReport: Decodable, Hashable, Sendable {
    let integrity: Bool?
    let integrity_error: String?
    let schema_version: String?
    let binary_version: String?
    let binary_build_id: String?
    let runtime_mode: String?
    let authority_url: String?
    let database: String?
    let healthy: Bool?
    let fixable: Int?
    let findings: [DoctorFinding]?
    let fixed: [String]?
    let fix_errors: [String]?
}

struct VersionInfo: Decodable, Hashable, Sendable {
    let version: String?
    let build_id: String?
    let schema_version: String?
    let protocol_version: String?
    let commit: String?
}

struct AgentInstructionsPayload: Decodable, Sendable {
    let instructions: String
    let binary: String?
}

// MARK: - Global Multi-Project Discovery Models (`outbuild profile list --json`)

struct GlobalProfileRecord: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let project_id: String?
    let actor: String
    let project_root: String

    var id: String { name }

    var asLocalProfile: LocalProfile {
        LocalProfile(name: name, actor: actor, project_root: project_root)
    }
}

struct GlobalProfilesResult: Decodable, Sendable {
    let active: String?
    let profiles: [String: GlobalProfileRecord]?
}

/// Passive read-only subset of `<project>/.outbuild/config.json`.
/// Read directly from disk so unopened folders never launch daemons or trigger migrations.
struct PassiveProjectConfig: Decodable, Hashable, Sendable {
    let runtime_mode: String?
    let authority_url: String?
    let project_id: String?
    let owner: String?
    let schema_version: String?
}

struct DiscoveredProject: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let name: String
    let projectID: String?
    let profiles: [GlobalProfileRecord]
    let existsOnDisk: Bool
    let hasOutBuildConfig: Bool
    let runtimeMode: String?
    let authorityURL: String?
    let owner: String?
    let schemaVersion: String?
    let isRegistered: Bool
    let isDefaultActive: Bool

    var compactPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if url.path.hasPrefix(home) {
            return "~" + url.path.dropFirst(home.count)
        }
        return url.path
    }

    var runtimeModeLabel: String? {
        guard let raw = runtimeMode?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw.prefix(1).uppercased() + raw.dropFirst().lowercased()
    }

    var authorityHost: String? {
        guard let raw = authorityURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let parsed = URL(string: raw),
              let host = parsed.host,
              !host.isEmpty else {
            return nil
        }
        return host
    }

    var monogram: String { Self.makeMonogram(from: name) }

    static func makeMonogram(from name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        if words.count >= 2 {
            return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
        }
        let clean = words.first.map(String.init) ?? name
        if let first = clean.first,
           let interiorUpper = clean.dropFirst().first(where: { $0.isUppercase }) {
            return String([first, interiorUpper]).uppercased()
        }
        return String(clean.prefix(2)).uppercased()
    }
}

/// Cached live telemetry populated strictly when a project is explicitly opened by the user.
struct ProjectSummaryProbe: Hashable, Sendable {
    let verified: Bool
    let connectivity: String
    let eventCount: UInt64
    let openActionCount: Int
    let pendingApprovalCount: Int
    let activeTaskCount: Int
    let agentCount: Int
    let errorMessage: String?

    var attentionCount: Int { openActionCount + pendingApprovalCount }

    var isOffline: Bool {
        if errorMessage != nil { return true }
        let normalized = connectivity.uppercased()
        return normalized == "OFFLINE" || normalized == "UNREACHABLE"
    }
}

struct RelocateProjectResult: Decodable, Sendable {
    let project_id: String
    let project_root: String
    let profiles_updated: [String]
}

struct RemoveProjectResult: Decodable, Sendable {
    let project_id: String
    let profiles_removed: [String]
    let keyring_removed: [String]?
    let warnings: [String]?
}

// MARK: - Unified UI Projections

enum InboxItemKind: Hashable {
    case review(id: String)
    case action(id: String)
    case message(id: String)
    case approval(id: String)
}

struct InboxEntry: Identifiable, Hashable {
    let id: String
    let target: InboxItemKind
    let kind: String
    let title: String
    let sender: String
    let preview: String
    let status: String
    let needsAttention: Bool
    let isUnread: Bool
    let date: Date?
    let taskID: String?
}

struct ManagedProcessEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let commandDisplay: String
    var running: Bool
    var exitCode: Int32?
    var logs: [String]
}

struct LiveStreamEvent: Identifiable, Hashable {
    let id = UUID()
    let timestamp: Date
    let stream: String
    let line: String
}

enum GlobalSearchScope: String, CaseIterable {
    case all = "All"
    case cli = "CLI Commands"
    case currentView = "This View"
}

enum CommandDestination: Hashable {
    case cliCommand(CatalogCommand)
    case filterCurrentView(String)
    case showProjectsHub
    case switchProject(URL)
    case page(ProjectPage)
    case section(WorkspaceSection)
    case inbox(String)
    case task(String)
    case document(String)
    case agent(String)
    case approval(String)
    case composeMessage
    case createTask
    case createDocument
    case requestApproval
    case openProject
    case initProject
    case revealInFinder
    case refresh
    case verifyHistory
    case runDoctor
    case toggleInspector
    case launchTUI
    case setAppearance(OutBuildTheme.AppearancePreference)
}

struct CommandPaletteItem: Identifiable, Hashable {
    let id: String
    let category: String
    let title: String
    let subtitle: String
    let icon: String
    let shortcut: String?
    let destination: CommandDestination
}

// MARK: - ISO-8601 Date Parsing & Formatting

enum OutBuildDates {
    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) private static let standardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    nonisolated(unsafe) private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    static func parse(_ raw: String) -> Date? {
        fractionalFormatter.date(from: raw) ?? standardFormatter.date(from: raw)
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "—" }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func shortStamp(_ date: Date?) -> String {
        guard let date else { return "—" }
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "now" }
        if interval < 3600 { return "\(Int(interval / 60))m" }
        if interval < 86400 { return "\(Int(interval / 3600))h" }
        if interval < 86400 * 30 { return "\(Int(interval / 86400))d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

extension DetailedTask {
    func requiresReview(by actor: String) -> Bool {
        !isArchived && status == "REVIEW" && reviewer == actor
    }
}
