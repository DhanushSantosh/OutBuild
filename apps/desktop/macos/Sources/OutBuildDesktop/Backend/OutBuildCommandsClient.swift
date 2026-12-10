import Foundation

// MARK: - Typed CLI Requests

extension OutBuildClient {
    struct FullHydrationBundle: Sendable {
        var fullState: FullProjectState?
        var inboxMessages: [String: InboxMessage] = [:]
        var providerListings: [String: ProviderListing] = [:]
        var drafts: [LocalDraft] = []
        var history: [HistoryEntry] = []
    }

    func fetchFullHydrationBundle() async -> FullHydrationBundle {
        async let stateTask = tryOptional(FullProjectState.self, ["status"])
        async let inboxTask = tryFallback([String: InboxMessage].self, ["message", "inbox"], fallback: [:])
        async let providersTask = tryFallback([String: ProviderListing].self, ["provider", "list"], fallback: [:])
        async let draftsTask = tryFallback(DraftListResult.self, ["draft", "list"], fallback: DraftListResult(drafts: [], authoritative: false))
        async let historyTask = tryFallback(SignedHistoryPage.self, ["history", "--all"], fallback: SignedHistoryPage(items: [], next_cursor: nil))

        let (st, inbox, prov, dr, hist) = await (stateTask, inboxTask, providersTask, draftsTask, historyTask)
        let newestHistory = Array((hist.items ?? []).sorted { $0.event.sequence > $1.event.sequence }.prefix(200))
        return FullHydrationBundle(
            fullState: st,
            inboxMessages: inbox,
            providerListings: prov,
            drafts: dr.drafts ?? [],
            history: newestHistory
        )
    }

    private func tryFallback<T: Decodable & Sendable>(_ type: T.Type, _ command: [String], fallback: T) async -> T {
        (try? await request(command)) ?? fallback
    }

    private func tryOptional<T: Decodable & Sendable>(_ type: T.Type, _ command: [String]) async -> T? {
        try? await request(command)
    }

    // MARK: Messages (post, ack, reject, complete, resolve, show)

    func postMessage(
        kind: String,
        to recipients: [String],
        subject: String,
        body: String,
        taskID: String? = nil,
        requestApproval: Bool = false,
        approvalReason: String? = nil
    ) async throws -> AnyJSON {
        var args = ["message", "post", "--kind", kind, "--subject", subject, "--body", body]
        for r in recipients where !r.trimmingCharacters(in: .whitespaces).isEmpty {
            args += ["--to", r.trimmingCharacters(in: .whitespaces)]
        }
        if let taskID, !taskID.isEmpty { args += ["--task", taskID] }
        if requestApproval {
            args.append("--request-approval")
            if let approvalReason, !approvalReason.isEmpty { args += ["--approval-reason", approvalReason] }
        }
        return try await request(args)
    }

    func respondToMessage(id: String, verb: String) async throws -> AnyJSON {
        try await request(["message", verb, "--id", id])
    }

    // MARK: Tasks (create, offer, claim, renew, start, block, review, complete, cancel, handoff, takeover, lock)

    func createTask(
        id: String? = nil,
        title: String,
        summary: String,
        branch: String,
        repository: String,
        worktree: String,
        resources: [String],
        risk: String,
        externalRef: String
    ) async throws -> AnyJSON {
        var args = ["task", "create", "--title", title]
        if let id, !id.isEmpty { args += ["--id", id] }
        if !summary.isEmpty { args += ["--summary", summary] }
        if !branch.isEmpty { args += ["--branch", branch] }
        if !repository.isEmpty { args += ["--repository", repository] }
        if !worktree.isEmpty { args += ["--worktree", worktree] }
        for res in resources where !res.isEmpty { args += ["--resource", res] }
        if !risk.isEmpty { args += ["--risk", risk] }
        if !externalRef.isEmpty { args += ["--external-ref", externalRef] }
        return try await request(args)
    }

    func offerTask(id: String, to actor: String, expiresIn: String = "1h") async throws -> AnyJSON {
        try await request(["task", "offer", "--id", id, "--to", actor, "--expires-in", expiresIn])
    }

    func claimTask(id: String, worktree: String? = nil) async throws -> AnyJSON {
        var args = ["task", "claim", "--id", id]
        if let worktree, !worktree.isEmpty { args += ["--worktree", worktree] }
        return try await request(args)
    }

