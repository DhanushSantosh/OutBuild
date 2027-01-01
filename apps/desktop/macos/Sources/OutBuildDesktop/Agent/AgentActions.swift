import Foundation

/// Who signs a change, and how the person agrees to it (RFC 0056).
enum AgentLane: String, Codable, Sendable {
    /// Signed by OutBuild Agent's own identity. A kind can be allowed for a chat.
    case own
    /// Signed by the owner. Asked for every time.
    case yours
    /// The app's own window opens, filled in. The person finishes it there.
    case protected
}

/// Everything OutBuild Agent can propose. Each case is one change the app already
/// has a control for. Nothing here runs until the person allows it.
enum AgentAction: String, CaseIterable, Codable, Sendable {
    case join

    case createTask = "create_task"
    case offerTask = "offer_task"
    case postMessage = "post_message"
    case answerAgentMessage = "answer_agent_message"
    case createDocument = "create_document"
    case updateDocument = "update_document"

    case releaseTask = "release_task"
    case completeTask = "complete_task"
    case cancelTask = "cancel_task"
    case answerMessage = "answer_message"
    case supersedeDocument = "supersede_document"
    case changeAgent = "change_agent"
    case renameAgent = "rename_agent"
    case suspendAgent = "suspend_agent"
    case withdrawInvitation = "withdraw_invitation"
    case addProvider = "add_provider"
    case retireProvider = "retire_provider"
    case repairProject = "repair_project"
    case upgradeProject = "upgrade_project"
    case installSkills = "install_skills"
    case archiveCompleted = "archive_completed"

    case inviteAgent = "invite_agent"
    case answerApproval = "answer_approval"
    case setUpPassphrase = "set_up_passphrase"
    case revokeAgent = "revoke_agent"
    case deleteAgent = "delete_agent"
    case deleteProject = "delete_project"

    /// Joining is added by the app when it is needed, never by the agent.
    static let offered = allCases.filter { $0 != .join }

    var lane: AgentLane {
        switch self {
        case .createTask, .offerTask, .postMessage, .answerAgentMessage, .createDocument, .updateDocument: .own
        case .join, .releaseTask, .completeTask, .cancelTask, .answerMessage, .supersedeDocument, .changeAgent, .renameAgent,
             .suspendAgent, .withdrawInvitation, .addProvider, .retireProvider, .repairProject, .upgradeProject, .installSkills,
             .archiveCompleted: .yours
        case .inviteAgent, .answerApproval, .setUpPassphrase, .revokeAgent, .deleteAgent, .deleteProject: .protected
        }
    }

    /// What can't be taken back gets a red button.
    var isPermanent: Bool { [.cancelTask, .completeTask, .supersedeDocument].contains(self) }

    /// Finishes "Allow … in this chat".
    var plural: String {
        switch self {
        case .createTask: "new tasks"
        case .offerTask: "task offers"
        case .postMessage: "messages"
        case .answerAgentMessage: "answers to its messages"
        case .createDocument: "new documents"
        case .updateDocument: "document edits"
        default: ""
        }
    }

    /// The values it takes, the required ones first.
    var fields: (required: [String], optional: [String]) {
        switch self {
        case .join, .repairProject, .upgradeProject, .installSkills, .archiveCompleted, .setUpPassphrase, .deleteProject: ([], [])
        case .createTask: (["title", "resources", "branch"], ["text", "risk", "id"])
        case .offerTask: (["id", "to"], [])
        case .postMessage: (["to", "kind", "title", "text"], ["task"])
        case .answerMessage, .answerAgentMessage: (["id", "answer"], [])
        case .createDocument: (["title", "text"], ["tags", "decision", "id"])
        case .updateDocument: (["id"], ["text", "find", "title", "tags"])
        case .releaseTask, .completeTask, .cancelTask: (["id", "reason"], [])
        case .supersedeDocument: (["id", "replacement"], [])
        case .changeAgent: (["id"], ["role", "scopes"])
        case .renameAgent: (["id", "title"], [])
        case .suspendAgent, .withdrawInvitation, .revokeAgent, .deleteAgent, .answerApproval: (["id"], [])
        case .addProvider: (["id"], ["title", "text"])
        case .retireProvider: (["id", "reason"], [])
        case .inviteAgent: (["id", "role"], ["scopes"])
        }
    }

