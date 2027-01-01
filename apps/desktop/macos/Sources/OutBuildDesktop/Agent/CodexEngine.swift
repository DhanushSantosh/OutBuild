import Foundation

/// What a provider's program tells the chat.
enum AgentEngineEvent: Sendable {
    struct Step: Sendable {
        let id: String
        let tool: String
        let arguments: AnyJSON
        var failed = false
    }

    case text(thread: String, item: String, delta: String)
    case finishedText(thread: String, item: String, text: String)
    /// This text will be a note between steps, not the answer.
    case note(thread: String, item: String)
    case stepStarted(thread: String, Step)
    case stepFinished(thread: String, Step)
    /// The program asked for something OutBuild never allows.
    case refused(thread: String?)
    case turnFinished(thread: String, turn: String, status: String, problem: AgentProblem?)
    case signInFinished(problem: String?)
    case accountChanged
    case usage(AgentUsage)
    case stopped
}

struct AgentProblem: Error, LocalizedError, Equatable, Sendable {
    enum Kind: Sendable { case signedOut, limit, tooLong, other }
    var kind = Kind.other
    let message: String
    var errorDescription: String? { message }
}

struct AgentUsage: Equatable, Sendable {
    let percent: Int
    let resets: Date?

    /// The window that will run out first.
    init?(_ limits: AnyJSON?) {
        let windows = [limits?["primary"], limits?["secondary"]].compactMap { window -> (Int, Date?)? in
            guard let percent = window?["usedPercent"]?.intValue else { return nil }
            return (percent, window?["resetsAt"]?.intValue.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        guard let tightest = windows.max(by: { $0.0 < $1.0 }) else { return nil }
        (percent, resets) = tightest
    }
}

struct AgentModel: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let detail: String
    let efforts: [String]
    let defaultEffort: String
    let isDefault: Bool
}

/// Runs the person's own, unmodified Codex and talks to it over its documented
/// app-server protocol (RFC 0056). Codex signs in by itself and keeps its own
/// credentials, in a folder OutBuild gives it and never reads.
final class CodexEngine: @unchecked Sendable {
    struct Setup: Sendable {
        var program: URL
        /// Codex's settings, sign-in and transcripts for OutBuild, apart from the
        /// person's own. So none of their tools, hooks or plugins are loaded.
        var home: URL
        /// The one folder Codex may read. It is empty.
        var workspace: URL
        var relay: URL
        var socketPath: String
        var socketSecret: String
        /// For tests only.
        var extraArguments: [String] = []
    }

    /// The ID that signs what it does in a project. It names the program behind it (RFC 0039).
    static let agentID = "codex-outbuild"
    /// A change waits this many seconds for the person's answer.
    static let patience = 86_400
    static let permissionProfile = "outbuild"
    /// Built-in abilities the agent has no use for.
    static let disabledFeatures = [
        "shell_tool", "unified_exec", "apps", "plugins", "multi_agent", "image_generation",
        "browser_use", "computer_use", "hooks", "memories", "goals"
    ]

    let events: AsyncStream<AgentEngineEvent>
    private let continuation: AsyncStream<AgentEngineEvent>.Continuation
    private let setup: Setup
    private let process = Process()
    private let input = Pipe()
    private let lock = NSLock()
    /// Apart from `lock`, so a full pipe never stops answers from being read.
    private let writing = NSLock()
    private var nextID = 0
    private var waiting: [Int: CheckedContinuation<AnyJSON, Error>] = [:]
    private var closed = false
    private var ended = false

    init(_ setup: Setup) {
        self.setup = setup
        (events, continuation) = AsyncStream.makeStream()
    }

    // MARK: Finding and starting the program

    /// Codex where its installers put it. An app has no shell `PATH` to search.
    static func installedProgram(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        if let path = environment["OUTBUILD_DESKTOP_CODEX"], path.hasPrefix("/") { return program(at: URL(fileURLWithPath: path)) }
        let places = [".local/bin", ".bun/bin", ".npm-global/bin", ".volta/bin"].map { home.appendingPathComponent($0) }
            + ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
        return places.lazy.compactMap { program(at: $0.appendingPathComponent("codex")) }.first
    }