    func renewTask(id: String, progress: String) async throws -> AnyJSON {
        var args = ["task", "renew", "--id", id]
        if !progress.isEmpty { args += ["--progress", progress] }
        return try await request(args)
    }

    func transitionTask(id: String, verb: String, summary: String? = nil) async throws -> AnyJSON {
        var args = ["task", verb, "--id", id]
        if let summary, !summary.isEmpty { args += ["--summary", summary] }
        return try await request(args)
    }

    func handoffTask(id: String, to actor: String, summary: String, accept: Bool = false) async throws -> AnyJSON {
        var args = ["task", "handoff", "--id", id]
        if accept {
            args.append("--accept")
        } else {
            args += ["--to", actor]
        }
        if !summary.isEmpty { args += ["--summary", summary] }
        return try await request(args)
    }

    func lockWorktree(worktree: String, note: String, duration: String = "2h") async throws -> AnyJSON {
        var args = ["task", "lock", "--worktree", worktree, "--duration", duration]
        if !note.isEmpty { args += ["--note", note] }
        return try await request(args)
    }

    // MARK: Invocations & Policies

    func requestInvocation(
        to target: String,
        instruction: String,
        expectedResult: String,
        priority: String,
        consumerMode: String,
        taskID: String,
        runtimeID: String,
        scopes: [String],
        expiresIn: String
    ) async throws -> AnyJSON {
        var args = ["invocation", "request", "--to", target, "--instruction", instruction, "--priority", priority]
        if !expectedResult.isEmpty { args += ["--expected-result", expectedResult] }
        if !consumerMode.isEmpty { args += ["--consumer", consumerMode] }
        if !taskID.isEmpty { args += ["--task", taskID] }
        if !runtimeID.isEmpty { args += ["--runtime", runtimeID] }
        for s in scopes where !s.isEmpty { args += ["--scope", s] }
        if !expiresIn.isEmpty { args += ["--expires-in", expiresIn] }
        return try await request(args)
    }

    func inspectInvocation(id: String) async throws -> AnyJSON {
        try await request(["invocation", "inspect", "--id", id])
    }

    func nextInvocation(runtimeID: String? = nil, claim: Bool = false) async throws -> AnyJSON {
        var args = ["invocation", "next"]
        if let runtimeID, !runtimeID.isEmpty { args += ["--runtime", runtimeID] }
        let next: AnyJSON = try await request(args)
        guard claim else { return next }
        guard let runtimeID, !runtimeID.isEmpty else {
            throw Failure(message: "Select a runtime before claiming an invocation.")
        }
        guard let id = next["invocation"]?["id"]?.stringValue, !id.isEmpty else {
            throw Failure(message: "No invocation is available for this runtime.")
        }
        return try await request(["invocation", "claim", "--id", id, "--runtime", runtimeID])
    }

    func transitionInvocation(id: String, verb: String, summary: String = "", reason: String = "", runtimeID: String = "", retryIn: String = "") async throws -> AnyJSON {
        var args = ["invocation", verb, "--id", id]
        if !summary.isEmpty { args += ["--summary", summary] }
        if !reason.isEmpty { args += ["--reason", reason] }
        if !runtimeID.isEmpty { args += ["--runtime", runtimeID] }
        if !retryIn.isEmpty { args += ["--retry-in", retryIn] }
        return try await request(args)
    }

    func setInvocationPolicy(
        agentID: String,
        mode: String,
        defaultConsumer: String,
        trustedActors: [String],
        allowedScopes: [String],
        requireHumanForSensitive: Bool
    ) async throws -> AnyJSON {
        var args = ["invocation", "policy", "set", "--agent", agentID, "--mode", mode]
        if !defaultConsumer.isEmpty { args += ["--default-consumer", defaultConsumer] }
        for actor in trustedActors where !actor.isEmpty { args += ["--trusted-actor", actor] }
        for scope in allowedScopes where !scope.isEmpty { args += ["--scope", scope] }
        args += ["--require-human-for-sensitive=\(requireHumanForSensitive)"]
        return try await request(args)
    }

    // MARK: Documents, Drafts, Artifacts

