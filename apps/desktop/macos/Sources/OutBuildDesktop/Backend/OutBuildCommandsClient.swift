import Foundation

// MARK: - Typed CLI Requests

extension OutBuildClient {
    struct FullHydrationBundle: Sendable {
        var fullState: FullProjectState?
        var inboxMessages: [String: InboxMessage] = [:]
        /// Whether inboxMessages holds every page of the inbox.
        var inboxComplete = false
        var providerListings: [String: ProviderListing] = [:]
        var drafts: [LocalDraft] = []
        var history: [HistoryEntry] = []
    }

    func fetchFullHydrationBundle() async -> FullHydrationBundle {
        async let stateTask = tryOptional(FullProjectState.self, ["status"])
        async let inboxTask = fetchInbox()
        async let providersTask = tryFallback([String: ProviderListing].self, ["provider", "list"], fallback: [:])
        async let draftsTask = tryFallback(DraftListResult.self, ["draft", "list"], fallback: DraftListResult(drafts: [], authoritative: false))
        async let historyTask = tryFallback(SignedHistoryPage.self, ["history", "--all"], fallback: SignedHistoryPage(items: [], next_cursor: nil))

        let (st, inbox, prov, dr, hist) = await (stateTask, inboxTask, providersTask, draftsTask, historyTask)
        let newestHistory = Array((hist.items ?? []).sorted { $0.event.sequence > $1.event.sequence }.prefix(200))
        return FullHydrationBundle(
            fullState: st,
            inboxMessages: inbox.messages,
            inboxComplete: inbox.complete,
            providerListings: prov,
            drafts: dr.drafts ?? [],
            history: newestHistory
        )
    }

    /// Reads every page of the caller's inbox by following next_cursor.
    /// complete is false when a page failed, so callers know older messages
    /// may be missing.
    func fetchInbox(pageSize: Int = 500, maxPages: Int = 1_000) async -> (messages: [String: InboxMessage], complete: Bool) {
        var messages: [String: InboxMessage] = [:]
        var cursor: String?
        var seen = Set<String>()
        for _ in 0..<maxPages {
            var command = ["message", "inbox", "--limit", String(pageSize)]
            if let cursor { command += ["--cursor", cursor] }
            guard let page: (value: [String: InboxMessage], nextCursor: String?) = try? await requestPage(command) else {
                return (messages, false)
            }
            messages.merge(page.value) { _, newer in newer }
            guard let next = page.nextCursor else { return (messages, true) }
            if !seen.insert(next).inserted { return (messages, false) }
            cursor = next
        }
        return (messages, false)
    }

