import Foundation

/// An owner action as the person sees it, and the command that performs it.
struct SigningRequest: Equatable {
    let title: String
    let summary: String
    let impact: String
    let command: [String]
    /// The signed event type and target the CLI must report back.
    let action: String
    /// Nil means the project itself.
    let target: String?
    var destructive = false
    /// Closes the explanation without doing anything.
    var dismissLabel = "Cancel"

    static func elevatedKey(for actor: String, replacing: Bool) -> SigningRequest {
        SigningRequest(
            title: replacing ? "Replace Elevated Key" : "Set Up Elevated Key",
            summary: replacing
                ? "Replace the elevated key for \(actor). You choose a new passphrase, then enter the current one."
                : "Create an elevated key for \(actor), protected by a passphrase you choose.",
            impact: "Owner actions, such as approving releases and activating agents, will ask for this passphrase. It cannot be recovered if you forget it.",
            command: ["agent", "elevate-key"], action: "agent.elevate-key", target: actor
        )
    }
}

/// Every owner action the app can sign, so that a button and one of OutBuild
/// Agent's cards ask for exactly the same thing (RFC 0056).
extension SigningRequest {
    static func invite(id: String, role: String, scopes: [String], expires: String) -> SigningRequest {
        SigningRequest(
            title: "Invite Agent",
            summary: "Invite \(id) to join as \(role).",
            impact: "Whoever holds the invitation line can join the project once, until it expires.",
            command: ["agent", "grant", "--id", id, "--role", role, "--expires", expires] + scopes.flatMap { ["--scope", $0] },
            action: "agent.grant", target: id
        )
    }

    static func withdrawInvitation(id: String) -> SigningRequest {
        SigningRequest(
            title: "Withdraw Invitation",
            summary: "Withdraw the unused invitation for \(id).",
            impact: "The invitation line stops working.",
            command: ["agent", "grant", "--revoke", "--id", id], action: "agent.grant-revoke", target: id
        )
    }

    static func activate(id: String, name: String, role: String, scopes: [String], capabilities: [String]) -> SigningRequest {
        SigningRequest(
            title: "Activate Agent",
            summary: "\(name) will use the role \(role).",
            impact: "Changes authorization for future signed events.",
            command: ["agent", "activate", "--id", id, "--role", role] + scopes.flatMap { ["--scope", $0] }
                + capabilities.flatMap { ["--capability", $0] },
            action: "agent.activate", target: id
        )
    }

    static func rename(id: String, to name: String) -> SigningRequest {
        SigningRequest(
            title: "Rename Agent",
            summary: "Rename \(id) to \(name).",
            impact: "Changes the name shown for this agent. Its ID stays the same.",
            command: ["agent", "rename", "--id", id, "--display-name", name], action: "agent.rename", target: id
        )
    }

    static func suspend(id: String) -> SigningRequest {
        SigningRequest(
            title: "Suspend Agent",
            summary: "Suspend \(id).",
            impact: "\(id) cannot sign events until you activate it again.",
            command: ["agent", "suspend", "--id", id], action: "agent.suspend", target: id
        )
    }

    static func revoke(id: String, name: String) -> SigningRequest {
        SigningRequest(
            title: "Revoke \(name)",
            summary: "Permanently revoke \(id)'s access to this project.",
            impact: "Blocks all future signatures from \(id).",
            command: ["agent", "revoke", "--id", id, "--reason", "Revoked via OutBuild Desktop"],
            action: "agent.revoke", target: id, destructive: true
        )
    }

    static func deletePrincipal(id: String, name: String) -> SigningRequest {
        SigningRequest(
            title: "Delete \(name)",
            summary: "Delete unactivated/candidate principal \(id).",
            impact: "Removes principal record from active state.",
            command: ["agent", "delete", "--id", id, "--reason", "Deleted via OutBuild Desktop"],
            action: "agent.delete", target: id, destructive: true
        )
    }