    func createDocument(id: String, title: String, body: String, tags: [String], notify: [String]) async throws -> AnyJSON {
        var args = ["document", "create", "--title", title, "--body", body]
        if !id.isEmpty { args += ["--id", id] }
        for t in tags where !t.isEmpty { args += ["--tag", t] }
        for n in notify where !n.isEmpty { args += ["--notify", n] }
        return try await request(args)
    }

    func updateDocument(id: String, title: String, body: String, baseVersion: Int, tags: [String]) async throws -> AnyJSON {
        var args = ["document", "update", "--id", id, "--title", title, "--body", body, "--base-version", "\(baseVersion)"]
        for t in tags where !t.isEmpty { args += ["--tag", t] }
        return try await request(args)
    }

    func supersedeDocument(id: String, replacementID: String) async throws -> AnyJSON {
        try await request(["document", "supersede", "--id", id, "--replacement", replacementID])
    }

    func notifyDocument(id: String, principals: [String]) async throws -> AnyJSON {
        var args = ["document", "notify", "--id", id]
        for p in principals where !p.isEmpty { args += ["--notify", p] }
        return try await request(args)
    }

    func saveDraft(id: String, kind: String, body: String) async throws -> AnyJSON {
        try await request(["draft", "save", "--id", id, "--kind", kind, "--body", body])
    }

    func deleteDraft(id: String) async throws -> AnyJSON {
        try await request(["draft", "delete", "--id", id])
    }

    func addArtifact(path: String) async throws -> AnyJSON {
        try await request(["artifact", "add", "--path", path])
    }

    func verifyArtifact(sha256: String) async throws -> AnyJSON {
        try await request(["artifact", "verify", "--sha256", sha256])
    }

    // MARK: Agents, Runtimes, Providers

    func registerAgent(id: String, displayName: String, provider: String, principalType: String) async throws -> AnyJSON {
        var args = ["agent", "register", "--id", id, "--display-name", displayName, "--principal-type", principalType]
        if !provider.isEmpty { args += ["--provider", provider] }
        return try await request(args)
    }

    func renameAgent(id: String, displayName: String) async throws -> AnyJSON {
        try await request(["agent", "rename", "--id", id, "--display-name", displayName])
    }

    func suspendAgent(id: String) async throws -> AnyJSON {
        try await request(["agent", "suspend", "--id", id])
    }

    func saveRuntime(id: String, agentID: String?, kind: String, connector: String, reference: String,
                     maxConcurrent: Int, scopes: [String], capabilities: [String]) async throws -> AnyJSON {
        var args = ["runtime", agentID == nil ? "configure" : "register", "--id", id,
                    "--kind", kind, "--connector", connector, "--max-concurrent", "\(maxConcurrent)"]
        if let agentID { args += ["--agent", agentID] }
        if !reference.isEmpty { args += ["--config-reference", reference] }
        for scope in scopes { args += ["--scope", scope] }
        for capability in capabilities { args += ["--capability", capability] }
        return try await request(args)
    }

    func runtimeOperation(id: String, verb: String, reason: String = "", health: String = "") async throws -> AnyJSON {
        var args = ["runtime", verb, "--id", id]
        if !reason.isEmpty { args += ["--reason", reason] }
        if !health.isEmpty { args += ["--health", health] }
        return try await request(args)
    }

    func verifyRuntimeAdapter(adapter: String, executable: String) async throws -> AnyJSON {
        var args = ["runtime", "verify-adapter", "--adapter", adapter]
        if !executable.isEmpty { args += ["--executable", executable] }
        return try await request(args)
    }

    func addProvider(name: String, displayName: String, description: String) async throws -> AnyJSON {
        var args = ["provider", "add", name]
        if !displayName.isEmpty { args += ["--display-name", displayName] }
        if !description.isEmpty { args += ["--description", description] }
        return try await request(args)
    }

    func retireProvider(name: String, reason: String) async throws -> AnyJSON {
        var args = ["provider", "retire", name]
        if !reason.isEmpty { args += ["--reason", reason] }
        return try await request(args)
    }

    // MARK: Approvals

    func requestApproval(action: String, tier: String, reason: String, affected: [String], expiresIn: String = "24h") async throws -> AnyJSON {
        var args = ["approval", "request", "--action", action, "--tier", tier, "--reason", reason, "--expires-in", expiresIn]
        for a in affected where !a.isEmpty { args += ["--affected", a] }
        return try await request(args)
    }

