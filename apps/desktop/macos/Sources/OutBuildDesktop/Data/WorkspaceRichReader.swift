import Foundation

/// Frontend read-enrichment extension over Codex's untouched OutBuildClient.
/// Every fetch degrades cleanly to empty collections if run against minimal test mocks or older CLIs.
extension OutBuildClient {
    struct RichWorkspaceBundle: Sendable {
        var tasks: [String: DetailedTask] = [:]
        var inboxMessages: [String: InboxMessage] = [:]
        var documents: [String: GovernedDocument] = [:]
        var agents: [String: DetailedAgent] = [:]
        var approvals: [String: DetailedApproval] = [:]
        var history: [HistoryEntry] = []
    }

    func fetchRichBundle() async -> RichWorkspaceBundle {
        async let tasks = tryRequest([String: DetailedTask].self, ["task", "list"], fallback: [:])
        async let messages = tryRequest([String: InboxMessage].self, ["message", "inbox"], fallback: [:])
        async let docs = tryRequest([String: GovernedDocument].self, ["document", "list"], fallback: [:])
        async let agents = tryRequest([String: DetailedAgent].self, ["agent", "list"], fallback: [:])
        async let approvals = tryRequest([String: DetailedApproval].self, ["approval", "list"], fallback: [:])
        async let historyPage = tryRequest(SignedHistoryPage.self, ["history", "--all"], fallback: SignedHistoryPage(items: []))

        let (t, m, d, a, ap, hp) = await (tasks, messages, docs, agents, approvals, historyPage)
        let newestHistory = Array((hp.items ?? []).sorted { $0.event.sequence > $1.event.sequence }.prefix(120))
        return RichWorkspaceBundle(
            tasks: t,
            inboxMessages: m,
            documents: d,
            agents: a,
            approvals: ap,
            history: newestHistory
        )
    }

    private func tryRequest<T: Decodable & Sendable>(_ type: T.Type, _ command: [String], fallback: T) async -> T {
        do {
            return try await request(command)
        } catch {
            return fallback
        }
    }
}