    static func addProvider(name: String, displayName: String, description: String) -> SigningRequest {
        SigningRequest(
            title: "Add Provider",
            summary: "Add the provider \(name).",
            impact: "Agents of this provider can be registered in the project.",
            command: ["provider", "add", name] + (displayName.isEmpty ? [] : ["--display-name", displayName])
                + (description.isEmpty ? [] : ["--description", description]),
            action: "provider.register", target: name
        )
    }

    static func retireProvider(name: String, reason: String) -> SigningRequest {
        SigningRequest(
            title: "Retire Provider",
            summary: "Retire the provider \(name).",
            impact: "No new agents of this provider can be registered.",
            command: ["provider", "retire", name] + (reason.isEmpty ? [] : ["--reason", reason]),
            action: "provider.retire", target: name
        )
    }

    static func deleteProject(in folder: String) -> SigningRequest {
        SigningRequest(
            title: "Delete OutBuild Project",
            summary: "Permanently delete OutBuild project state in \(folder).",
            impact: "Deletes the project's tasks, messages, documents and history. Your code is not touched. There is no backup.",
            command: ["project", "delete"], action: "project.delete", target: nil, destructive: true
        )
    }
}

/// What `project delete` removed.
struct ProjectDeletion: Decodable, Equatable, Sendable {
    let remote_deleted: Bool
    let runtime_removed: Bool
    let warnings: [String]?

    var runtimeRemoved: Bool { runtime_removed }
    var isPartial: Bool { !runtime_removed || warnings?.isEmpty == false }
}