    var help: String {
        switch self {
        case .join: ""
        case .createTask: "Create a task that nobody holds yet. resources are the paths it will write to. risk is ROUTINE unless a mistake would be costly."
        case .offerTask: "Offer an open task to one active agent (to)."
        case .postMessage: "Send a message. kind is FYI, ACTION (asks for work), BLOCKER or DECISION. title is the subject; text is at most 1200 characters."
        case .answerAgentMessage: "Answer a message sent to OutBuild Agent itself: acknowledge, reject or complete."
        case .createDocument: "Create a shared document in Markdown. decision marks a recorded decision."
        case .updateDocument: "Edit a document. Give find (an exact passage that appears once) and text (what replaces it), or text alone to replace the whole body. Prefer find."
        case .releaseTask: "Take a task back from whoever holds it, so anyone can take it. To hand work over, release it and then offer it, in one plan."
        case .completeTask: "Accept work that was sent for review, as the owner."
        case .cancelTask: "Cancel a task for good."
        case .answerMessage: "Answer a message sent to the owner: acknowledge, reject or complete."
        case .supersedeDocument: "Mark a document as replaced by another one."
        case .changeAgent: "Activate an agent, or change its role or scopes. What you leave out stays as it is."
        case .renameAgent: "Change the name shown for an agent. title is the new name."
        case .suspendAgent: "Stop an agent from signing anything until it is activated again."
        case .withdrawInvitation: "Withdraw the unused invitation for an agent ID."
        case .addProvider: "Accept agents from another provider. id is its short name, title its display name, text a description."
        case .retireProvider: "Stop accepting new agents from a provider."
        case .repairProject: "Run the doctor's own repair, for findings that have a fix."
        case .upgradeProject: "Bring the project's OutBuild files up to the installed version."
        case .installSkills: "Install or update OutBuild's skills in the project's folder."
        case .archiveCompleted: "Move finished records out of the active lists."
        case .inviteAgent: "Open the invitation form, filled in. id is provider-name, such as codex-docs."
        case .answerApproval: "Open an approval request for the person to answer. You cannot answer it."
        case .setUpPassphrase: "Open the sheet where the owner sets up a passphrase-protected key."
        case .revokeAgent: "Open the sheet that revokes an agent for good. Suspending can be undone, so suggest that first."
        case .deleteAgent: "Open the sheet that deletes a revoked agent's record."
        case .deleteProject: "Open the sheet that deletes a project's OutBuild records."
        }
    }
}

/// One change, checked and ready, with the card's words made from the change
/// itself. The agent's own explanation is kept apart from it.
struct AgentChange: Sendable {
    /// Something the change depends on. It is read again when the person clicks.
    struct Subject: Sendable {
        let command: [String]
        let basis: AnyJSON
        /// Leaves only what matters, where the rest may differ between reads.
        var matters: @Sendable (AnyJSON) -> AnyJSON = { $0 }
    }

    enum Run: Sendable {
        case join(String)
        /// The same call as the app's own button, signed as the change's lane says.
        case call(@Sendable (OutBuildClient) async throws -> AnyJSON)
        case sign(SigningRequest)
        case upgrade(ProjectUpgradePlan)
        case open(AgentHandOver)
    }

    let id = UUID().uuidString
    let action: AgentAction
    var project: AgentProject
    let title: String
    var rows: [AgentCard.Row] = []
    var text: [AgentCard.Line] = []
    var impact: String?
    var item: AgentCard.Item?
    var subject: Subject?
    let run: Run
}

