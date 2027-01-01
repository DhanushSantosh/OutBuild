import Foundation

/// What the agent asks the person: one change, a plan of several, or a question.
/// It is kept with the chat. What would run is not: that lives only while the
/// reply waits (RFC 0056).
struct AgentCard: Codable, Equatable {
    struct Row: Codable, Equatable {
        let label: String
        let value: String
        var was: String?

        init(_ label: String, _ value: String, was: String? = nil) { (self.label, self.value, self.was) = (label, value, was) }
    }

    struct Line: Codable, Equatable {
        enum Mark: String, Codable { case same, added, removed, gap }
        var text: String
        var mark = Mark.same

        /// The lines that differ, with one line around them so they can be placed.
        static func changes(from old: String, to new: String) -> [Line] {
            let before = old.components(separatedBy: "\n"), after = new.components(separatedBy: "\n")
            var removed: [Int: String] = [:], added: Set<Int> = []
            for change in after.difference(from: before) {
                switch change {
                case .remove(let offset, let text, _): removed[offset] = text
                case .insert(let offset, _, _): added.insert(offset)
                }
            }
            var lines: [Line] = [], index = 0
            for (place, text) in after.enumerated() {
                while let gone = removed[index] { lines.append(.init(text: gone, mark: .removed)); index += 1 }
                if added.contains(place) { lines.append(.init(text: text, mark: .added)) } else { lines.append(.init(text: text)); index += 1 }
            }
            while let gone = removed[index] { lines.append(.init(text: gone, mark: .removed)); index += 1 }
            let near = lines.indices.filter { place in
                lines[max(0, place - 1)...min(lines.count - 1, place + 1)].contains { $0.mark != .same }
            }
            return near.enumerated().flatMap { order, place in
                (order > 0 && near[order - 1] != place - 1 ? [Line(text: "", mark: .gap)] : []) + [lines[place]]
            }
        }
    }

    /// What a change is about, for a link to it.
    struct Item: Codable, Equatable, Sendable {
        let kind: AgentLink.Kind
        var id: String?
    }

    enum State: String, Codable {
        case waiting, running, done, declined, failed
        /// The project changed after the card was made, so nothing ran.
        case changed
        /// An earlier step didn't work.
        case skipped
        /// The reply ended first.
        case unanswered
        /// The app's own window is open, and the person finishes there.
        case opened
    }

    struct Step: Codable, Identifiable, Equatable {
        let id: String
        let action: AgentAction
        let projectID: String
        let projectName: String
        /// The ID it will be signed with.
        let signer: String
        let title: String
        var rows: [Row]
        var text: [Line]
        var impact: String?
        var item: Item?
        var state = State.waiting
        var result: String?

        var isSettled: Bool { state != .waiting && state != .running }
        var link: URL? {
            guard state == .done, let item, let id = item.id else { return nil }
            return AgentLink.url(item.kind, project: projectID, item: id)
        }
    }

    /// The agent's own words, always shown as its words.
    var title: String?
    var reason: String?
    var steps: [Step] = []
    var question: String?
    var choices: [String] = []
    var answer: String?
    /// What the person wrote instead of choosing.
    var reply: String?
    /// It ran because its kind was allowed for this chat.
    var wasAllowed = false
    var isClosed = false

    /// What the agent asked for, without the joining that the app added.
    var asked: [Step] { steps.filter { $0.action != .join } }
    var isWaiting: Bool { question != nil ? answer == nil && !isClosed : steps.contains { $0.state == .waiting } }
    var isRunning: Bool { steps.contains { $0.state == .running } }

    /// For a copy of the chat that only has room for words.
    var summary: String {
        if let question { return "Asked: \(question) Answer: \(answer ?? "none")" }
        return asked.map { "\($0.title): \($0.state.rawValue)" }.joined(separator: "; ")
    }

    /// The app closed while a change was running, so nobody saw how it ended.
    mutating func lostTrack() {
        for index in steps.indices where steps[index].state == .running {
            (steps[index].state, steps[index].result) = (.failed, "OutBuild closed while this was running. Check the project to see if it was done.")
        }
    }