    func reviewTask(id: String, reviewer: String, summary: String) async throws -> AnyJSON {
        var args = ["task", "review", "--id", id, "--reviewer", reviewer]
        if !summary.isEmpty { args += ["--summary", summary] }
        return try await request(args)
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

    func claimTask(id: String, duration: String, worktree: String?) async throws -> AnyJSON {
        var args = ["task", "claim", "--id", id, "--duration", duration]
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



    // MARK: Documents, Drafts, Artifacts

    func createDocument(id: String, title: String, body: String, tags: [String], notify: [String], decision: Bool) async throws -> AnyJSON {
        var args = ["document", "create", "--title", title, "--body", body]
        if decision { args.append("--decision") }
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

    // MARK: Agents, Providers

    func registerAgent(id: String, displayName: String, provider: String, principalType: String) async throws -> AnyJSON {
        var args = ["agent", "register", "--id", id, "--display-name", displayName, "--principal-type", principalType]
        if !provider.isEmpty { args += ["--provider", provider] }
        return try await request(args)
    }

    // MARK: Skills

    func fetchSkills() async throws -> [AgentSkill] {
        try await request(["skill", "list"])
    }

    func fetchSkillContent(_ name: String) async throws -> String {
        struct Skill: Decodable, Sendable { let content: String }
        let skill: Skill = try await request(["skill", "show", name])
        return skill.content
    }

    /// `skill install --check` fails with VALIDATION when a skill is missing or
    /// out of date.
    func skillsAreCurrent() async throws -> Bool {
        do {
            let _: AnyJSON = try await request(["skill", "install", "--check"])
            return true
        } catch let failure as Failure where failure.code == "VALIDATION" {
            return false
        }
    }

    func installSkills() async throws -> AnyJSON {
        try await request(["skill", "install"])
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

    // MARK: Project Ops, Doctor, Config, History, Archive, Upgrade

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

    func archiveProject() async throws -> AnyJSON {
        try await request(["archive"])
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
        if let profile { args += profile.identityArguments(for: ["export"]) }
        args += ["export", format, "--output", destination.path]
        let result = try await runRaw(arguments: args, workingDirectory: project)
        guard result.status == 0 else {
            throw OutBuildClient.Failure(message: result.stderr.isEmpty ? "Export failed." : result.stderr, exitStatus: result.status)
        }
    }

    /// What `outbuild version --json` reports. Only the version is required, so
    /// a CLI that adds or drops a detail still shows the rest.
    struct CLIVersion: Decodable, Equatable, Sendable {
        let version: String
        let build_id: String?
        let schema_version: String?
        let project_format_version: Int?
        let go: String?
        let os: String?
        let arch: String?
        /// Versions of the structured prompt protocol (RFC 0054). A CLI that
        /// predates it reports none.
        var prompt_protocols: [Int]? = nil

        struct Detail: Identifiable, Equatable {
            let label: String
            let value: String
            var id: String { label }
        }

        /// One labeled row per value, leaving out anything the CLI didn't report.
        var details: [Detail] {
            let platform = [os, arch].compactMap { $0 }.joined(separator: "/")
            let rows: [(String, String?)] = [
                ("Version", version),
                ("Build", build_id),
                ("Schema", schema_version),
                ("Project Format", project_format_version.map(String.init)),
                ("Runtime", go),
                ("Platform", platform),
            ]
            return rows.compactMap { label, value in
                guard let value, !value.isEmpty else { return nil }
                return Detail(label: label, value: value)
            }
        }
    }

    static func fetchVersion() async -> CLIVersion? {
        guard let raw = try? await runRaw(arguments: ["--json", "version"]), raw.status == 0 else { return nil }
        return decodeVersion(from: raw)
    }

    static func decodeVersion(from raw: RawOutput) -> CLIVersion? {
        try? decodeGlobalEnvelope(CLIVersion.self, from: raw, fallbackError: "Failed to read the CLI version.")
    }

    static func generateCompletion(shell: String) async throws -> String {
        let result = try await runRaw(arguments: ["completion", shell])
        guard result.status == 0 else {
            throw OutBuildClient.Failure(message: result.stderr.isEmpty ? "Completion generation failed." : result.stderr)
        }
        return result.stdout
    }

    /// Asks whether a newer release exists. `--check` matters: `update --json`
    /// on its own installs without asking (RFC 0054).
    static func checkForUpdate(channel: String, executable: URL = OutBuildClient.installedCLI) async throws -> CLIRelease {
        let raw = try await runRaw(
            executable: executable,
            arguments: ["--json", "--non-interactive", "update", "--check", "--channel", channel], timeout: 30
        )
        do {
            return try OutBuildClient.decode(raw).value
        } catch let failure as OutBuildClient.Failure where failure.message.contains("unknown flag: --check") {
            throw OutBuildClient.Failure(message: "This CLI is too old to update from the app. Install the current release from docs.outbuild.dev.")
        }
    }

    /// Installs exactly the release that was shown, and leaves projects alone.
    /// It has no time limit here, so it is never stopped halfway. The CLI has
    /// its own.
    static func installUpdate(_ release: CLIRelease, executable: URL = OutBuildClient.installedCLI) async throws {
        let raw = try await runRaw(
            executable: executable,
            arguments: ["--json", "--non-interactive", "update", "--version", release.latest, "--skip-project-upgrade"]
        )
        let _: AnyJSON = try OutBuildClient.decode(raw).value
    }

    static func upgradePlan(for project: URL, executable: URL = OutBuildClient.installedCLI) async throws -> ProjectUpgradePlan {
        struct Plans: Decodable, Sendable { let projects: [ProjectUpgradePlan] }
        let raw = try await runRaw(
            executable: executable,
            arguments: ["--project", project.path, "--json", "--non-interactive", "project", "upgrade", "plan"],
            workingDirectory: project, timeout: 30
        )
        let plans: Plans
        do {
            plans = try OutBuildClient.decode(raw).value
        } catch is DecodingError {
            throw OutBuildClient.Failure(message: "This app needs a newer CLI to upgrade projects.")
        }
        guard let plan = plans.projects.first else {
            throw OutBuildClient.Failure(message: "OutBuild returned no upgrade plan for this project.")
        }
        return plan
    }

    /// Applies the plan the person approved and no other. The CLI compares it
    /// again under its own lock and answers UPGRADE_PLAN_CHANGED if anything in
    /// it differs. It has no time limit, so it is never stopped halfway.
    static func upgradeProject(
        at project: URL, plan: ProjectUpgradePlan, executable: URL = OutBuildClient.installedCLI
    ) async throws {
        let raw = try await runRaw(
            executable: executable,
            arguments: ["--project", project.path, "--json", "--non-interactive", "project", "upgrade", "--plan", plan.digest],
            workingDirectory: project
        )
        let _: AnyJSON = try OutBuildClient.decode(raw).value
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