/// A window of the app that the person finishes something in.
enum AgentHandOver: Equatable, Sendable {
    case approval(String)
    case sheet(SigningRequest)
    case invite(AgentInviteDraft)
}

struct AgentInviteDraft: Hashable, Sendable {
    let provider: String
    let id: String
    let role: String
    let scopes: [String]
}

/// The values of one proposed change, each checked as it is taken.
struct AgentFields {
    let values: [String: Any]

    init(_ values: [String: Any], for action: AgentAction) throws {
        let fields = action.fields
        let given = values.filter { !($0.value is NSNull) && ($0.value as? String) != "" && ($0.value as? [Any])?.isEmpty != true }
        self.values = given
        let known = Set(fields.required + fields.optional + ["action", "project"])
        if let extra = given.keys.sorted().first(where: { !known.contains($0) }) {
            throw AgentTool.Refusal(message: "\(action.rawValue) doesn't use \(extra).")
        }
        if let missing = fields.required.first(where: { given[$0] == nil }) {
            throw AgentTool.Refusal(message: "\(action.rawValue) needs \(missing).")
        }
    }

    /// Letters that change the order of others, or can't be seen, could make a
    /// card say something other than what it does.
    static func isPlain(_ text: String, lines: Bool = false) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control: lines && (scalar == "\n" || scalar == "\t")
            case .format: scalar == "\u{200D}"
            case .lineSeparator, .paragraphSeparator, .privateUse, .surrogate: false
            default: true
            }
        }
    }

    func text(_ key: String, limit: Int = 200, lines: Bool = false) throws -> String? {
        guard let value = values[key] else { return nil }
        guard var text = value as? String else { throw AgentTool.Refusal(message: "\(key) must be text.") }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        if key != "find" { text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard text.utf8.count <= limit else { throw AgentTool.Refusal(message: "\(key) is longer than \(limit) bytes.") }
        guard Self.isPlain(text, lines: lines) else {
            throw AgentTool.Refusal(message: "\(key) has characters that can't be shown.")
        }
        return text.isEmpty ? nil : text
    }

    func need(_ key: String, limit: Int = 200, lines: Bool = false) throws -> String {
        guard let text = try text(key, limit: limit, lines: lines) else { throw AgentTool.Refusal(message: "\(key) is empty.") }
        return text
    }

    /// IDs, roles, paths and tags. The CLI splits lists at commas, so none may hold one.
    static func checkName(_ text: String, _ key: String) throws -> String {
        guard !text.hasPrefix("-"), !text.contains(","), !text.contains("\""), isPlain(text) else {
            throw AgentTool.Refusal(message: "\(key) is not valid.")
        }
        return text
    }

    func name(_ key: String) throws -> String? { try text(key).map { try Self.checkName($0, key) } }
    func needName(_ key: String) throws -> String { try Self.checkName(need(key), key) }

    func list(_ key: String) throws -> [String]? {
        guard let value = values[key] else { return nil }
        guard let items = value as? [String] ?? (value as? String).map({ [$0] }), items.count <= 30 else {
            throw AgentTool.Refusal(message: "\(key) must be a short list of text.")
        }
        return try items.map { item in
            let item = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !item.isEmpty, item.utf8.count <= 200 else { throw AgentTool.Refusal(message: "\(key) is not valid.") }
            return try Self.checkName(item, key)
        }
    }

    func choice(_ key: String, _ choices: [String]) throws -> String? {
        guard let text = try text(key) else { return nil }
        guard choices.contains(text) else { throw AgentTool.Refusal(message: "\(key) must be one of: \(choices.joined(separator: ", ")).") }
        return text
    }
}