    mutating func close() {
        isClosed = true
        for index in steps.indices where steps[index].state == .waiting { steps[index].state = .unanswered }
    }
}

/// A kind of change the person allowed for the rest of one chat.
struct AgentAllowance: Hashable, Identifiable {
    let action: AgentAction
    let projectID: String
    let projectName: String
    var id: String { projectID + action.rawValue }
}

/// Holds what the agent proposes until the person answers, and runs what they
/// allow. It is the only way from the agent to a change.
@MainActor
final class AgentDesk {
    struct Proposal: Sendable {
        var title: String?
        var reason: String?
        var changes: [AgentChange]
    }

    struct Question: Sendable {
        let text: String
        let choices: [String]
    }

    static let displayName = "OutBuild Agent"
    static let role = "Assistant"

    private struct Held {
        let chat: UUID
        var changes: [AgentChange]
        var answer: CheckedContinuation<String, Error>?
        var isBusy = false
    }

    private var held: [String: Held] = [:]
    private(set) var allowed: [UUID: Set<AgentAllowance>] = [:]
    /// An invitation that was signed but not used yet, so a retry needs no second signature.
    private var invitations: [String: AgentInvitation] = [:]
    private let cli: URL
    private let access: AgentAccess

    /// Set by the center, which keeps the chats.
    var show: (UUID, String, AgentCard) -> Void = { _, _, _ in }
    var edit: (UUID, String, (inout AgentCard) -> Void) -> Void = { _, _, _ in }
    var card: (UUID, String) -> AgentCard? = { _, _ in nil }
    /// Set by the workspace, which has the owner's windows.
    var sign: (SigningRequest, AgentProject) async -> (outcome: SigningOperation.Outcome, invitation: AgentInvitation?) = { _, _ in
        (.failed("OutBuild isn't ready to sign this."), nil)
    }
    var handOver: (AgentHandOver, AgentProject) async -> String? = { _, _ in "OutBuild couldn't open it." }
    var changed: (AgentProject) async -> Void = { _ in }

    init(cli: URL, access: AgentAccess) { (self.cli, self.access) = (cli, access) }

    // MARK: Its identity

    enum Standing: Equatable {
        case joined(String)
        case suspended(String)
        /// The ID it would join with, and why that isn't the usual one.
        case absent(String, note: String?)
    }

    static func standing(known: String?, among agents: [String: DetailedAgent]) -> Standing {
        if let known, let agent = agents[known] {
            if agent.status.uppercased() == "ACTIVE" { return .joined(known) }
            if agent.status.uppercased() != "REVOKED" { return .suspended(known) }
        }
        let base = CodexEngine.agentID
        let free = ([base] + (2...99).map { "\(base)-\($0)" }).first { agents[$0] == nil } ?? base
        guard free != base else { return .absent(base, note: nil) }
        return .absent(free, note: known != nil
                       ? "Its earlier identity, \(known!), was revoked here. It would join again as \(free)."
                       : "This project already has an agent called \(base), so this one would join as \(free).")
    }

    private func look(_ project: AgentProject, _ command: [String]) async throws -> AnyJSON {
        try await OutBuildClient(executable: cli, project: project.folder, profile: project.profile).request(command)
    }

    private func standing(in project: AgentProject) async throws -> Standing {
        let agents: [String: DetailedAgent] = try await OutBuildClient(
            executable: cli, project: project.folder, profile: project.profile).request(["agent", "list"])
        return Self.standing(known: access.identity(in: project.id), among: agents)
    }

    // MARK: Asking