    func rejectApproval(id: String) async throws -> AnyJSON {
        try await request(["approval", "reject", "--id", id])
    }

    // MARK: Project Ops, Env, Doctor, Config, History, Archive, Upgrade

    func setEnv(key: String, value: String) async throws -> AnyJSON {
        try await request(["env", "set", "--key", key, "--value", value])
    }

    func deleteEnv(key: String) async throws -> AnyJSON {
        try await request(["env", "delete", "--key", key])
    }

    func runDoctor(fix: Bool = false) async throws -> DoctorReport {
        var args = ["doctor", "--explain-config"]
        if fix { args.append("--fix") }
        return try await request(args)
    }

    func fetchConfig() async throws -> AnyJSON {
        try await request(["config"])
    }

    func fetchAgentInstructions() async throws -> AgentInstructionsPayload {
        try await request(["agent-instructions"])
    }

    func fetchUpgradePlan() async throws -> AnyJSON {
        try await request(["project", "upgrade", "plan"])
    }

    func runProjectUpgrade() async throws -> AnyJSON {
        try await request(["project", "upgrade"])
    }

    func archiveProject() async throws -> AnyJSON {
        try await request(["archive"])
    }

    func useProfile(name: String) async throws -> AnyJSON {
        try await request(["profile", "use", "--name", name])
    }

    func searchHistory(actor: String = "", keyFingerprint: String = "", grep: String = "") async throws -> [HistoryEntry] {
        var args = ["history", "--all"]
        if !actor.isEmpty { args += ["--actor", actor] }
        if !keyFingerprint.isEmpty { args += ["--key-fingerprint", keyFingerprint] }
        if !grep.isEmpty { args += ["--grep", grep] }
        let page: SignedHistoryPage = try await request(args)
        return (page.items ?? []).sorted { $0.event.sequence > $1.event.sequence }
    }
}

// MARK: - Non-Project & Raw CLI System Operations (`init`, `version`, `update`, `export`, `completion`)

enum OutBuildSystemClient {
    struct RawOutput: Sendable {
        let status: Int32
        let stdoutData: Data
        let stderrData: Data

        var stdout: String { String(decoding: stdoutData, as: UTF8.self) }
        var stderr: String { String(decoding: stderrData, as: UTF8.self) }
    }

