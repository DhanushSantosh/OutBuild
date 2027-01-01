import AppKit
import Foundation

/// OutBuild Agent for the whole app: its connection, its chats and where it may
/// work. It lives as long as the app, so a reply continues on other pages.
@MainActor
final class AgentCenter: ObservableObject {
    enum Phase: Equatable {
        case idle, starting, missing, signedOut, signingIn, ready
        case failed(String)
    }

    static let icon = "bubble.left.and.text.bubble.right"

    /// Tool calls one message may cause. It stops a reply that goes in circles.
    static let stepLimit = 40

    @Published private(set) var phase = Phase.idle
    @Published private(set) var chats: [AgentChat] = []
    @Published var selection: UUID?
    @Published private(set) var models: [AgentModel] = []
    @Published private(set) var usage: AgentUsage?
    @Published var problem: String?
    /// What is typed but not sent, for each chat. Nil is the new chat.
    @Published var drafts: [UUID?: String] = [:]
    /// The message being edited, if any.
    @Published private(set) var editing: UUID?
    /// Text that is still appearing, by part.
    @Published private(set) var revealing: [String: AgentReveal] = [:]
    /// Chats with a finished reply that hasn't been seen.
    @Published private(set) var unseen: Set<UUID> = []
    var isOnScreen = false {
        didSet { if isOnScreen, let selection { unseen.remove(selection) } }
    }
    /// Choices for the chat that hasn't started yet.
    @Published private(set) var blank = AgentChat()

    /// Set by the workspace.
    var knownProjects: () -> [DiscoveredProject] = { [] }
    var openProjectID: () -> String? = { nil }

    private struct Work {
        var turn: String?
        var steps = 0
        var stopping = false
    }

    /// Holds what it proposes until the person answers.
    let desk: AgentDesk

    private let store: AgentChatStore
    private let access: AgentAccess
    private let root: URL
    private let relay: URL?
    private let locate: () -> URL?
    private let cli: URL
    private let engineArguments: [String]
    private let engineHome: URL?
    private var engine: CodexEngine?
    private var socket: AgentSocket?
    private var signInID: String?
    private var opened: Set<String> = []
    private var work: [UUID: Work] = [:]
    private var arriving: [String: [String: String]] = [:]
    private var flushing = false
    private var loaded = false