    func propose(_ proposal: Proposal, chat: UUID) async throws -> String {
        var changes = proposal.changes
        var joining: [AgentChange] = []
        for id in Set(changes.filter { $0.action.lane == .own }.map(\.project.id)) {
            guard var project = changes.first(where: { $0.project.id == id })?.project else { continue }
            switch try await standing(in: project) {
            case .joined(let name): project.agentID = name
            case .suspended(let name):
                throw AgentTool.Refusal(message: "\(name) is suspended in \(project.name). The person can activate it under Agents.")
            case .absent(let name, let note):
                project.agentID = name
                joining.append(AgentChange(
                    action: .join, project: project, title: "Let OutBuild Agent join \(project.name)",
                    rows: [.init("ID", name), .init("Role", Self.role), .init("Scopes", "None")],
                    impact: [note, "It signs its own work with its own key. You can suspend it under Agents. Joining also installs OutBuild's skills in the project's folder."]
                        .compactMap { $0 }.joined(separator: " "),
                    item: .init(kind: .agent, id: name), run: .join(name)
                ))
            }
            for index in changes.indices where changes[index].project.id == id { changes[index].project = project }
        }
        changes = joining.sorted { $0.project.name < $1.project.name } + changes
        let free = allowed[chat] ?? []
        let automatic = changes.allSatisfy { $0.action.lane == .own && free.contains(Self.allowance($0)) }
        let card = AgentCard(title: proposal.title, reason: proposal.reason, steps: changes.map(Self.step), wasAllowed: automatic)
        return try await hold(card, changes, chat) { id in
            if automatic { Task { await self.allow(id) } }
        }
    }

    func ask(_ question: Question, chat: UUID) async throws -> String {
        try await hold(AgentCard(question: question.text, choices: question.choices), [], chat) { _ in }
    }

    private func hold(_ card: AgentCard, _ changes: [AgentChange], _ chat: UUID, then: (String) -> Void) async throws -> String {
        let id = "card-" + UUID().uuidString
        return try await withCheckedThrowingContinuation { answer in
            held[id] = Held(chat: chat, changes: changes, answer: answer)
            show(chat, id, card)
            then(id)
        }
    }

    private static func step(_ change: AgentChange) -> AgentCard.Step {
        AgentCard.Step(
            id: change.id, action: change.action, projectID: change.project.id, projectName: change.project.name,
            signer: change.action.lane == .own ? change.project.agentID ?? CodexEngine.agentID : change.project.profile.actor,
            title: change.title, rows: change.rows, text: change.text, impact: change.impact, item: change.item
        )
    }

    private static func allowance(_ change: AgentChange) -> AgentAllowance {
        AgentAllowance(action: change.action, projectID: change.project.id, projectName: change.project.name)
    }

    // MARK: The person's answer

    /// Runs one step, or every step still waiting, in order.
    func allow(_ id: String, step: String? = nil) async {
        guard let item = held[id], item.answer != nil, !item.isBusy else { return }
        held[id]?.isBusy = true
        for change in item.changes where step == nil || change.id == step {
            guard let now = held[id], now.answer != nil, state(id, change.id) == .waiting, !needsToJoin(id, change) else { continue }
            set(id, change.id, .running)
            let latest = now.changes.first { $0.id == change.id } ?? change
            let (state, result, itemID) = await perform(latest)
            edit(item.chat, id) { card in
                guard let index = card.steps.firstIndex(where: { $0.id == change.id }) else { return }
                (card.steps[index].state, card.steps[index].result) = (state, result)
                if let itemID { card.steps[index].item?.id = itemID }
            }
            if state == .done { await follow(latest, in: id) }
            if state != .done, state != .opened, step == nil || change.action == .join {
                skipRest(id, only: step == nil ? nil : change.project.id)
            }
        }
        held[id]?.isBusy = false
        settle(id)
    }

    func decline(_ id: String, step: String? = nil) {
        guard let item = held[id], item.answer != nil else { return }
        for change in item.changes where (step == nil || change.id == step) && state(id, change.id) == .waiting {
            set(id, change.id, .declined)
            if change.action == .join { skipRest(id, only: change.project.id) }
        }
        settle(id)
    }

    /// Allows this kind of work in this project until the chat or the app closes.
    func allowForChat(_ id: String) async {
        guard let item = held[id], item.answer != nil else { return }
        let asked = item.changes.filter { $0.action != .join }
        guard asked.count == 1, asked[0].action.lane == .own else { return }
        allowed[item.chat, default: []].insert(Self.allowance(asked[0]))
        await allow(id)
    }

    func stopAllowing(_ allowance: AgentAllowance, chat: UUID) { allowed[chat]?.remove(allowance) }