    /// The real file behind a link. Codex's own sandbox stops it from starting
    /// through a link, and npm's launcher is a script in front of the program.
    private static func program(at url: URL) -> URL? {
        let files = FileManager.default
        let real = url.resolvingSymlinksInPath()
        guard files.isExecutableFile(atPath: real.path) else { return nil }
        guard real.pathExtension == "js" else { return real }
        let package = real.deletingLastPathComponent().deletingLastPathComponent()
        return files.enumerator(at: package, includingPropertiesForKeys: [.isRegularFileKey])?.lazy
            .compactMap { $0 as? URL }
            .first { $0.lastPathComponent == "codex" && files.isExecutableFile(atPath: $0.path)
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    var arguments: [String] {
        func quoted(_ text: String) -> String {
            let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return String(decoding: data ?? Data("\"\"".utf8), as: UTF8.self)
        }
        let server = "mcp_servers.\(AgentToolbox.server)"
        let readable = [setup.program.path, setup.workspace.resolvingSymlinksInPath().path]
            .map { ",\(quoted($0))=\"read\"" }.joined()
        let settings = [
            "default_permissions=\(quoted(Self.permissionProfile))",
            "permissions.\(Self.permissionProfile).filesystem={\":root\"=\"deny\",\":minimal\"=\"read\"\(readable)}",
            "permissions.\(Self.permissionProfile).network.enabled=false",
            "web_search=\"disabled\"",
            "\(server).command=\(quoted(setup.relay.path))",
            "\(server).args=[\(quoted(AgentRelay.argument))]",
            "\(server).env_vars=[\(quoted(AgentRelay.socketVariable)),\(quoted(AgentRelay.secretVariable))]",
            "\(server).required=true",
            "\(server).tool_timeout_sec=\(Self.patience)"
        ]
        return ["app-server"] + settings.flatMap { ["-c", $0] }
            + Self.disabledFeatures.flatMap { ["--disable", $0] } + setup.extraArguments
    }

    /// Only what Codex needs. Nothing that names an OutBuild identity, and no API
    /// key that would bill something other than the person's plan.
    var environment: [String: String] {
        let own = ProcessInfo.processInfo.environment
        var result = own.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"].contains($0.key) }
        result["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        result["CODEX_HOME"] = setup.home.path
        result[AgentRelay.socketVariable] = setup.socketPath
        result[AgentRelay.secretVariable] = setup.socketSecret
        return result
    }

    func start() async throws {
        for folder in [setup.home, setup.workspace] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let output = Pipe()
        process.executableURL = setup.program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = setup.workspace
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // `stop` can come from the main thread at any moment, and nothing may
        // touch the pipe or launch the program after it.
        try lock.withLock {
            guard !closed else { throw AgentProblem(message: "Codex stopped.") }
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
        }
        Thread.detachNewThread { [self] in
            var reader = LineReader()
            while true {
                let bytes = output.fileHandleForReading.availableData
                guard !bytes.isEmpty, let lines = try? reader.read(bytes) else { break }
                lines.forEach(receive)
            }
            end()
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        _ = try await request("initialize", ["clientInfo": ["name": "outbuild", "title": "OutBuild", "version": version]])
        send(["method": "initialized"])
    }

    func stop() {
        lock.withLock {
            closed = true
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
    }

    private func end() {
        let left = lock.withLock {
            ended = true
            defer { waiting = [:] }
            return waiting
        }
        for answer in left.values { answer.resume(throwing: AgentProblem(message: "Codex stopped.")) }
        if process.isRunning { process.terminate() }
        continuation.yield(.stopped)
        continuation.finish()
    }

    // MARK: Messages

    func request(_ method: String, _ parameters: [String: Any] = [:]) async throws -> AnyJSON {
        try await withCheckedThrowingContinuation { answer in
            let id: Int? = lock.withLock {
                guard !ended else { return nil }
                nextID += 1
                waiting[nextID] = answer
                return nextID
            }
            guard let id else { return answer.resume(throwing: AgentProblem(message: "Codex stopped.")) }
            send(["id": id, "method": method, "params": parameters])
        }
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return }
        // A failed write means the program is gone, which the reader reports.
        writing.withLock { try? input.fileHandleForWriting.write(contentsOf: data + [0x0a]) }
    }

    private func receive(_ line: Data) {
        guard let message = try? JSONDecoder().decode(AnyJSON.self, from: line) else { return }
        let parameters = message["params"] ?? .null
        switch (message["id"], message["method"]?.stringValue) {
        case (let id?, let method?):
            refuse(id, method, parameters)
        case (let id?, nil):
            guard let number = id.intValue, let answer = lock.withLock({ waiting.removeValue(forKey: number) }) else { return }
            if let error = message["error"], error != .null {
                answer.resume(throwing: AgentProblem(message: error["message"]?.stringValue ?? "Codex could not do that."))
            } else {
                answer.resume(returning: message["result"] ?? .null)
            }
        case (nil, let method?):
            notice(method, parameters)
        default: break
        }
    }

    /// Codex asks before it runs a command, changes a file or reaches further.
    /// The answer is always no: OutBuild asks the person itself, with its own cards.
    private func refuse(_ id: AnyJSON, _ method: String, _ parameters: AnyJSON) {
        var answer: [String: Any] = ["id": id.foundation is Double ? id.intValue as Any : id.foundation]
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            answer["result"] = ["decision": "decline"]
        case "mcpServer/elicitation/request":
            answer["result"] = ["action": "decline", "content": NSNull()]
        default:
            answer["error"] = ["code": -32601, "message": "OutBuild does not allow this."]
        }
        send(answer)
        continuation.yield(.refused(thread: parameters["threadId"]?.stringValue))
    }

    private func notice(_ method: String, _ parameters: AnyJSON) {
        let thread = parameters["threadId"]?.stringValue
        switch method {
        case "item/agentMessage/delta":
            guard let thread, let item = parameters["itemId"]?.stringValue, let delta = parameters["delta"]?.stringValue else { return }
            continuation.yield(.text(thread: thread, item: item, delta: delta))
        case "item/started", "item/completed":
            guard let thread, let item = parameters["item"], let id = item["id"]?.stringValue else { return }
            let done = method == "item/completed"
            if item["type"]?.stringValue == "agentMessage", item["phase"]?.stringValue == "commentary" {
                continuation.yield(.note(thread: thread, item: id))
            }
            switch item["type"]?.stringValue {
            case "agentMessage" where done:
                continuation.yield(.finishedText(thread: thread, item: id, text: item["text"]?.stringValue ?? ""))
            case "mcpToolCall":
                let step = AgentEngineEvent.Step(id: id, tool: item["tool"]?.stringValue ?? "", arguments: item["arguments"] ?? .null,
                                                 failed: item["status"]?.stringValue == "failed" || item["result"]?["isError"]?.boolValue == true)
                continuation.yield(done ? .stepFinished(thread: thread, step) : .stepStarted(thread: thread, step))
            default: break
            }
        case "turn/completed":
            guard let thread, let turn = parameters["turn"], let id = turn["id"]?.stringValue else { return }
            continuation.yield(.turnFinished(thread: thread, turn: id, status: turn["status"]?.stringValue ?? "failed",
                                             problem: Self.problem(turn["error"])))
        case "account/login/completed":
            let worked = parameters["success"]?.boolValue == true
            continuation.yield(.signInFinished(problem: worked ? nil : parameters["error"]?.stringValue ?? "The sign-in didn't finish."))
        case "account/updated":
            continuation.yield(.accountChanged)
        case "account/rateLimits/updated":
            if let usage = AgentUsage(parameters["rateLimits"]) { continuation.yield(.usage(usage)) }
        default: break
        }
    }

    static func problem(_ error: AnyJSON?) -> AgentProblem? {
        guard let error, error != .null else { return nil }
        let message = error["message"]?.stringValue ?? "Codex could not finish the reply."
        return switch error["codexErrorInfo"]?.stringValue {
        case "unauthorized": AgentProblem(kind: .signedOut, message: "Your ChatGPT sign-in ended. Sign in again to continue.")
        case "usageLimitExceeded", "rateLimitExceeded", "sessionBudgetExceeded":
            AgentProblem(kind: .limit, message: "You've reached your ChatGPT plan's limit for now.")
        case "contextWindowExceeded": AgentProblem(kind: .tooLong, message: "This chat is too long to continue. Start a new one.")
        default: AgentProblem(message: message)
        }
    }

    // MARK: What the chat asks for

    /// Whether the person is signed in with their plan.
    func isSignedIn() async throws -> Bool {
        let account = try await request("account/read", ["refreshToken": false])["account"]
        return account != nil && account != .null
    }

    /// Codex runs the sign-in. This returns its page for the browser.
    func signIn() async throws -> (page: URL, id: String) {
        let answer = try await request("account/login/start", [
            "type": "chatgpt", "useHostedLoginSuccessPage": true, "appBrand": "chatgpt"
        ])
        guard let page = answer["authUrl"]?.stringValue.flatMap(URL.init), Self.isSignInPage(page),
              let id = answer["loginId"]?.stringValue else {
            throw AgentProblem(message: "Codex returned an unexpected sign-in page, so OutBuild didn't open it.")
        }
        return (page, id)
    }

    static func isSignInPage(_ page: URL) -> Bool {
        page.scheme == "https" && ["auth.openai.com", "chatgpt.com"].contains(page.host())
    }

    func models() async throws -> [AgentModel] {
        let answer = try await request("model/list")
        guard case .array(let models)? = answer["data"] else { return [] }
        return models.compactMap { model in
            guard let id = model["model"]?.stringValue, let name = model["displayName"]?.stringValue,
                  model["hidden"]?.boolValue != true else { return nil }
            var efforts: [String] = []
            if case .array(let options)? = model["supportedReasoningEfforts"] {
                efforts = options.compactMap { $0["reasoningEffort"]?.stringValue }
            }
            return AgentModel(id: id, name: name, detail: model["description"]?.stringValue ?? "", efforts: efforts,
                              defaultEffort: model["defaultReasoningEffort"]?.stringValue ?? efforts.first ?? "",
                              isDefault: model["isDefault"]?.boolValue == true)
        }
    }

    func usage() async throws -> AgentUsage? {
        AgentUsage(try await request("account/rateLimits/read")["rateLimits"])
    }

    /// Starts a conversation, or continues one, and checks that the limits hold
    /// before anything is sent to it.
    func open(thread: String?, instructions: String) async throws -> String {
        var parameters: [String: Any] = [
            "cwd": setup.workspace.resolvingSymlinksInPath().path, "approvalPolicy": "on-request", "baseInstructions": instructions
        ]
        if let thread {
            parameters["threadId"] = thread
            parameters["excludeTurns"] = true
        }
        let answer = try await request(thread == nil ? "thread/start" : "thread/resume", parameters)
        guard let id = answer["thread"]?["id"]?.stringValue else { throw AgentProblem(message: "Codex could not start the chat.") }
        do {
            try await checkLimits(answer, id)
        } catch {
            if thread == nil { await delete(thread: id) }
            throw error
        }
        return id
    }

    private func checkLimits(_ answer: AnyJSON, _ id: String) async throws {
        guard answer["activePermissionProfile"]?["id"]?.stringValue == Self.permissionProfile,
              answer["sandbox"]?["type"]?.stringValue == "readOnly", answer["sandbox"]?["networkAccess"]?.boolValue == false else {
            throw AgentProblem(message: "This version of Codex did not accept OutBuild's limits, so the agent won't run. Update Codex, then try again.")
        }
        guard case .array(let servers)? = try await request("mcpServerStatus/list", ["threadId": id])["data"],
              servers.filter({ $0["runtimeStatus"]?.stringValue != "disabled" }).map({ $0["name"]?.stringValue }) == [AgentToolbox.server] else {
            throw AgentProblem(message: "Codex loaded tools that aren't OutBuild's, so the agent won't run.")
        }
    }

    func send(_ text: String, context: String, thread: String, model: String?, effort: String?) async throws -> String {
        var parameters: [String: Any] = [
            "threadId": thread, "input": [["type": "text", "text": context], ["type": "text", "text": text]]
        ]
        if let model { parameters["model"] = model }
        if let effort { parameters["effort"] = effort }
        guard let turn = try await request("turn/start", parameters)["turn"]?["id"]?.stringValue else {
            throw AgentProblem(message: "Codex could not start a reply.")
        }
        return turn
    }

    func interrupt(thread: String, turn: String) async {
        _ = try? await request("turn/interrupt", ["threadId": thread, "turnId": turn])
    }

    /// Forgets a message and everything after it.
    func rewind(thread: String, before turn: String) async throws {
        _ = try await request("thread/revert", ["threadId": thread, "beforeTurnId": turn])
    }

    func delete(thread: String) async {
        _ = try? await request("thread/delete", ["threadId": thread])
    }

    func signOut() async throws { _ = try await request("account/logout") }
}