    /// Everything but `root` is for tests.
    init(root: URL = AgentChatStore.root, relay: URL? = Bundle.main.executableURL, access: AgentAccess = AgentAccess(),
         cli: URL = OutBuildClient.installedCLI,
         engineHome: URL? = nil, engineArguments: [String] = [], locate: @escaping () -> URL? = { CodexEngine.installedProgram() }) {
        self.root = root
        self.relay = relay
        self.access = access
        self.locate = locate
        self.cli = cli
        self.engineHome = engineHome
        self.engineArguments = engineArguments
        store = AgentChatStore(folder: root.appendingPathComponent("Chats", isDirectory: true))
        desk = AgentDesk(cli: cli, access: access)
        desk.show = { [weak self] in self?.show($0, $1, $2) }
        desk.edit = { [weak self] chat, id, change in
            self?.update(chat) { chat in
                for index in chat.messages.indices {
                    guard let part = chat.messages[index].parts.firstIndex(where: { $0.id == id && $0.card != nil }) else { continue }
                    change(&chat.messages[index].parts[part].card!)
                    chat.messages[index].parts[part].text = chat.messages[index].parts[part].card!.summary
                }
            }
        }
        desk.card = { [weak self] chat, id in
            self?.chats.first { $0.id == chat }?.messages.lazy.flatMap(\.parts).first { $0.id == id }?.card
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.disconnect() }
        }
    }

    // MARK: Chats

    /// The chat on screen. A new one is not saved until something is sent.
    var current: AgentChat { chats.first { $0.id == selection } ?? blank }
    var isWorking: Bool { work[current.id] != nil }
    func isWorking(_ chat: AgentChat) -> Bool { work[chat.id] != nil }

    var draft: String {
        get { drafts[selection] ?? "" }
        set { drafts[selection] = newValue }
    }

    func loadChats() {
        guard !loaded else { return }
        loaded = true
        chats = store.load()
    }

    func newChat() {
        cancelEdit()
        selection = nil
        blank = AgentChat(model: chats.first?.model, effort: chats.first?.effort)
    }

    /// Starts a chat with a question already asked, or ready to send after sign-in.
    func ask(_ question: String, scope: String? = nil) {
        newChat()
        blank.scope = scope
        draft = question
        Task {
            await connect()
            if selection == nil, draft == question { send() }
        }
    }

    func select(_ id: UUID) {
        cancelEdit()
        selection = id
        unseen.remove(id)
    }

    func scopeName(_ scope: String?) -> String {
        guard let scope else { return "All projects" }
        return knownProjects().first { $0.projectID == scope }?.name ?? "A project that isn't here"
    }

    func model(of chat: AgentChat) -> AgentModel? {
        models.first { $0.id == chat.model } ?? models.first(where: \.isDefault) ?? models.first
    }

    private func update(_ id: UUID, save: Bool = true, _ change: (inout AgentChat) -> Void) {
        guard let index = chats.firstIndex(where: { $0.id == id }) else {
            if blank.id == id { change(&blank) }
            return
        }
        change(&chats[index])
        if save { persist(chats[index]) }
    }

    private func persist(_ chat: AgentChat) {
        do { try store.save(chat) } catch { problem = "This chat could not be saved. \(error.localizedDescription)" }
    }

    func setScope(_ project: String?) { update(current.id) { $0.scope = project } }

    func setModel(_ model: AgentModel, effort: String) {
        update(current.id) { ($0.model, $0.effort) = (model.id, effort) }
    }

    func rename(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { update(id) { $0.title = String(title.prefix(120)) } }
    }

    /// Removes OutBuild's copy and the provider's transcript.
    func delete(_ id: UUID) {
        guard let chat = chats.first(where: { $0.id == id }) else { return }
        do { try store.delete(id) } catch {
            problem = "This chat could not be deleted. \(error.localizedDescription)"
            return
        }
        if let thread = chat.thread {
            let turn = work[id]?.turn
            forgotten.append(thread)
            Task {
                if let turn { await engine?.interrupt(thread: thread, turn: turn) }
                await forgetDeleted()
            }
        }
        desk.close(chat: id)
        desk.forget(chat: id)
        work[id] = nil
        unseen.remove(id)
        drafts[id] = nil
        chats.removeAll { $0.id == id }
        if selection == id { newChat() }
    }

    private static let forgottenKey = "dev.outbuild.desktop.agentDeletedThreads"
    /// Deleted chats whose transcripts Codex still has, for when it runs next.
    private var forgotten: [String] {
        get { access.defaults.stringArray(forKey: Self.forgottenKey) ?? [] }
        set { access.defaults.set(newValue, forKey: Self.forgottenKey) }
    }

    private func forgetDeleted() async {
        guard let engine, phase == .ready else { return }
        for thread in forgotten {
            await engine.delete(thread: thread)
            forgotten.removeAll { $0 == thread }
        }
    }

    // MARK: Where it may work

    func readable(scope: String?) -> [AgentProject] {
        knownProjects().compactMap { item in
            guard item.existsOnDisk, item.hasOutBuildConfig, let id = item.projectID, scope == nil || scope == id,
                  access.allows(id, team: item.isTeam),
                  let owner = LocalProfile.owner(in: item.url, among: item.profiles.map {
                      LocalProfile(name: $0.name, actor: $0.actor, project_root: $0.project_root)
                  }) else { return nil }
            return AgentProject(id: id, name: item.name, folder: item.url, profile: owner, isTeam: item.isTeam, agentID: access.identity(in: id))
        }
    }

    func allows(_ item: DiscoveredProject) -> Bool {
        item.projectID.map { access.allows($0, team: item.isTeam) } ?? false
    }

    func setAllowed(_ allowed: Bool, _ item: DiscoveredProject) {
        guard let id = item.projectID else { return }
        objectWillChange.send()
        access.set(allowed, for: id)
        if !allowed {
            if blank.scope == id { blank.scope = nil }
            desk.forget(project: id)
        }
    }

    /// A project that left this Mac took the agent's key for it along.
    func forgetIdentity(in projectID: String) {
        access.setIdentity(nil, in: projectID)
        desk.forget(project: projectID)
    }

    /// The gate for every tool call. Only a chat that is writing a reply may read,
    /// and only what that chat is set to.
    private func projects(for thread: String?) throws -> [AgentProject] {
        guard let thread, let chat = chats.first(where: { $0.thread == thread }), var job = work[chat.id] else {
            throw AgentTool.Refusal(message: "No chat is waiting for this.")
        }
        guard !job.stopping else { throw AgentTool.Refusal(message: "The person stopped this reply.") }
        job.steps += 1
        work[chat.id] = job
        guard job.steps <= Self.stepLimit else {
            if job.steps > Self.stepLimit + 5 { stop(chat.id) }
            throw AgentTool.Refusal(message: "This reply has used all its steps. Answer now with what you know.")
        }
        return readable(scope: chat.scope)
    }

    private func chat(for thread: String?) throws -> UUID {
        guard let thread, let chat = chats.first(where: { $0.thread == thread }), let job = work[chat.id], !job.stopping else {
            throw AgentTool.Refusal(message: "No chat is waiting for this.")
        }
        return chat.id
    }

    // MARK: What it asks for

    /// A card goes into the reply that is being written, where it waits.
    private func show(_ id: UUID, _ name: String, _ card: AgentCard) {
        flush()
        update(id) { chat in
            guard let last = chat.messages.indices.last else { return }
            chat.messages[last].parts.append(.init(id: name, kind: .card, text: card.summary, card: card))
        }
        guard !card.wasAllowed, !isOnScreen || selection != id || !NSApplication.shared.isActive else { return }
        if !isOnScreen || selection != id { unseen.insert(id) }
        NSApplication.shared.requestUserAttention(.informationalRequest)
    }

    /// Whether the chat waits for the person, not the other way round.
    func needsAnswer(_ chat: AgentChat) -> Bool { work[chat.id] != nil && desk.waiting(in: chat.id) != nil }

    func allow(_ card: String, step: String? = nil) { Task { await desk.allow(card, step: step) } }
    func allowForChat(_ card: String) { Task { await desk.allowForChat(card) } }
    func decline(_ card: String, step: String? = nil) { desk.decline(card, step: step) }
    func answer(_ card: String, _ text: String) { desk.reply(card, text) }
    func skipQuestion(_ card: String) { desk.skipQuestion(card) }

    var allowances: [AgentAllowance] {
        (desk.allowed[current.id] ?? []).sorted { ($0.projectName, $0.action.plural) < ($1.projectName, $1.action.plural) }
    }

    func stopAllowing(_ allowance: AgentAllowance) {
        objectWillChange.send()
        desk.stopAllowing(allowance, chat: current.id)
    }

    private func name(of project: AnyJSON?) -> String? {
        guard let value = project?.stringValue else { return nil }
        return knownProjects().first { $0.projectID == value }?.name ?? value
    }

    // MARK: Connection

    func connect() async {
        loadChats()
        guard engine == nil, phase != .starting else { return }
        phase = .starting
        var started: CodexEngine?
        guard let program = locate() else {
            phase = .missing
            return
        }
        do {
            guard let relay else { throw AgentProblem(message: "OutBuild could not find its own program.") }
            let toolbox = AgentToolbox.live(cli: cli, projects: { [weak self] thread in
                guard let self else { throw CancellationError() }
                return try await self.projects(for: thread)
            }, proposed: { [weak self] thread, proposal in
                guard let self else { throw CancellationError() }
                return try await self.desk.propose(proposal, chat: self.chat(for: thread))
            }, asked: { [weak self] thread, question in
                guard let self else { throw CancellationError() }
                return try await self.desk.ask(question, chat: self.chat(for: thread))
            })
            let socket = try AgentSocket { await toolbox.respond(to: $0) }
            let engine = CodexEngine(.init(
                program: program, home: engineHome ?? root.appendingPathComponent("Codex", isDirectory: true),
                workspace: root.appendingPathComponent("Empty", isDirectory: true), relay: relay,
                socketPath: socket.path, socketSecret: socket.secret, extraArguments: engineArguments
            ))
            (self.engine, self.socket, started) = (engine, socket, engine)
            try await engine.start()
            Task { [weak self] in
                for await event in engine.events { self?.receive(event, from: engine) }
            }
            try await loadAccount(engine)
        } catch {
            // It was closed, or replaced by a newer connection, in the meantime.
            guard phase == .starting, self.engine === started else { return }
            disconnect()
            phase = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        engine?.stop()
        socket?.stop()
        (engine, socket, signInID) = (nil, nil, nil)
        opened = []
        for id in Array(work.keys) { finish(id, .failed, "The connection to Codex closed.") }
        phase = .idle
    }

    func reconnect() async {
        disconnect()
        await connect()
    }

    private func loadAccount(_ engine: CodexEngine) async throws {
        let isSignedIn = try await engine.isSignedIn()
        guard self.engine === engine else { return }
        guard isSignedIn else {
            phase = .signedOut
            return
        }
        phase = .ready
        // Neither is needed to chat, so a failure here stays quiet.
        async let models = try? engine.models()
        async let usage = try? engine.usage()
        self.models = await models ?? []
        self.usage = await usage ?? nil
        await forgetDeleted()
    }

    func signIn() async {
        guard let engine, phase == .signedOut else { return }
        problem = nil
        do {
            let (page, id) = try await engine.signIn()
            signInID = id
            phase = .signingIn
            NSWorkspace.shared.open(page)
        } catch {
            problem = error.localizedDescription
        }
    }

    func cancelSignIn() async {
        guard phase == .signingIn else { return }
        phase = .signedOut
        if let id = signInID { _ = try? await engine?.request("account/login/cancel", ["loginId": id]) }
        signInID = nil
    }

    func signOut() async {
        do {
            try await engine?.signOut()
            (usage, models) = (nil, [])
            phase = .signedOut
        } catch { problem = error.localizedDescription }
    }

    // MARK: Sending

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, let card = desk.waiting(in: current.id) {
            draft = ""
            return desk.reply(card, text)
        }
        guard phase == .ready, !text.isEmpty, !isWorking, let engine else { return }
        var chat = current
        var rewind: String?
        if let editing, let index = chat.messages.firstIndex(where: { $0.id == editing }) {
            rewind = chat.messages[index].turn
            // Codex never heard a message whose exchange has no name.
            chat.messages.removeSubrange(index...)
        }
        editing = nil
        draft = ""
        if chat.messages.isEmpty, chat.title == AgentChat.untitled {
            chat.title = String((text.split(separator: "\n").first.map(String.init) ?? text).prefix(60))
        }
        chat.messages += [.person(text), AgentMessage(role: .agent, state: .working)]
        chat.updated = Date()
        chats.removeAll { $0.id == chat.id }
        chats.insert(chat, at: 0)
        selection = chat.id
        if blank.id == chat.id { blank = AgentChat(model: chat.model, effort: chat.effort) }
        work[chat.id] = Work()
        persist(chat)
        Task { await deliver(text, chat.id, rewind: rewind, engine) }
    }

    private func deliver(_ text: String, _ id: UUID, rewind: String?, _ engine: CodexEngine) async {
        do {
            guard let chat = chats.first(where: { $0.id == id }) else { return }
            var earlier = ""
            var thread = chat.thread
            if let known = thread, !opened.contains(known) {
                // Codex may no longer have it, for example after its folder was removed.
                thread = try? await engine.open(thread: known, instructions: AgentInstructions.text)
            }
            if let known = thread, let rewind {
                do { try await engine.rewind(thread: known, before: rewind) } catch { thread = nil }
            }
            if thread == nil {
                thread = try await engine.open(thread: nil, instructions: AgentInstructions.text)
                earlier = Self.transcript(chat.messages.dropLast(2))
            }
            guard let thread else { return }
            opened.insert(thread)
            update(id) { $0.thread = thread }
            guard let job = work[id] else { return }
            if job.stopping { return finish(id, .stopped) }
            let known = knownProjects()
            func label(_ project: String?) -> String? {
                project.flatMap { id in known.first { $0.projectID == id }.map { "\($0.name) (ID \(id))" } }
            }
            let context = AgentInstructions.context(scope: chat.scope.map { label($0) ?? $0 }, openProject: label(openProjectID()), earlier: earlier)
            let turn = try await engine.send(text, context: context, thread: thread,
                                             model: models.first { $0.id == chat.model }?.id, effort: chat.effort)
            update(id) { chat in
                for index in chat.messages.indices.suffix(2) { chat.messages[index].turn = turn }
            }
            guard work[id] != nil else { return }
            work[id]?.turn = turn
            if work[id]?.stopping == true { await engine.interrupt(thread: thread, turn: turn) }
        } catch {
            let problem = error as? AgentProblem
            if problem?.kind == .signedOut { phase = .signedOut }
            finish(id, .failed, error.localizedDescription)
        }
    }

    private static func transcript(_ messages: ArraySlice<AgentMessage>) -> String {
        guard !messages.isEmpty else { return "" }
        let lines = messages.map { message in
            let cards = message.parts.compactMap(\.card).map { "\n[\($0.summary)]" }.joined()
            return (message.role == .person ? "Person: " : "You: ") + message.text + cards
        }.joined(separator: "\n\n")
        return "\n\nThis chat continues an earlier one. What was said before:\n\n" + lines.suffix(20_000)
    }

    func stop() { stop(current.id) }

    private func stop(_ id: UUID) {
        guard work[id] != nil else { return }
        work[id]?.stopping = true
        desk.close(chat: id)
        guard let turn = work[id]?.turn, let thread = chats.first(where: { $0.id == id })?.thread else { return }
        Task { await engine?.interrupt(thread: thread, turn: turn) }
    }

    /// Only the newest message can be changed, which keeps the chat one line of talk.
    func canEdit(_ message: AgentMessage) -> Bool {
        phase == .ready && !isWorking && message.id == current.messages.last { $0.role == .person }?.id
    }

    func edit(_ message: AgentMessage) {
        guard canEdit(message) else { return }
        editing = message.id
        draft = message.text
    }

    func cancelEdit() {
        guard editing != nil else { return }
        editing = nil
        draft = ""
    }

    func tryAgain() {
        guard let message = current.messages.last(where: { $0.role == .person }), canEdit(message) else { return }
        edit(message)
        send()
    }

    // MARK: Receiving

    private func receive(_ event: AgentEngineEvent, from source: CodexEngine) {
        guard source === engine else { return }
        switch event {
        case .text(let thread, let item, let delta):
            arriving[thread, default: [:]][item, default: ""] += delta
            flushSoon()
        case .finishedText(let thread, let item, let text):
            arriving[thread]?[item] = nil
            startRevealing(thread, item)
            reply(thread) { $0.edit(item, kind: .text) { ($0.text, $0.state) = (text, .done) } }
        case .note(let thread, let item):
            reply(thread) { $0.edit(item, kind: .text) { $0.isNote = true } }
            revealing[item] = nil
        case .stepStarted(let thread, let step), .stepFinished(let thread, let step):
            flush()
            let finished = if case .stepFinished = event { true } else { false }
            if [AgentToolbox.propose, AgentToolbox.ask].contains(step.tool) {
                // Its card says everything. Only one that never became a card is worth a line.
                guard finished, step.failed, let chat = chats.first(where: { $0.thread == thread }), work[chat.id]?.stopping == false else { return }
                return reply(thread) { $0.edit(step.id, kind: .step) { ($0.text, $0.state) = ("Prepared a change that can't be made", .failed) } }
            }
            let title = AgentTool(rawValue: step.tool)?.title(project: name(of: step.arguments["project"]),
                                                              id: step.arguments["id"]?.stringValue) ?? "Used a tool"
            let detail = Self.detail(step.arguments)
            reply(thread) {
                $0.edit(step.id, kind: .step) { part in
                    part.text = title
                    part.detail = detail
                    part.state = !finished ? .running : step.failed ? .failed : .done
                }
            }
        case .refused(let thread):
            guard let thread else { return }
            reply(thread) {
                $0.edit("refused", kind: .step) { ($0.text, $0.state) = ("Blocked something OutBuild doesn't allow", .failed) }
            }
        case .turnFinished(let thread, let turn, let status, let problem):
            flush()
            guard let chat = chats.first(where: { $0.thread == thread }), work[chat.id] != nil,
                  work[chat.id]?.turn == nil || work[chat.id]?.turn == turn else { return }
            switch status {
            case "completed": finish(chat.id, .done)
            case "interrupted": finish(chat.id, .stopped)
            default: finish(chat.id, .failed, problem?.message ?? "Codex could not finish the reply.")
            }
            if problem?.kind == .signedOut { phase = .signedOut }
        case .signInFinished(let problem):
            guard phase == .signingIn else { return }
            signInID = nil
            self.problem = problem
            phase = .signedOut
            if problem == nil { refreshAccount(source) }
        case .accountChanged:
            if phase == .signedOut { refreshAccount(source) }
        case .usage(let usage):
            self.usage = usage
        case .stopped:
            disconnect()
            phase = .failed("Codex stopped.")
        }
    }

    /// What a step asked for, beyond the project and item in its title.
    private static func detail(_ arguments: AnyJSON) -> String? {
        guard case .object(let values) = arguments else { return nil }
        let words = values.filter { !["project", "id", "cursor"].contains($0.key) }.sorted { $0.key < $1.key }
            .compactMap { key, value -> String? in
                let key = key.replacingOccurrences(of: "_", with: " ")
                if case .bool(let isOn) = value { return isOn ? key : nil }
                return "\(key): \(value.intValue.map(String.init) ?? value.prettyPrinted)"
            }
        return words.isEmpty ? nil : words.joined(separator: ", ")
    }

    private func refreshAccount(_ engine: CodexEngine) {
        Task {
            do {
                try await loadAccount(engine)
            } catch { problem = error.localizedDescription }
        }
    }

    private func reply(_ thread: String, _ change: (inout AgentMessage) -> Void) {
        guard let chat = chats.first(where: { $0.thread == thread }), work[chat.id] != nil else { return }
        update(chat.id, save: false) { chat in
            guard let last = chat.messages.indices.last, chat.messages[last].role == .agent else { return }
            change(&chat.messages[last])
        }
    }

    /// Words arrive faster than the screen needs them.
    private func flushSoon() {
        guard !flushing else { return }
        flushing = true
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            flushing = false
            flush()
        }
    }

    private func flush() {
        let words = arriving
        arriving = [:]
        for (thread, items) in words {
            for item in items.keys { startRevealing(thread, item) }
            reply(thread) { message in
                for (item, text) in items { message.edit(item, kind: .text) { $0.text += text } }
            }
        }
    }

    /// Only text that arrives while it can be watched appears gradually.
    private func startRevealing(_ thread: String, _ item: String) {
        guard isOnScreen, let chat = chats.first(where: { $0.thread == thread }), chat.id == selection, work[chat.id] != nil,
              chat.messages.last?.parts.first(where: { $0.id == item }).map({ $0.text.isEmpty && $0.isNote != true }) != false else { return }
        revealing[item] = AgentReveal()
    }

    func finishRevealing(_ item: String) { revealing[item] = nil }

    private func finish(_ id: UUID, _ state: AgentMessage.State, _ problem: String? = nil) {
        desk.close(chat: id)
        work[id] = nil
        if state != .stopped, !isOnScreen || selection != id { unseen.insert(id) }
        // A stopped reply shows what arrived at once.
        if state == .stopped { revealing = [:] }
        update(id) { chat in
            chat.updated = Date()
            guard let last = chat.messages.indices.last, chat.messages[last].state == .working else { return }
            chat.messages[last].finish(state, problem: problem)
        }
    }
}

extension DiscoveredProject {
    var isTeam: Bool { runtimeMode?.lowercased() == "service" }
}
