import Foundation
import XCTest
@testable import OutBuildDesktop

/// RFC 0054: passphrases typed in the app reach the CLI over a private terminal.
@MainActor
final class SigningTests: XCTestCase {
    private static let secret = #"throwaway pä$$ "quoted" 'value' "#
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("signing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Events

    func testReaderHandlesSplitAndMergedEvents() throws {
        let line = "\u{1e}" + #"{"v":1,"event":"submitting","project_id":"p","actor":"a","action":"x","target":"t","idempotency_key":"k"}"# + "\r\n"
        var reader = SigningEventReader()
        var events: [SigningEvent] = []
        let bytes = Array((line + line).utf8)
        for start in stride(from: 0, to: bytes.count, by: 7) {
            events += try reader.read(bytes[start..<min(start + 7, bytes.count)])
        }
        XCTAssertEqual(events.map(\.idempotency_key), ["k", "k"])
        XCTAssertEqual(try reader.read(bytes).count, 2)
        for unexpected in ["Passphrase: ", "\u{1e}not json\n", "\u{1e}{\u{1e}"] {
            var strict = SigningEventReader()
            XCTAssertThrowsError(try strict.read(Array(unexpected.utf8)), unexpected)
        }
    }

    func testAnswerLimits() {
        XCTAssertTrue(SigningProcess.accepts(Self.secret))
        XCTAssertTrue(SigningProcess.accepts(String(repeating: "a", count: 1000)))
        XCTAssertFalse(SigningProcess.accepts(String(repeating: "a", count: 1001)))
        XCTAssertFalse(SigningProcess.accepts(String(repeating: "é", count: 501)))
        for refused in ["", "a\nb", "a\tb", "\u{4}", "\u{7f}"] { XCTAssertFalse(SigningProcess.accepts(refused)) }
    }

    // MARK: Results

    func testPassphraseArrivesIntactAndOnlyOverTheTerminal() async throws {
        // Output on both pipes, larger than a pipe holds, must not block signing.
        let operation = try operation("""
        head -c 200000 /dev/zero | tr '\\0' ' ' >&2
        prompt passphrase 1; submitting; ok
        """)
        let outcome = await drive(operation, answers: [Self.secret])
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertEqual(try received(), [Self.secret])
        XCTAssertFalse(try log("arguments").contains("throwaway"))
        XCTAssertFalse(try log("environment").contains("throwaway"))
        XCTAssertTrue(try log("arguments").contains("--prompt-protocol 1 --non-interactive --actor owner"))
    }

    func testAnActionWithoutAPassphraseNeverPrompts() async throws {
        let operation = try operation("submitting; ok")
        var prompted = false
        operation.onPrompt = { prompted = true }
        let outcome = await operation.run()
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertFalse(prompted)
    }

    func testWrongPassphraseAsksAgainWithANewCommand() async throws {
        let operation = try operation("""
        prompt passphrase 1
        if [ "$answer" = right ]; then submitting; ok; else fail PASSPHRASE_REJECTED 3; fi
        """)
        let outcome = await drive(operation, answers: ["wrong", "right"])
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertEqual(try received(), ["wrong", "right"])
    }

    func testUnexpectedEventsAreNeverAnswered() async throws {
        let cases = [
            "unknown kind": "prompt recovery_code 1",
            "wrong step": "prompt passphrase 2",
            "wrong order": "prompt new_passphrase 1",
            "another target": "target=other; prompt passphrase 1",
            "another project": "project=other; prompt passphrase 1",
            "plain text": "printf 'Passphrase: ' >&0; prompt passphrase 1",
            "unknown event": "event hello ''; prompt passphrase 1",
        ]
        for (name, steps) in cases {
            let operation = try operation(steps + "\nsubmitting; ok")
            let outcome = await drive(operation, answers: [Self.secret])
            guard case .failed(let message) = outcome else { XCTFail("\(name): \(outcome)"); continue }
            XCTAssertTrue(message.contains("Nothing was sent"), "\(name): \(message)")
            XCTAssertEqual(try received(), [], name)
        }
        let repeated = try operation("prompt passphrase 1\nprompt passphrase 2\nsubmitting; ok")
        guard case .failed = await drive(repeated, answers: ["first", "second"]) else { return XCTFail("repeated prompt") }
        XCTAssertEqual(try received(), ["first"])
    }

    func testCancelProjectSwitchAndTimeoutBeforeAnswering() async throws {
        let steps = "prompt passphrase 1\nsubmitting; ok"
        let cancelled = await drive(try operation(steps), answers: []) { $0.cancel() }
        XCTAssertEqual(cancelled, .cancelled)
        let switched = await drive(try operation(steps), answers: []) { $0.projectChanged() }
        XCTAssertEqual(switched, .cancelled)
        let expired = await drive(try operation(steps, promptLimit: .milliseconds(200)), answers: []) { _ in }
        guard case .failed(let message) = expired else { return XCTFail("\(expired)") }
        XCTAssertTrue(message.contains("Nothing was signed"))
        XCTAssertEqual(try received(), [])
    }

    func testAnAnsweredActionIgnoresCancelAndProjectSwitch() async throws {
        let operation = try operation("prompt passphrase 1\nsleep 0.5; submitting; ok")
        let outcome = await drive(operation, answers: ["right"]) {
            XCTAssertFalse($0.canCancel)
            $0.cancel()
            $0.projectChanged()
        }
        XCTAssertEqual(outcome, .succeeded)
    }

    func testALostResultIsLookedUpInHistory() async throws {
        let lost = "prompt passphrase 1\nsubmitting; kill -9 $$"
        let found = await drive(try operation(lost, history: "key-1"), answers: ["right"])
        XCTAssertEqual(found, .succeeded)

        for (history, verified) in [("another-key", true), ("key-1", false)] {
            let outcome = await drive(try operation(lost, history: history, verified: verified), answers: ["right"])
            guard case .unknown = outcome else { return XCTFail("\(outcome)") }
        }
        // Unreachable after sending is not proof of a refusal.
        let offline = await drive(try operation("submitting; fail UNAVAILABLE 6", history: "other"), answers: [])
        guard case .unknown = offline else { return XCTFail("\(offline)") }
        let refused = await drive(try operation("submitting; fail CONFLICT 4", history: "other"), answers: [])
        XCTAssertEqual(refused, .failed("stand-in error"))
    }

    func testARegisteredKeyThatIsNotStoredIsNotASuccess() async throws {
        let outcome = await drive(
            try operation("submitting; fail ELEVATED_KEY_NOT_STORED 1", history: "key-1"), answers: []
        )
        guard case .failed(let message) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(message.contains("not ready on this Mac"))
    }

    /// History proves which key was registered. Only the CLI can say whether it
    /// is still current and whether this Mac has it.
    func testALostKeySetupSucceedsOnlyWhenTheKeyIsUsableHere() async throws {
        let request = SigningRequest(title: "Key", summary: "", impact: "", command: ["agent", "elevate-key"], action: "agent.elevate-key", target: "owner")
        let steps = "action=agent.elevate-key; target=owner; submitting; kill -9 $$"
        func outcome(_ status: String, history: String = "key-1", payload: String = #"{"public_key":"new"}"#) async throws -> SigningOperation.Outcome {
            await drive(try operation(steps, request: request, history: history, keyStatus: status, payload: payload), answers: [])
        }
        let usable = #"ok '{"registered":true,"ready":true,"public_key":"new"}'"#
        let ready = try await outcome(usable)
        XCTAssertEqual(ready, .succeeded)
        guard case .failed(let message) = try await outcome(#"ok '{"registered":true,"ready":false,"public_key":"new"}'"#) else { return XCTFail("not ready") }
        XCTAssertTrue(message.contains("not ready on this Mac"))
        // A later rotation, or a removed key, is not this request's success.
        for status in [#"ok '{"registered":true,"ready":true,"public_key":"newer"}'"#, #"ok '{"registered":false,"ready":false}'"#] {
            guard case .failed(let message) = try await outcome(status) else { return XCTFail("superseded") }
            XCTAssertTrue(message.contains("no longer the project's current key"))
        }
        guard case .unknown = try await outcome(usable, payload: "{}") else { return XCTFail("no key in the event") }
        guard case .unknown = try await outcome("fail OFFLINE 8") else { return XCTFail("unchecked") }
        guard case .unknown = try await outcome(usable, history: "other") else { return XCTFail("not in history") }
    }

    /// The invitation line has no second copy, so losing it is not a success.
    func testAnInvitationCarriesItsLineOrSaysItWasLost() async throws {
        let request = SigningRequest(title: "Invite", summary: "", impact: "", command: ["agent", "grant", "--id", "codex"], action: "agent.grant", target: "codex")
        let start = "action=agent.grant; target=codex; prompt passphrase 1; submitting; "
        let grant = #"{"agent_id":"codex","role":"REVIEWER","scopes":null,"expires_at":"2030-01-02T03:04:05Z","token":"t","env":["OUTBUILD_ACTOR='codex'","OUTBUILD_JOIN_TOKEN='t'"]}"#
        let issued = try operation(start + "ok '\(grant.replacingOccurrences(of: "'", with: #"'\''"#))'", request: request)
        let outcome = await drive(issued, answers: [Self.secret])
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertEqual(issued.invitation?.launchLine, "export OUTBUILD_ACTOR='codex' OUTBUILD_JOIN_TOKEN='t'")
        XCTAssertNotNil(issued.invitation?.expiresDate)

        for lost in ["kill -9 $$", "ok"] {
            let operation = try operation(start + lost, request: request, history: "key-1")
            guard case .unknown(let message) = await drive(operation, answers: [Self.secret]) else { return XCTFail(lost) }
            XCTAssertTrue(message.contains("Withdraw the invitation"))
            XCTAssertNil(operation.invitation)
        }
    }

    func testAnOlderOrNewerCLIIsRefused() async throws {
        for (protocols, advice) in [("", "Update the CLI"), (#","prompt_protocols":[2]"#, "Update the app")] {
            let outcome = await drive(try operation("prompt passphrase 1", protocols: protocols), answers: [Self.secret])
            guard case .failed(let message) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertTrue(message.contains(advice), message)
            XCTAssertEqual(try received(), [])
        }
    }

    func testDeletionShowsTheRunningProjectAndPartialResults() async throws {
        let request = SigningRequest(title: "Delete", summary: "", impact: "", command: ["project", "delete"], action: "project.delete", target: nil)
        let result = #"{"remote_deleted":true,"runtime_removed":false,"warnings":["local cleanup stopped"]}"#
        func steps(_ path: String) -> String {
            """
            action=project.delete; target=p1; extra='"path":"'\(path)'","runtime_mode":"personal",'
            prompt confirm_project_delete 1; prompt passphrase 2; submitting; ok '\(result)'
            """
        }
        let operation = try operation(steps(#""$(pwd -P)""#), request: request)
        let outcome = await drive(operation, answers: [folder.lastPathComponent, "right"])
        XCTAssertEqual(outcome, .succeeded)
        XCTAssertEqual(operation.deletion?.isPartial, true)
        XCTAssertEqual(operation.deletion?.runtimeRemoved, false)
        XCTAssertFalse(try log("arguments").contains("--non-interactive"))

        let elsewhere = try self.operation(steps("/somewhere/else"), request: request)
        guard case .failed = await drive(elsewhere, answers: ["x", "right"]) else { return XCTFail("wrong folder") }
        XCTAssertEqual(try received(), [])

        let lost = try self.operation("action=project.delete; target=p1; submitting; kill -9 $$", request: request, history: "key-1")
        guard case .unknown = await drive(lost, answers: []) else { return XCTFail("a lost deletion has no history to check") }
    }

    // MARK: Real signing

    /// Uses the matching CLI and a disposable project. See test-with-cli.sh.
    func testOwnerActionsSignWithTheRealCLI() async throws {
        guard let path = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_TEST_SIGNING_PROJECT"] else {
            throw XCTSkip("Requires a disposable project and the matching CLI")
        }
        let workspace = Workspace()
        await workspace.openInteractive(URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertNil(workspace.error)
        let client = try XCTUnwrap(workspace.client)
        let owner = try XCTUnwrap(client.profile?.actor)
        func events() async throws -> UInt64 {
            let verification: Verification = try await client.request(["verify"])
            XCTAssertTrue(verification.verified)
            return verification.events
        }
        func sign(_ request: SigningRequest, _ answers: [String]) async throws -> Bool {
            workspace.promptElevated(request)
            let operation = try XCTUnwrap(workspace.elevatedRequest)
            let running = Task { await workspace.confirmElevated(operation) }
            await answer(operation, answers)
            return await running.value
        }
        let elevate = SigningRequest(title: "Key", summary: "", impact: "", command: ["agent", "elevate-key"], action: "agent.elevate-key", target: owner)

        let enrolled = try await sign(elevate, [Self.secret, Self.secret])
        XCTAssertTrue(enrolled, workspace.error ?? "")

        let _: AnyJSON = try await client.requestApproval(action: "ship", tier: "HUMAN", reason: "test", affected: [], expiresIn: "1h")
        let approvals = try await client.request(["workspace"]) as ProjectStatus
        let approval = try XCTUnwrap(approvals.approvals.values.first { $0.action == "ship" })
        let before = try await events()
        let approve = SigningRequest(title: "Approve", summary: "", impact: "", command: ["approval", "approve", "--id", approval.id], action: "approval.approve", target: approval.id)
        workspace.promptElevated(approve)
        let abandoned = try XCTUnwrap(workspace.elevatedRequest)
        let cancelling = Task { await workspace.confirmElevated(abandoned) }
        await answer(abandoned, [])
        workspace.closeElevated(abandoned)
        let cancelledResult = await cancelling.value
        XCTAssertFalse(cancelledResult)
        let afterCancel = try await events()
        XCTAssertEqual(afterCancel, before)
        let approved = try await sign(approve, ["wrong", Self.secret])
        XCTAssertTrue(approved, workspace.error ?? "")
        let afterApproval = try await events()
        XCTAssertEqual(afterApproval, before + 1)

        // These start from their own form and only ask when the CLI does.
        let actions: [(Workspace) async -> Bool] = [
            { await $0.addProvider(name: "acme", displayName: "Acme", description: "") },
            { await $0.renameAgent(id: "codex-signing", displayName: "Renamed") },
            { await $0.suspendAgent(id: "codex-signing") },
        ]
        for action in actions {
            let running = Task { await action(workspace) }
            let operation = try await eventually { workspace.elevatedRequest }
            await answer(operation, [Self.secret])
            let signed = await running.value
            XCTAssertTrue(signed, workspace.error ?? "")
            XCTAssertNil(workspace.elevatedRequest)
        }
        XCTAssertEqual(workspace.status?.agents["codex-signing"]?.status, "SUSPENDED")

        let inviting = Task { await workspace.inviteAgent(id: "claude", role: "Reviewer", scopes: ["docs"], expires: "1h") }
        await answer(try await eventually { workspace.elevatedRequest }, [Self.secret])
        let result = await inviting.value
        let invitation = try XCTUnwrap(result, workspace.error ?? "")
        XCTAssertTrue(invitation.launchLine.contains("OUTBUILD_JOIN_TOKEN="))
        try await eventually { workspace.openInvitations.first?.agent_id == "claude" ? true : nil }
        XCTAssertEqual(workspace.suggestedAgentID(for: "claude"), "claude-2")
        let withdrawing = Task { await workspace.withdrawInvitation(id: "claude") }
        await answer(try await eventually { workspace.elevatedRequest }, [Self.secret])
        let withdrawn = await withdrawing.value
        XCTAssertTrue(withdrawn, workspace.error ?? "")
        try await eventually { workspace.openInvitations.isEmpty ? true : nil }

        // OutBuild Agent joins with the owner's passphrase, then signs as itself (RFC 0056).
        let suite = "AgentJoin-\(UUID().uuidString)"
        let settings = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            settings.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: .libraryDirectory.appendingPathComponent("Preferences/\(suite).plist"))
        }
        let desk = AgentDesk(cli: OutBuildClient.installedCLI, access: AgentAccess(defaults: settings))
        let agentWork = workspace.agent.desk
        var card: AgentCard?
        desk.sign = agentWork.sign
        desk.show = { _, _, new in card = new }
        desk.edit = { _, _, change in if card != nil { change(&card!) } }
        desk.card = { _, _ in card }
        let profile = try XCTUnwrap(client.profile)
        let home = AgentProject(id: try XCTUnwrap(workspace.projectID), name: "signing", folder: client.project, profile: profile)
        let preparation = AgentPreparation(project: home, look: { _, command in try await client.request(command) }, upgradePlan: { _ in throw CancellationError() })
        let task = try await preparation.prepare(.createTask, ["title": "From the agent", "id": "agent-task", "resources": ["docs"], "branch": "main"])
        let chat = UUID()
        let proposing = Task { try await desk.propose(.init(changes: [task]), chat: chat) }
        let waiting = try await eventually { desk.waiting(in: chat) }
        let allowing = Task { await desk.allow(waiting) }
        await answer(try await eventually { workspace.elevatedRequest }, [Self.secret])
        await allowing.value
        let told = try await proposing.value
        XCTAssertEqual(card?.steps.map(\.state), [.done, .done], told)
        let history: SignedHistoryPage = try await client.request(["history", "--all"])
        XCTAssertTrue((history.items ?? []).contains { $0.event.type == "task.create" && $0.event.actor == "codex-outbuild" })

        let replaced = try await sign(elevate, ["second value", "second value", Self.secret])
        XCTAssertTrue(replaced, workspace.error ?? "")
        struct KeyStatus: Decodable, Sendable { let registered: Bool, ready: Bool, public_key: String? }
        let key: KeyStatus = try await client.request(["agent", "elevate-key", "--check"])
        XCTAssertTrue(key.registered && key.ready)
        let finalCount = try await events()
        XCTAssertEqual(finalCount, before + 7 + 3, "The agent's invitation, joining and task")

        let delete = SigningRequest(title: "Delete", summary: "", impact: "", command: ["project", "delete"], action: "project.delete", target: nil, destructive: true)
        let deleted = try await sign(delete, [client.project.lastPathComponent, "second value"])
        XCTAssertTrue(deleted, workspace.error ?? "")
        let operation = try XCTUnwrap(workspace.elevatedRequest)
        XCTAssertEqual(operation.deletion?.runtimeRemoved, true)
        workspace.closeElevated(operation)
        XCTAssertNil(workspace.project)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + "/.outbuild/config.json"))
    }

    // MARK: Helpers

    /// Answers each prompt once. `then` runs at the next prompt, or right after
    /// the last answer.
    private func drive(
        _ operation: SigningOperation, answers: [String], then: ((SigningOperation) -> Void)? = nil
    ) async -> SigningOperation.Outcome {
        let running = Task { await operation.run() }
        let helper = Task {
            await answer(operation, answers)
            if !Task.isCancelled { then?(operation) }
        }
        let outcome = await running.value
        helper.cancel()
        return outcome
    }

    private func answer(_ operation: SigningOperation, _ answers: [String]) async {
        var last: SigningEvent?
        var remaining = answers[...]
        repeat {
            while !Task.isCancelled {
                if case .prompt(let event) = operation.phase, event != last || operation.problem != nil {
                    last = event
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard !Task.isCancelled, let next = remaining.popFirst() else { return }
            operation.answer(next)
        } while !remaining.isEmpty
    }

    @discardableResult
    private func eventually<T>(_ value: () -> T?) async throws -> T {
        for _ in 0..<1000 {
            if let value = value() { return value }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw OutBuildClient.Failure(message: "The value never appeared.")
    }

    private func log(_ name: String) throws -> String {
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
    }

    private func received() throws -> [String] {
        try log("answers").split(separator: "\n").map(String.init)
    }

    private func operation(
        _ steps: String, request: SigningRequest? = nil, history: String = "none", verified: Bool = true,
        protocols: String = #","prompt_protocols":[1]"#, promptLimit: Duration = .seconds(10), keyStatus: String = "exit 9",
        payload: String = "{}"
    ) throws -> SigningOperation {
        let script = """
        #!/bin/sh
        project=p1; action=approval.approve; target=a1; extra=
        event() { printf '\\036{"v":1,"event":"%s",%s%s"project_id":"%s","actor":"owner","action":"%s","target":"%s"}\\n' "$1" "$2" "$extra" "$project" "$action" "$target" >&0; }
        prompt() { event prompt "\\"kind\\":\\"$1\\",\\"step\\":$2,"; IFS= read -r answer || exit 9; printf '%s\\n' "$answer" >> '\(folder.path)/answers'; }
        submitting() { event submitting '"idempotency_key":"key-1",'; }
        ok() { printf '{"api_version":"outbuild/v1","ok":true,"result":%s}\\n' "${1:-true}"; exit 0; }
        fail() { printf '{"api_version":"outbuild/v1","ok":false,"error":{"code":"%s","message":"stand-in error"}}\\n' "$1" >&2; exit "$2"; }
        case "$*" in
          '--json version') ok '{"version":"1.0"\(protocols)}' ;;
          *'elevate-key --check') \(keyStatus) ;;
          *verify) ok '{"verified":\(verified),"events":1,"head":"h"}' ;;
          *history*) ok '{"items":[{"event":{"sequence":1,"id":"e","actor":"owner","type":"t","idempotency_key":"\(history)","payload":\(payload)}}]}' ;;
        esac
        printf '%s' "$*" > '\(folder.path)/arguments'
        env > '\(folder.path)/environment'
        stty -echo
        \(steps)
        """
        for name in ["answers", "arguments", "environment"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        let binary = folder.appendingPathComponent("outbuild")
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let request = request ?? SigningRequest(
            title: "Approve", summary: "", impact: "", command: ["approval", "approve", "--id", "a1"],
            action: "approval.approve", target: "a1"
        )
        return SigningOperation(
            request: request, client: OutBuildClient(executable: binary, project: folder),
            context: SigningContext(projectID: "p1", actor: "owner", action: request.action, target: request.target ?? "p1"),
            promptLimit: promptLimit, responseLimit: .seconds(10)
        )
    }
}