/// One owner action from confirmation to result. It keeps the project and
/// identity it was created with, whatever the app shows later (RFC 0054).
@MainActor
final class SigningOperation: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case review
        case working
        case prompt(SigningEvent)
        case finished(Outcome)
    }

    enum Outcome: Equatable {
        case succeeded
        case failed(String)
        case unknown(String)
        case cancelled

        var succeeded: Bool { self == .succeeded }

        func message(for title: String) -> String? {
            switch self {
            case .succeeded: "\(title) completed"
            case .failed(let message), .unknown(let message): "\(title): \(message)"
            case .cancelled: nil
            }
        }
    }

    nonisolated let id = UUID()
    let request: SigningRequest
    let client: OutBuildClient
    let context: SigningContext

    @Published private(set) var phase = Phase.review
    /// Why the last attempt did not finish, shown with the next step.
    @Published private(set) var problem: String?
    @Published private(set) var deletion: ProjectDeletion?
    /// Set when an agent was invited. It holds a secret, so it is never logged.
    private(set) var invitation: AgentInvitation?

    /// Set for an action that was confirmed in its own form.
    var onPrompt: (() -> Void)?

    private let promptLimit: Duration
    private let responseLimit: Duration
    private var process: SigningProcess?
    private var limit: Task<Void, Never>?
    private var stopReason: StopReason?

    private enum StopReason { case person, promptExpired, noResponse, wrongProject }

    init(
        request: SigningRequest, client: OutBuildClient, context: SigningContext,
        promptLimit: Duration = .seconds(300), responseLimit: Duration = .seconds(60)
    ) {
        self.request = request
        self.client = client
        self.context = context
        self.promptLimit = promptLimit
        self.responseLimit = responseLimit
    }

    /// Cancelling is offered only while the CLI waits for an answer. At that
    /// point nothing has been signed.
    var canCancel: Bool {
        if case .prompt = phase { return true }
        return false
    }

    func run() async -> Outcome {
        phase = .working
        problem = nil
        if let refusal = await unsupportedCLI() { return finish(.failed(refusal)) }
        while true {
            stopReason = nil
            switch await attempt() {
            case .outcome(let outcome): return finish(outcome)
            case .passphraseRejected:
                if stopReason == .person { return finish(.cancelled) }
                phase = .working
                problem = request.action == "agent.elevate-key"
                    ? "The current passphrase was not correct. Nothing was changed. Start again with your new passphrase."
                    : "That passphrase is not correct. Nothing was signed. Try again."
            }
        }
    }

    func answer(_ text: String) {
        guard canCancel, SigningProcess.accepts(text) else { return }
        problem = nil
        phase = .working
        startLimit(responseLimit, reason: .noResponse)
        process?.answer(text)
    }

    func cancel() {
        guard canCancel else { return }
        stop(.person)
    }

    /// A project switch ends an action that is waiting for a passphrase. One
    /// that has its answer runs to its result.
    func projectChanged() { cancel() }

    // MARK: - Running

    private enum Attempt { case outcome(Outcome), passphraseRejected }

    private func attempt() async -> Attempt {
        // `project delete` refuses --non-interactive.
        let interactive = request.action == "project.delete" ? [] : ["--non-interactive"]
        let process = SigningProcess(
            executable: client.executable,
            arguments: ["--project", client.project.path, "--json", "--prompt-protocol", "\(SigningProcess.protocolVersion)"]
                + interactive + ["--actor", context.actor] + request.command,
            directory: client.project, context: context
        )
        self.process = process
        defer {
            self.process = nil
            limit?.cancel()
        }
        do { try process.start() } catch { return .outcome(.failed(error.localizedDescription)) }
        startLimit(responseLimit, reason: .noResponse)

        var key: String?
        var result: (OutBuildSystemClient.RawOutput, Bool)?
        for await update in process.updates {
            switch update {
            case .prompt(let event):
                guard describesThisProject(event) else {
                    stop(.wrongProject)
                    continue
                }
                phase = .prompt(event)
                startLimit(promptLimit, reason: .promptExpired)
                onPrompt?()
            case .submitting(let event):
                key = event.idempotency_key
            case .exited(let output, let trusted):
                result = (output, trusted)
            }
        }
        guard let (output, trusted) = result else {
            return .outcome(.failed("OutBuild stopped without a result."))
        }
        return await conclude(output, trusted: trusted, key: key)
    }

    private func conclude(_ output: OutBuildSystemClient.RawOutput, trusted: Bool, key: String?) async -> Attempt {
        var failure: OutBuildClient.Failure?
        do {
            let _: (AnyJSON, String?) = try OutBuildClient.decode(output)
            if trusted, key != nil {
                if request.action == "project.delete" {
                    let (deleted, _): (ProjectDeletion, String?) = try OutBuildClient.decode(output)
                    deletion = deleted
                } else if request.action == "agent.grant" {
                    let (issued, _): (AgentInvitation, String?) = try OutBuildClient.decode(output)
                    invitation = issued
                }
                return .outcome(.succeeded)
            }
        } catch { failure = error as? OutBuildClient.Failure }

        guard let key else {
            if stopReason == .person { return .outcome(.cancelled) }
            if stopReason == .promptExpired {
                return .outcome(.failed("The passphrase was not entered in time. Nothing was signed."))
            }
            if stopReason == .noResponse {
                return .outcome(.failed("OutBuild did not respond in time. Nothing was sent."))
            }
            if !trusted || failure == nil || stopReason == .wrongProject {
                return .outcome(.failed("OutBuild answered in a way this app does not recognise, so it was stopped. Nothing was sent."))
            }
            if failure?.code == "PASSPHRASE_REJECTED" { return .passphraseRejected }
            return .outcome(.failed(failure?.message ?? "OutBuild could not complete the request."))
        }
        if failure?.code == "ELEVATED_KEY_NOT_STORED" {
            return .outcome(.failed(Self.keyNotReady))
        }
        // The request was sent. An error alone does not prove it was refused,
        // so the project's own history decides.
        if request.action == "project.delete" {
            let reason = failure.map { " OutBuild said: \($0.message)" } ?? ""
            return .outcome(.unknown("The project may or may not have been deleted.\(reason) Check it before you try again."))
        }
        switch await committed(key) {
        case .found(let event) where request.action == "agent.elevate-key":
            return .outcome(await keySetupOutcome(event))
        case .found where request.action == "agent.grant":
            return .outcome(.unknown("The invitation was created, but this app lost its one-time line. Withdraw the invitation, then invite the agent again."))
        case .found:
            return .outcome(.succeeded)
        case .missing where failure?.code.map(Self.refusals.contains) == true:
            return .outcome(.failed(failure?.message ?? "OutBuild refused the request."))
        case .missing:
            return .outcome(.unknown("The result is not known. This action is not in the project's history so far. Check the project before you try again."))
        case .unchecked:
            return .outcome(.unknown("The result is not known, and the project's history could not be checked. Check the project before you try again."))
        }
    }

    private static let keyNotReady = "The new key is registered with the project but is not ready on this Mac. Owner actions that need it will fail here."

    private static let refusals: Set<String> = [
        "VALIDATION", "AUTHORIZATION", "CONFLICT", "STALE_PRECONDITION", "INTEGRITY", "RATE_LIMITED",
    ]

    private enum HistoryLookup { case found(HistoryEntry.Event), missing, unchecked }

    /// Looks for the request in the project's verified history.
    private func committed(_ key: String) async -> HistoryLookup {
        guard let verification: Verification = try? await client.request(["verify"]), verification.verified,
              let page: SignedHistoryPage = try? await client.request(["history", "--all", "--grep", key]) else { return .unchecked }
        return (page.items ?? []).first { $0.event.idempotency_key == key }.map { .found($0.event) } ?? .missing
    }

    /// The event proves which key was registered. It does not prove that the
    /// key is still the current one, or that this Mac has it.
    private func keySetupOutcome(_ event: HistoryEntry.Event) async -> Outcome {
        struct Status: Decodable, Sendable { let ready: Bool, public_key: String? }
        guard case .object(let payload)? = event.payload, case .string(let registered)? = payload["public_key"],
              let status: Status = try? await client.request(["agent", "elevate-key", "--check"]) else {
            return .unknown("The new key was registered with the project, but this app could not check that it works on this Mac.")
        }
        guard status.public_key == registered else {
            return .failed("The new key was registered, but it is no longer the project's current key. It has been replaced or removed since.")
        }
        return status.ready ? .succeeded : .failed(Self.keyNotReady)
    }

    private func unsupportedCLI() async -> String? {
        guard let raw = try? await OutBuildSystemClient.runRaw(
            executable: client.executable, arguments: ["--json", "version"], timeout: 15
        ), raw.status == 0, let version = OutBuildSystemClient.decodeVersion(from: raw) else {
            return "The OutBuild CLI did not report its version. Nothing was sent."
        }
        let supported = version.prompt_protocols ?? []
        if supported.contains(SigningProcess.protocolVersion) { return nil }
        return supported.isEmpty
            ? "The installed OutBuild CLI (\(version.version)) can't take a passphrase from this app. Update the CLI, then try again."
            : "The installed OutBuild CLI (\(version.version)) is newer than this app. Update the app, then try again."
    }

    private func describesThisProject(_ event: SigningEvent) -> Bool {
        guard event.promptKind == .confirmProjectDelete else { return true }
        guard let path = event.path, let resolved = realpath(client.project.path, nil) else { return false }
        defer { free(resolved) }
        return path == String(cString: resolved)
    }

    private func finish(_ outcome: Outcome) -> Outcome {
        if case .failed(let message) = outcome {
            // The person may start a reviewed action again.
            problem = message
            phase = .review
        } else {
            phase = .finished(outcome)
        }
        return outcome
    }

    private func startLimit(_ duration: Duration, reason: StopReason) {
        limit?.cancel()
        limit = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.stop(reason)
        }
    }

    private func stop(_ reason: StopReason) {
        stopReason = reason
        limit?.cancel()
        phase = .working
        process?.cancel()
    }
}