    /// Written words answer a question, and turn down a change with a reason.
    func reply(_ id: String, _ text: String) {
        guard let item = held[id], item.answer != nil else { return }
        if item.changes.isEmpty {
            edit(item.chat, id) { $0.answer = text }
            finish(id, "The person answered: \(text)")
        } else {
            edit(item.chat, id) { $0.reply = text }
            decline(id)
        }
    }

    func skipQuestion(_ id: String) {
        guard let item = held[id], item.changes.isEmpty else { return }
        edit(item.chat, id) { $0.close() }
        finish(id, "The person skipped the question.")
    }

    /// The newest thing in this chat that waits for an answer.
    func waiting(in chat: UUID) -> String? {
        held.first { $0.value.chat == chat && $0.value.answer != nil && card(chat, $0.key)?.isWaiting == true }?.key
    }

    /// The reply is over, so its cards can't be answered any more. A change that
    /// is running finishes.
    func close(chat: UUID) {
        for (id, item) in held where item.chat == chat {
            edit(chat, id) { $0.close() }
            finish(id, nil)
        }
    }

    func forget(chat: UUID) { allowed[chat] = nil }

    func forget(project: String) {
        invitations[project] = nil
        for chat in allowed.keys { allowed[chat] = allowed[chat]?.filter { $0.projectID != project } }
    }

    // MARK: Running

    private func state(_ id: String, _ step: String) -> AgentCard.State? {
        held[id].flatMap { card($0.chat, id) }?.steps.first { $0.id == step }?.state
    }

    private func set(_ id: String, _ step: String, _ state: AgentCard.State, _ result: String? = nil) {
        guard let chat = held[id]?.chat else { return }
        edit(chat, id) { card in
            guard let index = card.steps.firstIndex(where: { $0.id == step }) else { return }
            (card.steps[index].state, card.steps[index].result) = (state, result)
        }
    }

    private func needsToJoin(_ id: String, _ change: AgentChange) -> Bool {
        guard change.action.lane == .own, let join = held[id]?.changes.first(where: { $0.action == .join && $0.project.id == change.project.id })
        else { return false }
        return state(id, join.id) != .done
    }

    private func skipRest(_ id: String, only project: String?) {
        for change in held[id]?.changes ?? [] where state(id, change.id) == .waiting {
            if let project, change.project.id != project || change.action.lane != .own { continue }
            set(id, change.id, .skipped)
        }
    }

    /// A later step of the same plan expects what this one just did to the task.
    private func follow(_ change: AgentChange, in id: String) async {
        await changed(change.project)
        guard let subject = change.subject, subject.command.first == "task" else { return }
        for index in held[id]?.changes.indices ?? 0..<0 {
            guard let later = held[id]?.changes[index], later.id != change.id, later.project.id == change.project.id,
                  let old = later.subject, old.command == subject.command, old.basis == subject.basis,
                  let now = try? await look(change.project, subject.command) else { continue }
            held[id]?.changes[index].subject = .init(command: old.command, basis: now, matters: old.matters)
        }
    }

    private func perform(_ change: AgentChange) async -> (AgentCard.State, String?, String?) {
        do {
            if let subject = change.subject {
                let now = try await look(change.project, subject.command)
                guard subject.matters(now) == subject.matters(subject.basis) else {
                    return (.changed, "This changed after the card was made, so nothing was done.", nil)
                }
            }
            switch change.run {
            case .join(let id):
                return try await join(change.project, as: id)
            case .call(let work):
                let own = change.action.lane == .own
                if own, try await standing(in: change.project) != change.project.agentID.map(Standing.joined) {
                    return (.failed, "OutBuild Agent can't sign in this project any more.", nil)
                }
                let client = own ? change.project.client(cli, as: change.project.agentID!)
                    : OutBuildClient(executable: cli, project: change.project.folder, profile: change.project.profile)
                let receipt = try await work(client)
                let number = receipt["sequence"]?.intValue.map { "Recorded as event \($0)." }
                if change.action == .repairProject { return (.done, await afterRepair(change.project), nil) }
                return (.done, number, change.item?.id == nil ? receipt["entity_id"]?.stringValue : nil)
            case .sign(let request):
                return Self.read(await sign(request, change.project).outcome)
            case .upgrade(let plan):
                do {
                    try await OutBuildSystemClient.upgradeProject(at: change.project.folder, plan: plan, executable: cli)
                } catch let failure as OutBuildClient.Failure where failure.code == "UPGRADE_PLAN_CHANGED" {
                    return (.changed, "The upgrade changed after the card was made, so nothing was done.", nil)
                }
                return (.done, nil, nil)
            case .open(let window):
                if let problem = await handOver(window, change.project) { return (.failed, problem, nil) }
                return (.opened, "Finish it in the window that opened.", nil)
            }
        } catch {
            return (.failed, error.localizedDescription, nil)
        }
    }