    static func runRaw(
        executable: URL = OutBuildClient.installedCLI,
        arguments: [String], workingDirectory: URL? = nil, timeout: TimeInterval? = nil
    ) async throws -> RawOutput {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw OutBuildClient.Failure(message: "OutBuild CLI not found at \(executable.path).")
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                if let workingDirectory {
                    process.currentDirectoryURL = workingDirectory
                }
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                let exited = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in exited.signal() }
                do {
                    try process.run()
                    let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
                    if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline) }
                    defer { deadline.cancel() }
                    var outData = Data()
                    var errData = Data()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    // The exit callback does not depend on the caller's run loop.
                    // Wait for both output pipes after the child has exited.
                    exited.wait()
                    group.wait()
                    continuation.resume(returning: RawOutput(
                        status: process.terminationStatus,
                        stdoutData: outData,
                        stderrData: errData
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func initProject(at directory: URL, owner: String, mode: String, authorityURL: String, servicePublicKey: String) async throws -> String {
        var args = ["--project", directory.path, "--json", "--non-interactive", "init", "--yes", "--owner", owner, "--mode", mode]
        if mode == "service" {
            args += ["--authority-url", authorityURL, "--service-public-key", servicePublicKey]
        }
        let result = try await runRaw(arguments: args, workingDirectory: directory)
        guard result.status == 0 else {
            throw OutBuildClient.Failure(message: result.stderr.isEmpty ? result.stdout : result.stderr, exitStatus: result.status)
        }
        return result.stdout
    }

    static func exportProject(project: URL, profile: LocalProfile?, format: String, destination: URL) async throws {
        var args = ["--project", project.path]
        if let profile { args += ["--profile", profile.name] }
        args += ["export", format, "--output", destination.path]
        let result = try await runRaw(arguments: args, workingDirectory: project)
        guard result.status == 0 else {
            throw OutBuildClient.Failure(message: result.stderr.isEmpty ? "Export failed." : result.stderr, exitStatus: result.status)
        }
    }

    static func fetchVersion() async -> String {
        guard let result = try? await runRaw(arguments: ["version"]), result.status == 0 else {
            return "Unknown"
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func generateCompletion(shell: String) async throws -> String {
        let result = try await runRaw(arguments: ["completion", shell])
        guard result.status == 0 else {
            throw OutBuildClient.Failure(message: result.stderr.isEmpty ? "Completion generation failed." : result.stderr)
        }
        return result.stdout
    }

    static func checkForCLIUpdate() async throws -> String {
        let result = try await runRaw(arguments: ["update"])
        let combined = [result.stdout, result.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if result.status != 0 {
            throw OutBuildClient.Failure(message: combined.isEmpty ? "Update check failed." : combined)
        }
        return combined.isEmpty ? "CLI is up to date." : combined
    }

    private struct GlobalEnvelope<T: Decodable>: Decodable {
        struct ErrorPayload: Decodable {
            let code: String?
            let message: String?
        }
        let ok: Bool
        let result: T?
        let error: ErrorPayload?
    }

    private static func decodeGlobalEnvelope<T: Decodable>(
        _ type: T.Type,
        from raw: RawOutput,
        fallbackError: String
    ) throws -> T {
        if let data = raw.stdout.data(using: .utf8),
           let envelope = try? JSONDecoder().decode(GlobalEnvelope<T>.self, from: data) {
            if envelope.ok, let result = envelope.result {
                return result
            }
            if let message = envelope.error?.message, !message.isEmpty {
                throw OutBuildClient.Failure(message: message, exitStatus: raw.status)
            }
        }
        let errText = raw.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let outText = raw.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        throw OutBuildClient.Failure(
            message: !errText.isEmpty ? errText : (!outText.isEmpty ? outText : fallbackError),
            exitStatus: raw.status
        )
    }

    /// Discovers every OutBuild-enabled project recorded in local CLI profiles globally (`projectOptional`).
    static func fetchGlobalProfiles(executable: URL = OutBuildClient.installedCLI) async -> GlobalProfilesResult? {
        guard let raw = try? await runRaw(executable: executable, arguments: ["--json", "profile", "list"]),
              raw.status == 0,
              let result = try? decodeGlobalEnvelope(GlobalProfilesResult.self, from: raw, fallbackError: "Failed to list profiles.") else {
            return nil
        }
        return result
    }

    /// Updates `project_root` across all local signing profiles for `projectID` after validating `<directory>/.outbuild/config.json`.
    static func relocateProject(
        projectID: String,
        to directory: URL,
        executable: URL = OutBuildClient.installedCLI
    ) async throws -> RelocateProjectResult {
        let raw = try await runRaw(
            executable: executable,
            arguments: ["--json", "profile", "relocate", "--project-id", projectID, "--path", directory.path]
        )
        return try decodeGlobalEnvelope(RelocateProjectResult.self, from: raw, fallbackError: "Failed to update project directory.")
    }

    /// Removes all local signing profiles and saved credentials for `projectID` on this machine.
    static func removeProjectRegistration(
        projectID: String,
        purgeCredentials: Bool = true,
        executable: URL = OutBuildClient.installedCLI
    ) async throws -> RemoveProjectResult {
        var args = ["--json", "profile", "remove-project", "--project-id", projectID]
        if !purgeCredentials {
            args.append("--purge-credentials=false")
        }
        let raw = try await runRaw(executable: executable, arguments: args)
        return try decodeGlobalEnvelope(RemoveProjectResult.self, from: raw, fallbackError: "Failed to remove project.")
    }

    /// Purely passive filesystem inspection of `<project>/.outbuild/config.json`.
    /// Never launches `outbuild`, starts a daemon, opens a database, or reconciles/migrates state.
    static func inspectPassiveConfig(at url: URL) -> (hasConfig: Bool, config: PassiveProjectConfig?) {
        let configURL = url.appendingPathComponent(".outbuild", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            return (false, nil)
        }
        guard let data = try? Data(contentsOf: configURL),
              let parsed = try? JSONDecoder().decode(PassiveProjectConfig.self, from: data) else {
            return (true, nil)
        }
        return (true, parsed)
    }
}