/// Turns what the agent asked for into a change the person can read and allow.
/// It only looks. Nothing in here can change a project.
struct AgentPreparation: Sendable {
    static let answers = ["acknowledge": "ack", "reject": "reject", "complete": "complete"]
    static let risks = ["ROUTINE", "LOW", "MEDIUM", "HIGH"]
    static let kinds = ["FYI", "ACTION", "BLOCKER", "DECISION"]

    let project: AgentProject
    let look: @Sendable (AgentProject, [String]) async throws -> AnyJSON
    let upgradePlan: @Sendable (AgentProject) async throws -> ProjectUpgradePlan
    /// What the same plan does before this.
    var earlier: [AgentChange] = []

    private func subject(_ command: [String]) async throws -> AgentChange.Subject {
        .init(command: command, basis: try await look(project, command))
    }

    private static func read<T: Decodable>(_ value: AnyJSON, as type: T.Type = T.self) throws -> T {
        guard let data = try? JSONSerialization.data(withJSONObject: value.foundation),
              let result = try? JSONDecoder().decode(T.self, from: data) else {
            throw AgentTool.Refusal(message: "The project answered in a way this app doesn't recognize.")
        }
        return result
    }

    /// Names come from the project, so they are shown without anything hidden in them.
    private static func shown(_ text: String, limit: Int = 200) -> String {
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.filter { AgentFields.isPlain(String($0)) }))
        return plain.count > limit ? plain.prefix(limit) + "…" : plain
    }
    private static func quoted(_ text: String) -> String { "“\(shown(text))”" }

    private static func lines(_ text: String) -> [AgentCard.Line] {
        text.components(separatedBy: "\n").map { .init(text: $0) }
    }

    func prepare(_ action: AgentAction, _ values: [String: Any]) async throws -> AgentChange {
        let fields = try AgentFields(values, for: action)
        func change(_ title: String, rows: [AgentCard.Row] = [], text: [AgentCard.Line] = [], impact: String? = nil,
                    item: AgentCard.Item? = nil, subject: AgentChange.Subject? = nil, _ run: AgentChange.Run) -> AgentChange {
            AgentChange(action: action, project: project, title: title, rows: rows, text: text, impact: impact, item: item,
                        subject: subject, run: run)
        }

        switch action {
        case .join:
            throw AgentTool.Refusal(message: "The app adds that by itself.")

        // MARK: Its own work
        case .createTask:
            let id = try fields.name("id"), title = try fields.need("title")
            let summary = try fields.text("text", limit: 8000, lines: true) ?? "", branch = try fields.needName("branch")
            let resources = try fields.list("resources") ?? [], risk = try fields.choice("risk", Self.risks) ?? "ROUTINE"
            let rows = [AgentCard.Row("Writes to", resources.joined(separator: ", ")), .init("Branch", branch), .init("Risk", risk.capitalized)]
                + (id.map { [.init("ID", $0)] } ?? [])
            return change("Create the task \(Self.quoted(title))", rows: rows, text: summary.isEmpty ? [] : Self.lines(summary),
                          item: .init(kind: .task, id: id), .call {
                try await $0.createTask(id: id, title: title, summary: summary, branch: branch, repository: "", worktree: "",
                                        resources: resources, risk: risk, externalRef: "")
            })

        case .offerTask:
            let id = try fields.needName("id"), people = try fields.list("to") ?? []
            guard let to = people.first, people.count == 1 else { throw AgentTool.Refusal(message: "Offer a task to one agent.") }
            let isNew = earlier.contains { $0.action == .createTask && $0.project.id == project.id && $0.item?.id == id }
            let subject = isNew ? nil : try await subject(["task", "show", "--id=\(id)"])
            let task: DetailedTask? = try subject.map { try Self.read($0.basis) }
            let freed = earlier.contains { $0.action == .releaseTask && $0.project.id == project.id && $0.item?.id == id }
            if let task, !freed, !["OPEN", "OFFERED"].contains(task.status) {
                throw AgentTool.Refusal(message: "That task is \(task.status), so it can't be offered. Release it first, in the same plan.")
            }
            return change("Offer \(Self.quoted(task?.title ?? id)) to \(to)", rows: [.init("Offer lasts", "1 hour")],
                          impact: "\(to) can take the task. Nothing happens until it does.", item: .init(kind: .task, id: id),
                          subject: subject, .call { client in
                let now: DetailedTask = try await client.request(["task", "show", "--id", id])
                guard ["OPEN", "OFFERED"].contains(now.status) else {
                    throw AgentTool.Refusal(message: "The task is no longer open, so it wasn't offered.")
                }
                return try await client.offerTask(id: id, to: to)
            })

        case .postMessage:
            let to = try fields.list("to") ?? [], kind = try fields.choice("kind", Self.kinds) ?? "FYI"
            let title = try fields.need("title"), body = try fields.need("text", limit: 1200, lines: true), task = try fields.name("task")
            return change("Send \(Self.quoted(title)) to \(to.joined(separator: ", "))",
                          rows: [.init("Kind", kind)] + (task.map { [.init("About task", $0)] } ?? []), text: Self.lines(body),
                          item: .init(kind: .message, id: nil), .call {
                try await $0.postMessage(kind: kind, to: to, subject: title, body: body, taskID: task)
            })

        case .answerMessage, .answerAgentMessage:
            let id = try fields.needName("id"), answer = try fields.choice("answer", Self.answers.keys.sorted()) ?? ""
            let subject = try await subject(["message", "show", "--id=\(id)"])
            let message: InboxMessage = try Self.read(subject.basis)
            let reader = action == .answerMessage ? project.profile.actor : project.agentID
            guard let reader, message.recipientList.contains(where: { $0.principal == reader }) else {
                throw AgentTool.Refusal(message: "That message wasn't sent to \(action == .answerMessage ? "the owner" : "OutBuild Agent").")
            }
            return change("\(answer.capitalized) \(Self.quoted(message.subject))",
                          rows: [.init("From", message.from), .init("Kind", message.kind), .init("Now", message.recipientStatus(for: reader).capitalized)],
                          item: .init(kind: .message, id: id), subject: subject, .call {
                try await $0.respondToMessage(id: id, verb: Self.answers[answer]!)
            })

        case .createDocument:
            let id = try fields.name("id") ?? "", title = try fields.need("title")
            let body = try fields.need("text", limit: 100_000, lines: true)
            let tags = try fields.list("tags") ?? [], decision = fields.values["decision"] as? Bool ?? false
            let rows = (decision ? [AgentCard.Row("Kind", "Decision")] : []) + (tags.isEmpty ? [] : [.init("Tags", tags.joined(separator: ", "))])
                + (id.isEmpty ? [] : [.init("ID", id)])
            return change("Create the document \(Self.quoted(title))", rows: rows, text: Self.lines(body),
                          item: .init(kind: .document, id: id.isEmpty ? nil : id), .call {
                try await $0.createDocument(id: id, title: title, body: body, tags: tags, notify: [], decision: decision)
            })

        case .updateDocument:
            let id = try fields.needName("id")
            guard !earlier.contains(where: { $0.action == .updateDocument && $0.project.id == project.id && $0.item?.id == id }) else {
                throw AgentTool.Refusal(message: "Change each document once in a plan. Put the edits together, or propose the second one afterwards.")
            }
            let subject = try await subject(["document", "show", "--id=\(id)"])
            let document: GovernedDocument = try Self.read(subject.basis)
            guard let version = document.version else { throw AgentTool.Refusal(message: "That document has no version, so it can't be edited here.") }
            let title = try fields.text("title") ?? document.title, tags = try fields.list("tags") ?? []
            let text = try fields.text("text", limit: 100_000, lines: true)
            var body = document.cleanBody
            if let find = try fields.text("find", limit: 100_000, lines: true) {
                guard body.components(separatedBy: find).count == 2 else {
                    throw AgentTool.Refusal(message: "find must match one passage exactly. Read the document again and copy it.")
                }
                body = body.replacingOccurrences(of: find, with: text ?? "")
            } else if let text {
                guard body.count < AgentToolbox.answerLimit / 2 else {
                    throw AgentTool.Refusal(message: "That document is too long to replace whole. Use find.")
                }
                body = text
            }
            guard body != document.cleanBody || title != document.title || !tags.isEmpty else {
                throw AgentTool.Refusal(message: "That changes nothing.")
            }
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentTool.Refusal(message: "A document can't be empty.") }
            let rows = (title == document.title ? [] : [AgentCard.Row("Title", title, was: document.title)])
                + (tags.isEmpty ? [] : [.init("Tags", tags.joined(separator: ", "), was: document.tagList.joined(separator: ", "))])
            let newBody = body
            return change("Edit the document \(Self.quoted(document.title))", rows: rows,
                          text: AgentCard.Line.changes(from: document.cleanBody, to: body), item: .init(kind: .document, id: id),
                          subject: subject, .call {
                try await $0.updateDocument(id: id, title: title, body: newBody, baseVersion: version, tags: tags)
            })

        // MARK: The owner's work
        case .releaseTask, .completeTask, .cancelTask:
            let id = try fields.needName("id"), reason = try fields.need("reason", limit: 1200, lines: true)
            let subject = try await subject(["task", "show", "--id=\(id)"])
            let task: DetailedTask = try Self.read(subject.basis)
            var rows = [AgentCard.Row("Now", task.status.replacingOccurrences(of: "_", with: " ").capitalized)]
            if let holder = task.owner, !holder.isEmpty { rows.append(.init("Held by", holder)) }
            if let lease = task.activeLeaseDate { rows.append(.init("Hold ends", lease.formatted(date: .abbreviated, time: .shortened))) }
            if action == .completeTask, let reviewer = task.reviewer, !reviewer.isEmpty { rows.append(.init("Reviewer", reviewer)) }
            let holder = task.owner.flatMap { $0.isEmpty ? nil : $0 } ?? "Whoever holds it"
            let (verb, name, impact) = switch action {
            case .releaseTask: ("release", "Release", "\(holder) loses its hold, and anyone can take the task.")
            case .completeTask: ("complete", "Complete", "Accepts the work as finished, in your name.")
            default: ("cancel", "Cancel", "Ends the task for good. It can't be reopened.")
            }
            return change("\(name) \(Self.quoted(task.title))", rows: rows, text: Self.lines(reason), impact: impact,
                          item: .init(kind: .task, id: id), subject: subject, .call {
                try await $0.transitionTask(id: id, verb: verb, summary: reason)
            })

        case .supersedeDocument:
            let id = try fields.needName("id"), replacement = try fields.needName("replacement")
            let subject = try await subject(["document", "show", "--id=\(id)"])
            let old: GovernedDocument = try Self.read(subject.basis)
            let new: GovernedDocument = try Self.read(try await look(project, ["document", "show", "--id=\(replacement)"]))
            return change("Replace \(Self.quoted(old.title)) with \(Self.quoted(new.title))",
                          impact: "The old document stays in the history, marked as replaced.", item: .init(kind: .document, id: replacement),
                          subject: subject, .call { try await $0.supersedeDocument(id: id, replacementID: replacement) })

        case .changeAgent, .renameAgent, .suspendAgent, .revokeAgent, .deleteAgent:
            return try await agent(action, fields, change)

        case .withdrawInvitation:
            let id = try fields.needName("id")
            let request = SigningRequest.withdrawInvitation(id: id)
            return change("Withdraw the invitation for \(id)", impact: request.impact, .sign(request))

        case .addProvider, .retireProvider:
            let id = try fields.needName("id")
            guard id.range(of: "^[a-z0-9][a-z0-9-]{0,63}$", options: .regularExpression) != nil else {
                throw AgentTool.Refusal(message: "A provider's id uses small letters, numbers and hyphens.")
            }
            if action == .addProvider {
                let name = try fields.text("title") ?? "", about = try fields.text("text") ?? ""
                let request = SigningRequest.addProvider(name: id, displayName: name, description: about)
                return change("Add the provider \(id)", rows: (name.isEmpty ? [] : [.init("Name", name)]) + (about.isEmpty ? [] : [.init("About", about)]),
                              impact: request.impact, .sign(request))
            }
            let reason = try fields.need("reason")
            let request = SigningRequest.retireProvider(name: id, reason: reason)
            return change("Retire the provider \(id)", rows: [.init("Reason", reason)], impact: request.impact, .sign(request))

        case .repairProject:
            let report = try await look(project, ["doctor"])
            let fixable: @Sendable (AnyJSON) -> AnyJSON = { report in
                guard case .array(let findings)? = report["findings"] else { return .array([]) }
                return .array(findings.filter { $0["fix"]?.stringValue?.isEmpty == false }.compactMap { $0["message"] })
            }
            guard case .array(let messages) = fixable(report), !messages.isEmpty else {
                throw AgentTool.Refusal(message: "The doctor found nothing it can repair by itself.")
            }
            let plan = try? await upgradePlan(project)
            return change("Repair what the doctor found", rows: messages.compactMap(\.stringValue).map { .init("Finding", AppWording.adapt(Self.shown($0, limit: 300))) }
                          + Self.rows(plan), impact: "The project is backed up first. The doctor runs again afterwards.",
                          subject: .init(command: ["doctor"], basis: report, matters: fixable), .call { client in
                let report = try await client.runDoctor(fix: true)
                if let problem = report.fix_errors?.first { throw OutBuildClient.Failure(message: problem) }
                return .null
            })

        case .upgradeProject:
            let plan = try await upgradePlan(project)
            guard plan.isPending else { throw AgentTool.Refusal(message: "That project is up to date already.") }
            return change("Upgrade \(project.name)", rows: Self.rows(plan), impact: "The project is backed up first.", .upgrade(plan))

        case .installSkills:
            return change("Install OutBuild's skills in \(project.name)",
                          impact: "Writes skill files that teach agents OutBuild into the project's folder.", .call { try await $0.installSkills() })

        case .archiveCompleted:
            return change("Archive finished work in \(project.name)",
                          impact: "Moves finished records out of the active lists. They stay in the history.", .call { try await $0.archiveProject() })

        // MARK: Finished in the app's own window
        case .inviteAgent:
            let id = try fields.needName("id"), role = try fields.needName("role"), scopes = try fields.list("scopes") ?? []
            guard !["OWNER", "ORCHESTRATOR"].contains(role.uppercased()) else {
                throw AgentTool.Refusal(message: "An invitation can't give that role.")
            }
            let draft = AgentInviteDraft(provider: String(id.prefix { $0 != "-" }), id: id, role: role, scopes: scopes)
            return change("Invite \(id)", rows: [.init("Role", role), .init("Scopes", scopes.isEmpty ? "None" : scopes.joined(separator: ", "))],
                          .open(.invite(draft)))

        case .answerApproval:
            let id = try fields.needName("id")
            let subject = try await subject(["approval", "show", "--id=\(id)"])
            let approval: DetailedApproval = try Self.read(subject.basis)
            guard approval.status == "PENDING" else { throw AgentTool.Refusal(message: "That request was answered already.") }
            return change("Answer the request \(Self.quoted(approval.action))",
                          rows: [.init("Asked by", approval.requester ?? "Unknown"), .init("Needs", approval.tier.capitalized)]
                          + (approval.reason.map { [.init("Reason", Self.shown($0, limit: 600))] } ?? []),
                          item: .init(kind: .approval, id: id), subject: subject, .open(.approval(id)))

        case .setUpPassphrase:
            let owner: DetailedAgent = try Self.read(try await look(project, ["agent", "show", "--id=\(project.profile.actor)"]))
            let request = SigningRequest.elevatedKey(for: owner.id, replacing: owner.elevated_key_fingerprint?.isEmpty == false)
            return change(request.title, impact: request.impact, .open(.sheet(request)))

        case .deleteProject:
            let request = SigningRequest.deleteProject(in: project.folder.lastPathComponent)
            return change("Delete \(project.name)’s OutBuild records", impact: request.impact, .open(.sheet(request)))
        }
    }

    private func agent(
        _ action: AgentAction, _ fields: AgentFields,
        _ change: (String, [AgentCard.Row], [AgentCard.Line], String?, AgentCard.Item?, AgentChange.Subject?, AgentChange.Run) -> AgentChange
    ) async throws -> AgentChange {
        let id = try fields.needName("id")
        guard id != project.agentID else { throw AgentTool.Refusal(message: "You can't change your own identity. The person can, under Agents.") }
        let subject = try await subject(["agent", "show", "--id=\(id)"])
        let agent: DetailedAgent = try Self.read(subject.basis)
        guard agent.role?.uppercased() != "OWNER" else { throw AgentTool.Refusal(message: "The owner can't be changed this way.") }
        let name = Self.shown(agent.displayLabel), item = AgentCard.Item(kind: .agent, id: id)
        switch action {
        case .renameAgent:
            let new = try fields.need("title")
            let request = SigningRequest.rename(id: id, to: new)
            return change("Rename \(id)", [.init("Name", new, was: name)], [], request.impact, item, subject, .sign(request))
        case .suspendAgent:
            let request = SigningRequest.suspend(id: id)
            return change("Suspend \(name)", [.init("ID", id), .init("Role", agent.roleLabel)], [], request.impact, item, subject, .sign(request))
        case .revokeAgent:
            let request = SigningRequest.revoke(id: id, name: name)
            return change("Revoke \(name)", [.init("ID", id)], [], "This is permanent. \(request.impact)", item, subject, .open(.sheet(request)))
        case .deleteAgent:
            guard agent.status.uppercased() == "REVOKED" else { throw AgentTool.Refusal(message: "Only a revoked agent can be deleted.") }
            let request = SigningRequest.deletePrincipal(id: id, name: name)
            return change("Delete \(name)’s record", [.init("ID", id)], [], request.impact, item, subject, .open(.sheet(request)))
        default:
            let role = try fields.name("role") ?? agent.role ?? "MEMBER", scopes = try fields.list("scopes") ?? agent.scopeList
            guard !["OWNER", "ORCHESTRATOR"].contains(role.uppercased()) else {
                throw AgentTool.Refusal(message: "The person gives that role themselves, under Agents.")
            }
            let isActive = agent.status.uppercased() == "ACTIVE"
            guard !isActive || role != agent.role || scopes != agent.scopeList else { throw AgentTool.Refusal(message: "That changes nothing.") }
            func list(_ scopes: [String]) -> String { scopes.isEmpty ? "None" : scopes.joined(separator: ", ") }
            let rows = [AgentCard.Row("Role", role, was: role == agent.role ? nil : agent.role ?? "None"),
                        .init("Scopes", list(scopes), was: scopes == agent.scopeList ? nil : list(agent.scopeList))]
                + (isActive ? [] : [.init("Status", "Active", was: agent.status.capitalized)])
            let request = SigningRequest.activate(id: id, name: name, role: role, scopes: scopes, capabilities: agent.capabilityList)
            return change(isActive ? "Change what \(name) may do" : "Activate \(name)", rows, [], request.impact, item, subject, .sign(request))
        }
    }

    private static func rows(_ plan: ProjectUpgradePlan?) -> [AgentCard.Row] {
        (plan?.changes ?? []).map { .init($0.title, $0.detail) }
    }
}