    private static func read(_ outcome: SigningOperation.Outcome) -> (AgentCard.State, String?, String?) {
        switch outcome {
        case .succeeded: (.done, nil, nil)
        case .cancelled: (.declined, "You closed the passphrase window. Nothing was signed.", nil)
        case .failed(let message), .unknown(let message): (.failed, message, nil)
        }
    }

    private func afterRepair(_ project: AgentProject) async -> String {
        guard let report = try? await look(project, ["doctor"]) else { return "The repair finished, but the doctor could not run again." }
        guard case .array(let findings)? = report["findings"], !findings.isEmpty else { return "The doctor ran again and found nothing." }
        return "The doctor ran again. Still open: " + findings.compactMap { $0["message"]?.stringValue }.map(AppWording.adapt).joined(separator: "; ")
    }

    /// The owner invites it, then it joins as itself with a key only it uses.
    private func join(_ project: AgentProject, as id: String) async throws -> (AgentCard.State, String?, String?) {
        if case .joined(id) = try await standing(in: project) { return (.done, nil, nil) }
        var invitation = invitations[project.id].flatMap { $0.agent_id == id && ($0.expiresDate ?? .distantPast) > Date() ? $0 : nil }
        if invitation == nil {
            let (outcome, issued) = await sign(.invite(id: id, role: Self.role, scopes: [], expires: "10m"), project)
            guard outcome == .succeeded else { return Self.read(outcome) }
            invitation = issued
            invitations[project.id] = issued
        }
        guard let token = invitation?.join_grant ?? invitation?.token else {
            return (.failed, "The invitation came back without its token. Withdraw it under Agents, then try again.", nil)
        }
        var client = project.client(cli, as: id)
        client.environment["OUTBUILD_JOIN_TOKEN"] = token
        let _: AnyJSON = try await client.request(["agent", "join", "--id", id, "--display-name", Self.displayName])
        invitations[project.id] = nil
        access.setIdentity(id, in: project.id)
        return (.done, "It joined as \(id).", nil)
    }

    // MARK: Telling the agent

    private func settle(_ id: String) {
        guard let item = held[id] else { return }
        // The reply ended, or its chat was deleted, while a change was running.
        guard item.answer != nil, let card = card(item.chat, id) else { return finish(id, nil) }
        guard card.steps.allSatisfy(\.isSettled) else { return }
        let lines = card.steps.map { step in
            let id = step.item?.id.map { " ID: \($0)." } ?? ""
            let word = switch step.state {
            case .done: "done.\(id)"
            case .opened: "the app opened its own window. You are not told what the person does there."
            case .declined: "the person declined it. Don't propose it again unless they ask."
            case .changed: "not done, because it changed after you looked. Look again first."
            case .skipped: "not run, because an earlier step didn't happen."
            default: "it didn't work."
            }
            return "- \(step.title): \(word)" + (step.result.map { " \($0)" } ?? "")
        }
        finish(id, lines.joined(separator: "\n") + (card.reply.map { "\nThe person wrote instead: \($0)" } ?? ""))
    }

    private func finish(_ id: String, _ text: String?) {
        guard let item = held[id] else { return }
        if let text { item.answer?.resume(returning: text) } else {
            item.answer?.resume(throwing: AgentTool.Refusal(message: "The reply ended before the person answered."))
        }
        held[id]?.answer = nil
        if !item.isBusy { held[id] = nil }
    }
}
