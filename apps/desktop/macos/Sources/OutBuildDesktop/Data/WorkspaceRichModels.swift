import Foundation

// MARK: - Rich Read Models (Decoded from versioned outbuild/v1 CLI JSON)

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
    let created_at: String?
    let updated_at: String?
    let created_sequence: UInt64?
    let updated_sequence: UInt64?
    let archived: Bool?

    var isArchived: Bool { archived ?? false }
    var declaredResources: [String] { resources ?? [] }
    var cleanSummary: String { (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    var activeLeaseDate: Date? {
        guard let raw = lease_until, !raw.hasPrefix("0001-") else { return nil }
        return OutBuildDates.parse(raw)
    }

    var updatedDate: Date? {
        updated_at.flatMap(OutBuildDates.parse)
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
    let created_at: String?
    let updated_at: String?
    let created_sequence: UInt64?
    let updated_sequence: UInt64?

    var cleanBody: String { body ?? "" }
    var tagList: [String] { tags ?? [] }
    var updatedDate: Date? { updated_at.flatMap(OutBuildDates.parse) }
}

struct DetailedAgent: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let display_name: String
    let status: String
    let role: String?
    let principal_type: String?
    let key_fingerprint: String?
    let elevated_key_fingerprint: String?
    let scopes: [String]?
    let capabilities: [String]?
    let created_at: String?
    let updated_at: String?

    var isHuman: Bool { (principal_type ?? "").uppercased() == "HUMAN" }
    var scopeList: [String] { scopes ?? [] }
    var capabilityList: [String] { capabilities ?? [] }
    var roleLabel: String { role ?? "MEMBER" }
}

struct DetailedApproval: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let tier: String
    let action: String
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
        let hash: String?
    }

    struct AuthorityReceipt: Decodable, Hashable, Sendable {
        let committed_at: String?
        let key_fingerprint: String?
        let signature: String?
    }

    let event: Event
    let receipt: AuthorityReceipt?

    var id: String { event.id }
    var date: Date? { event.time.flatMap(OutBuildDates.parse) }
}

// MARK: - Unified Inbox Item Projection

enum InboxItemKind: Hashable {
    case action(id: String)
    case message(id: String)
    case approval(id: String)
}

struct InboxEntry: Identifiable, Hashable {
    let id: String
    let target: InboxItemKind
    let badge: String
    let title: String
    let sender: String
    let preview: String
    let status: String
    let needsAttention: Bool
    let date: Date?
    let taskID: String?
}

// MARK: - Unified Command Palette Item

enum CommandDestination: Hashable {
    case section(WorkspaceSection)
    case inbox(String)
    case task(String)
    case document(String)
    case agent(String)
    case approval(String)
    case profile(String)
    case openProject
    case revealInFinder
    case refresh
    case verifyHistory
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
}
