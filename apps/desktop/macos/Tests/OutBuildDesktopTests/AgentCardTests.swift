import Foundation
import XCTest
@testable import OutBuildDesktop

/// RFC 0056 phase 2: nothing the agent asks for happens without the person, and
/// what happens is what the card said. The stand-in CLI keeps real state, so
/// these check the project and not only the words.
@MainActor
final class AgentCardTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var access: AgentAccess!
    private var desk: AgentDesk!
    private var cards: [(id: String, chat: UUID, card: AgentCard)] = []
    private var signed: [SigningRequest] = []
    private var opened: [AgentHandOver] = []
    private var signing = SigningOperation.Outcome.succeeded
    private let chat = UUID()
    private let suite = "AgentCardTests-\(UUID().uuidString)"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.cli.write(to: cliFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cliFile.path)
        defaults = UserDefaults(suiteName: suite)
        access = AgentAccess(defaults: defaults)
        try save([
            "agents": ["alex": agent("alex", "OWNER"), "codex": agent("codex", "CONTRIBUTOR"), "old": agent("old", "CONTRIBUTOR", "REVOKED")],
            "tasks": ["ship": ["id": "ship", "title": "Ship the site", "status": "IN_PROGRESS", "owner": "codex"],
                      "open": ["id": "open", "title": "Write notes", "status": "OPEN"]],
            "documents": ["plan": ["id": "plan", "title": "Plan", "version": 3, "status": "ACTIVE", "body": "One\nTwo\nThree\nFour\nFive"]],
            "messages": [:], "findings": [["severity": "WARNING", "code": "RUNTIME_VERSION_UNKNOWN", "message": "Files are old", "fix": "upgrade"],
                                          ["severity": "WARNING", "code": "STALE_LEASE", "message": "ship expired"]]
        ])
        desk = AgentDesk(cli: cliFile, access: access)
        desk.show = { [unowned self] in cards.append(($1, $0, $2)) }
        desk.edit = { [unowned self] _, id, change in
            if let index = cards.firstIndex(where: { $0.id == id }) { change(&cards[index].card) }
        }
        desk.card = { [unowned self] _, id in cards.first { $0.id == id }?.card }
        desk.sign = { [unowned self] request, _ in
            signed.append(request)
            guard request.action == "agent.grant", signing == .succeeded else { return (signing, nil) }
            let data = Data(#"{"agent_id":"\#(request.target ?? "")","role":"Assistant","scopes":[],"expires_at":"2999-01-01T00:00:00Z","token":"secret","env":[]}"#.utf8)
            return (signing, try? JSONDecoder().decode(AgentInvitation.self, from: data))
        }
        desk.handOver = { [unowned self] window, _ in
            opened.append(window)
            return nil
        }
    }

    override func tearDown() async throws {
        desk.close(chat: chat)
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: .libraryDirectory.appendingPathComponent("Preferences/\(suite).plist"))
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: The gate

    /// A new action has to be put in a lane here too, on purpose.
    func testEveryActionHasItsLane() {
        let own: Set<AgentAction> = [.createTask, .offerTask, .postMessage, .answerAgentMessage, .createDocument, .updateDocument]
        let protected: Set<AgentAction> = [.inviteAgent, .answerApproval, .setUpPassphrase, .revokeAgent, .deleteAgent, .deleteProject]
        for action in AgentAction.allCases {
            XCTAssertEqual(action.lane, own.contains(action) ? .own : protected.contains(action) ? .protected : .yours, action.rawValue)
            XCTAssertEqual(action.plural.isEmpty, !own.contains(action), "Only its own work can be allowed for a chat")
        }
        XCTAssertFalse(AgentAction.offered.contains(.join))
    }

    func testTheAgentIsToldEveryActionAndItsFields() async throws {
        let request = try JSONSerialization.data(withJSONObject: ["id": 1, "method": "tools/list"])
        let data = await toolbox().respond(to: request)
        let answer = try JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any]
        let tools = try XCTUnwrap((answer?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let propose = try XCTUnwrap(tools.first { $0["name"] as? String == "propose_changes" })
        XCTAssertEqual((propose["annotations"] as? [String: Bool])?["readOnlyHint"], false)
        let words = try XCTUnwrap(propose["description"] as? String)
        let schema = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(propose["inputSchema"])), as: UTF8.self)
        for action in AgentAction.offered {
            XCTAssertTrue(words.contains("- \(action.rawValue)("), action.rawValue)
            for field in action.fields.required + action.fields.optional { XCTAssertTrue(schema.contains("\"\(field)\""), field) }
        }
    }

    func testNothingRunsBeforeAClickOrAfterANo() async throws {
        joined()
        let answer = propose([["action": "create_task", "title": "New", "resources": ["docs"], "branch": "main"],
                              ["action": "cancel_task", "id": "ship", "reason": "Done elsewhere"]])
        let id = try await waiting()
        XCTAssertEqual(try changes(), [])
        desk.decline(id)
        let told = await answer.value
        XCTAssertFalse(told.failed)
        XCTAssertTrue(told.text.contains("the person declined it"))
        XCTAssertEqual(try changes(), [])
        await desk.allow(id)
        XCTAssertEqual(try changes(), [], "A late click does nothing")
    }

    func testWhatCannotBeProposed() async throws {
        joined()
        for (change, reason) in [
            (["action": "join"], "no action"), (["action": "approve_approval", "id": "x"], "no action"),
            (["action": "offer_task", "id": "ship", "to": ["codex"]], "can't be offered"),
            (["action": "cancel_task", "id": "ship"], "needs reason"),
            (["action": "cancel_task", "id": "ship", "reason": "x", "role": "OWNER"], "doesn't use role"),
            (["action": "cancel_task", "id": "--all", "reason": "x"], "not valid"),
            (["action": "create_task", "title": "a\u{202E}b", "resources": ["docs"], "branch": "main"], "can't be shown"),
            (["action": "create_task", "title": "a", "resources": ["docs,/"], "branch": "main"], "not valid"),
            (["action": "change_agent", "id": "codex", "role": "ORCHESTRATOR"], "themselves"),
            (["action": "change_agent", "id": "alex", "role": "Reviewer"], "owner"),
            (["action": "change_agent", "id": "codex-outbuild", "role": "Reviewer"], "your own identity"),
            (["action": "suspend_agent", "id": "alex"], "owner"),
            (["action": "delete_agent", "id": "codex"], "Only a revoked"),
            (["action": "invite_agent", "id": "codex-two", "role": "Owner"], "can't give that role"),
            (["action": "post_message", "to": ["codex"], "kind": "CONTRACT", "title": "x", "text": "y"], "must be one of"),
            (["action": "post_message", "to": ["codex"], "kind": "FYI", "title": "x", "text": String(repeating: "é", count: 700)], "longer than"),
            (["action": "update_document", "id": "plan", "find": "e", "text": "x"], "one passage"),
            (["action": "update_document", "id": "plan", "text": "One\nTwo\nThree\nFour\nFive"], "changes nothing"),
            (["action": "answer_message", "id": "m", "answer": "approve"], "must be one of"),
            (["action": "retire_provider", "id": "a b", "reason": "x"], "small letters")
        ] as [([String: Any], String)] {
            let told = await propose([change]).value
            XCTAssertTrue(told.failed && told.text.contains(reason), "\(change["action"]!): \(told.text)")
        }
        let mixed = await propose([["action": "delete_project"], ["action": "archive_completed"]]).value
        XCTAssertTrue(mixed.failed && mixed.text.contains("Propose it alone"), mixed.text)
        let elsewhere = await propose([["action": "archive_completed", "project": "two"]]).value
        XCTAssertTrue(elsewhere.failed)
        XCTAssertEqual(cards.count, 0)
        XCTAssertEqual(try changes(), [])
    }

    // MARK: What runs is what the card said

    func testItsOwnWorkIsSignedAsItself() async throws {
        joined()
        let answer = propose([["action": "create_task", "title": "New", "text": "Why", "resources": ["docs", "site"], "branch": "main"]])
        let id = try await waiting()
        let step = try XCTUnwrap(cards[0].card.steps.first)
        XCTAssertEqual(step.signer, "codex-outbuild")
        XCTAssertEqual(step.rows.map(\.value), ["docs, site", "main", "Routine"])
        await desk.allow(id)
        XCTAssertEqual(try changes(), ["codex-outbuild in one: task create --title New --summary Why --branch main --resource docs --resource site --risk ROUTINE"])
        let told = await answer.value
        XCTAssertTrue(told.text.contains("done. ID: new-1. Recorded as event 1."), told.text)
        XCTAssertEqual(cards[0].card.steps[0].link?.absoluteString, "outbuild://task/one/new-1")
    }

    func testTheOwnersWorkIsSignedByTheOwner() async throws {
        let answer = propose([["action": "release_task", "id": "ship", "reason": "Stale"]])
        let id = try await waiting()
        XCTAssertEqual(cards[0].card.steps.map(\.signer), ["alex"])
        XCTAssertTrue(cards[0].card.steps[0].rows.contains(.init("Held by", "codex")))
        await desk.allowForChat(id)
        XCTAssertEqual(try changes(), [], "The owner's work is never allowed ahead")
        await desk.allow(id)
        _ = await answer.value
        XCTAssertEqual(try changes(), ["alex: task release --id ship --summary Stale"])
    }

    func testAProjectThatChangedStopsIt() async throws {
        let answer = propose([["action": "release_task", "id": "ship", "reason": "Stale"]])
        let id = try await waiting()
        try change("tasks", "ship", ["status": "REVIEW"])
        await desk.allow(id)
        XCTAssertEqual(cards[0].card.steps[0].state, .changed)
        let told = await answer.value
        XCTAssertTrue(told.text.contains("Look again first"))
        XCTAssertEqual(try changes(), [])
    }

    func testAPlanRunsInOrderAndKnowsItsOwnChanges() async throws {
        joined()
        let answer = propose([["action": "release_task", "id": "ship", "reason": "Stale"], ["action": "offer_task", "id": "ship", "to": ["codex"]]])
        let id = try await waiting()
        await desk.allow(id)
        XCTAssertEqual(cards[0].card.steps.map(\.state), [.done, .done])
        XCTAssertEqual(try changes().map { $0.components(separatedBy: " --id").first! }, ["alex: task release", "codex-outbuild in one: task offer"])
        _ = await answer.value
    }

    func testAFailureSkipsTheRestAndStepsCanBeChosen() async throws {
        joined()
        let first = propose([["action": "post_message", "to": ["fail"], "kind": "FYI", "title": "a", "text": "b"], ["action": "cancel_task", "id": "ship", "reason": "x"]])
        await desk.allow(try await waiting())
        let told = await first.value
        XCTAssertEqual(cards[0].card.steps.map(\.state), [.failed, .skipped])
        XCTAssertTrue(told.text.contains("Nobody is called fail"), told.text)
        XCTAssertEqual(try changes(), [])

        let second = propose([["action": "cancel_task", "id": "ship", "reason": "x"], ["action": "cancel_task", "id": "open", "reason": "y"]])
        let id = try await waiting()
        await desk.allow(id, step: cards[1].card.steps[1].id)
        XCTAssertEqual(cards[1].card.steps.map(\.state), [.waiting, .done])
        desk.decline(id, step: cards[1].card.steps[0].id)
        _ = await second.value
        XCTAssertEqual(try changes(), ["alex: task cancel --id open --summary y"])
    }

    func testTwoClicksRunItOnce() async throws {
        let answer = propose([["action": "cancel_task", "id": "ship", "reason": "x"]])
        let id = try await waiting()
        async let one: Void = desk.allow(id)
        async let two: Void = desk.allow(id)
        _ = await (one, two)
        _ = await answer.value
        XCTAssertEqual(try changes().count, 1)
    }

    func testADocumentEditShowsItsLines() async throws {
        joined()
        let answer = propose([["action": "update_document", "id": "plan", "find": "Three", "text": "3\n3b"]])
        let id = try await waiting()
        XCTAssertEqual(cards[0].card.steps[0].text, [
            .init(text: "Two"), .init(text: "Three", mark: .removed), .init(text: "3", mark: .added), .init(text: "3b", mark: .added), .init(text: "Four")
        ])
        await desk.allow(id)
        _ = await answer.value
        XCTAssertEqual(try changes(), ["codex-outbuild in one: document update --id plan --title Plan --body One\\nTwo\\n3\\n3b\\nFour\\nFive --base-version 3"])
    }

    func testARepairIsCheckedByTheDoctor() async throws {
        let answer = propose([["action": "repair_project"]])
        let id = try await waiting()
        XCTAssertEqual(cards[0].card.steps[0].rows.map(\.value), ["Files are old"])
        await desk.allow(id)
        let told = await answer.value
        XCTAssertEqual(try changes(), ["alex: doctor --explain-config --fix"])
        XCTAssertTrue(told.text.contains("Still open: ship expired"), told.text)
        let again = await propose([["action": "repair_project"]]).value
        XCTAssertTrue(again.failed && again.text.contains("nothing it can repair"))
    }

    func testProtectedWorkOnlyOpensAWindow() async throws {
        let answer = propose([["action": "invite_agent", "id": "codex-docs", "role": "Writer", "scopes": ["docs"]]])
        await desk.allow(try await waiting())
        let told = await answer.value
        XCTAssertEqual(opened, [.invite(.init(provider: "codex", id: "codex-docs", role: "Writer", scopes: ["docs"]))])
        XCTAssertEqual(cards[0].card.steps[0].state, .opened)
        XCTAssertTrue(told.text.contains("You are not told"))
        XCTAssertEqual(signed.count, 0)
        XCTAssertEqual(try changes(), [])
    }

    func testAClosedPassphraseWindowIsANo() async throws {
        signing = .cancelled
        let answer = propose([["action": "suspend_agent", "id": "codex"]])
        await desk.allow(try await waiting())
        _ = await answer.value
        XCTAssertEqual(signed.map(\.action), ["agent.suspend"])
        XCTAssertEqual(cards[0].card.steps[0].state, .declined)
    }

    // MARK: Its identity

    func testItJoinsFirstAndOnlyOnce() async throws {
        let change: [String: Any] = ["action": "post_message", "to": ["codex"], "kind": "FYI", "title": "a", "text": "b"]
        let answer = propose([change])
        let id = try await waiting()
        XCTAssertEqual(cards[0].card.steps.map(\.action), [.join, .postMessage])
        await desk.allow(id, step: cards[0].card.steps[1].id)
        XCTAssertEqual(try changes(), [], "It can't sign before it has joined")
        await desk.allow(id)
        _ = await answer.value
        XCTAssertEqual(signed.map(\.action), ["agent.grant"])
        XCTAssertEqual(cards[0].card.steps.compactMap(\.result), ["It joined as codex-outbuild.", "Recorded as event 2."])
        XCTAssertEqual(try changes(), ["codex-outbuild in one with secret: agent join --id codex-outbuild --display-name OutBuild Agent",
                                       "codex-outbuild in one: message post --kind FYI --subject a --body b --to codex"])
        XCTAssertEqual(access.identity(in: "one"), "codex-outbuild")
        let next = propose([change])
        let second = try await waiting()
        XCTAssertEqual(cards[1].card.steps.map(\.action), [.postMessage])
        desk.decline(second)
        _ = await next.value
    }

    func testDecliningToLetItJoinSkipsItsWork() async throws {
        let answer = propose([["action": "post_message", "to": ["codex"], "kind": "FYI", "title": "a", "text": "b"], ["action": "cancel_task", "id": "ship", "reason": "x"]])
        let id = try await waiting()
        desk.decline(id, step: cards[0].card.steps[0].id)
        XCTAssertEqual(cards[0].card.steps.map(\.state), [.declined, .skipped, .waiting], "The owner's own change can still go ahead")
        desk.decline(id)
        _ = await answer.value
        XCTAssertEqual(signed.count, 0)
    }

    func testWhoItIs() {
        func agents(_ list: [String: String]) -> [String: DetailedAgent] {
            list.reduce(into: [:]) { result, item in
                let data = try! JSONSerialization.data(withJSONObject: agent(item.key, "Assistant", item.value))
                result[item.key] = try! JSONDecoder().decode(DetailedAgent.self, from: data)
            }
        }
        XCTAssertEqual(AgentDesk.standing(known: nil, among: [:]), .absent("codex-outbuild", note: nil))
        XCTAssertEqual(AgentDesk.standing(known: "codex-outbuild", among: agents(["codex-outbuild": "ACTIVE"])), .joined("codex-outbuild"))
        XCTAssertEqual(AgentDesk.standing(known: "codex-outbuild", among: agents(["codex-outbuild": "SUSPENDED"])), .suspended("codex-outbuild"))
        guard case .absent("codex-outbuild-2", let taken?) = AgentDesk.standing(known: nil, among: agents(["codex-outbuild": "ACTIVE"])),
              case .absent("codex-outbuild-2", let revoked?) = AgentDesk.standing(known: "codex-outbuild", among: agents(["codex-outbuild": "REVOKED"]))
        else { return XCTFail("It must take another ID and say so") }
        XCTAssertTrue(taken.contains("already has an agent"))
        XCTAssertTrue(revoked.contains("was revoked"))
    }

    func testASuspendedAgentDoesNothing() async throws {
        joined()
        let change: [String: Any] = ["action": "post_message", "to": ["codex"], "kind": "FYI", "title": "a", "text": "b"]
        let answer = propose([change])
        let id = try await waiting()
        try self.change("agents", "codex-outbuild", ["status": "SUSPENDED"])
        await desk.allow(id)
        XCTAssertEqual(cards[0].card.steps[0].state, .failed)
        _ = await answer.value
        let next = await propose([change]).value
        XCTAssertTrue(next.failed && next.text.contains("suspended"))
        XCTAssertEqual(try changes(), [])
    }

    // MARK: Allowed for a chat

    func testAllowingAKindCoversOneKindOneProjectAndOneChat() async throws {
        joined()
        let message: [String: Any] = ["action": "post_message", "to": ["codex"], "kind": "FYI", "title": "a", "text": "b"]
        let first = propose([message])
        await desk.allowForChat(try await waiting())
        _ = await first.value
        let second = await propose([message]).value
        XCTAssertFalse(second.failed)
        XCTAssertTrue(cards[1].card.wasAllowed)
        XCTAssertEqual(try changes().count, 2)

        for (changes, chat) in [([["action": "create_document", "title": "a", "text": "b"]], chat),
                                ([message, ["action": "cancel_task", "id": "ship", "reason": "x"]], chat), ([message], UUID())] as [([[String: Any]], UUID)] {
            let answer = propose(changes, chat: chat)
            desk.decline(try await waiting(chat))
            _ = await answer.value
        }
        desk.stopAllowing(.init(action: .postMessage, projectID: "one", projectName: "one"), chat: chat)
        let last = propose([message])
        desk.decline(try await waiting())
        _ = await last.value
        XCTAssertEqual(try changes().count, 2)
        desk.allowed[chat].map { XCTAssertTrue($0.isEmpty) }
    }

    // MARK: Questions and endings

    func testAQuestionIsAnsweredWithAChoiceOrWords() async throws {
        let one = ask("Which one?", ["A", "B"])
        desk.reply(try await waiting(), "B")
        let chosen = await one.value
        XCTAssertEqual(chosen.text, "The person answered: B")
        let two = ask("Which one?", ["A", "B"])
        desk.skipQuestion(try await waiting())
        let skipped = await two.value
        XCTAssertTrue(skipped.text.contains("skipped"))
        let bad = await ask("Which one?", ["A"]).value
        XCTAssertTrue(bad.failed)
    }

    func testWordsInsteadOfAClickDeclineAndArePassedOn() async throws {
        let answer = propose([["action": "cancel_task", "id": "ship", "reason": "x"]])
        desk.reply(try await waiting(), "Release it instead")
        let told = await answer.value
        XCTAssertTrue(told.text.contains("The person wrote instead: Release it instead"))
        XCTAssertEqual(try changes(), [])
    }

    func testWhenTheReplyEndsTheCardDoesToo() async throws {
        let answer = propose([["action": "cancel_task", "id": "ship", "reason": "x"]])
        let id = try await waiting()
        desk.close(chat: chat)
        let told = await answer.value
        XCTAssertTrue(told.failed)
        XCTAssertEqual(cards[0].card.steps[0].state, .unanswered)
        await desk.allow(id)
        XCTAssertEqual(try changes(), [])
    }

    func testASavedCardCannotRun() throws {
        let step = AgentCard.Step(id: "a", action: .cancelTask, projectID: "one", projectName: "one", signer: "alex", title: "Cancel", rows: [], text: [])
        var running = step
        running.state = .running
        var chat = AgentChat()
        chat.messages = [AgentMessage(role: .agent, parts: [.init(id: "c", kind: .card, text: "", card: AgentCard(steps: [step, running]))], state: .working)]
        let store = AgentChatStore(folder: folder.appendingPathComponent("Chats"))
        try store.save(chat)
        let card = try XCTUnwrap(store.load().first?.messages.first?.parts.first?.card)
        XCTAssertEqual(card.steps.map(\.state), [.unanswered, .failed])
        XCTAssertFalse(card.isWaiting)
    }

    func testChangedLinesKeepTheirPlace() {
        func marks(_ old: String, _ new: String) -> String {
            AgentCard.Line.changes(from: old, to: new).map { ["same": " ", "added": "+", "removed": "-", "gap": "~"][$0.mark.rawValue]! + $0.text }.joined(separator: "|")
        }
        XCTAssertEqual(marks("a\nb\nc\nd\ne\nf\ng", "A\nb\nc\nd\ne\nf"), "-a|+A| b|~| f|-g")
        XCTAssertEqual(marks("a", "a\nb"), " a|+b")
        XCTAssertEqual(marks("a\nb", ""), "-a|-b|+")
    }

    // MARK: Helpers

    private var cliFile: URL { folder.appendingPathComponent("outbuild") }
    private var stateFile: URL { folder.appendingPathComponent("state.json") }
    private func agent(_ id: String, _ role: String, _ status: String = "ACTIVE") -> [String: Any] {
        ["id": id, "display_name": id, "status": status, "role": role, "principal_type": "AGENT", "scopes": ["*"], "capabilities": ["*"]]
    }

    private func save(_ state: [String: Any]) throws { try JSONSerialization.data(withJSONObject: state).write(to: stateFile) }
    private func change(_ kind: String, _ id: String, _ values: [String: Any]) throws {
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
        var items = state[kind] as? [String: Any] ?? [:]
        items[id] = (items[id] as? [String: Any] ?? [:]).merging(values) { $1 }
        state[kind] = items
        try save(state)
    }

    private func joined() {
        access.setIdentity("codex-outbuild", in: "one")
        try? change("agents", "codex-outbuild", agent("codex-outbuild", "Assistant"))
    }

    private func toolbox(_ chat: UUID? = nil) -> AgentToolbox {
        let (desk, chat, folder, id) = (desk!, chat ?? self.chat, folder!, access.identity(in: "one"))
        return .live(cli: cliFile, projects: { _ in
            [AgentProject(id: "one", name: "one", folder: folder, profile: LocalProfile(name: "one:alex", actor: "alex", project_root: folder.path), agentID: id)]
        }, proposed: { _, proposal in try await desk.propose(proposal, chat: chat) }, asked: { _, question in try await desk.ask(question, chat: chat) })
    }

    private typealias Told = (text: String, failed: Bool)

    private func call(_ name: String, _ arguments: [String: Any], _ chat: UUID?) -> Task<Told, Never> {
        let toolbox = toolbox(chat)
        let request = try! JSONSerialization.data(withJSONObject: ["id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments]] as [String: Any])
        // A card nobody expected would wait for an answer forever.
        let limit = Task { [desk, chat = chat ?? self.chat] in
            try await Task.sleep(for: .seconds(8))
            desk?.close(chat: chat)
        }
        return Task {
            defer { limit.cancel() }
            let data = await toolbox.respond(to: request) ?? Data()
            let result = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["result"] as? [String: Any]
            return ((result?["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", result?["isError"] as? Bool == true)
        }
    }

    private func propose(_ changes: [[String: Any]], chat: UUID? = nil) -> Task<Told, Never> {
        call("propose_changes", ["why": "Because", "changes": changes.map { ["project": "one"].merging($0) { $1 } }], chat)
    }

    private func ask(_ question: String, _ choices: [String]) -> Task<Told, Never> { call("ask_person", ["question": question, "choices": choices], nil) }

    private func waiting(_ chat: UUID? = nil) async throws -> String {
        for _ in 0..<800 {
            if let id = desk.waiting(in: chat ?? self.chat) { return id }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("No card came")
        throw CancellationError()
    }

    /// Every command that changed something, and who it was signed as.
    private func changes() throws -> [String] {
        (try? String(contentsOf: folder.appendingPathComponent("changes"), encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
    }

    private static let cli = #"""
    #!/usr/bin/python3
    import json, os, sys
    here = os.path.dirname(os.path.abspath(__file__))
    s = json.load(open(here + "/state.json"))
    a, words = sys.argv[1:], []
    while a:
        w = a.pop(0)
        if w in ("--project", "--timeout", "--actor"):
            v = a.pop(0)
            if w == "--actor": actor = v
        elif w not in ("--json", "--non-interactive"): words.append(w)
    def end(result=None, error=None):
        print(json.dumps({"api_version": "outbuild/v1", "ok": error is None, "result": result, "error": error and {"code": "REFUSED", "message": error}}))
        sys.exit(0 if error is None else 1)
    def value(flag):
        for i, w in enumerate(words):
            if w == flag: return words[i + 1]
            if w.startswith(flag + "="): return w[len(flag) + 1:]
    kind, verb = words[0], words[1] if len(words) > 1 else ""
    bound = os.environ.get("OUTBUILD_ACTOR")
    if bound and bound != actor: end(error="wrong identity")
    if not bound and actor != "alex": end(error="not bound to " + actor)
    if kind == "doctor" and "--fix" not in words: end({"healthy": False, "findings": s["findings"]})
    if kind == "project": end(error="no plan")
    plural = {"agent": "agents", "task": "tasks", "document": "documents", "message": "messages"}.get(kind)
    if verb == "list": end(s[plural])
    if verb == "show": end(s[plural][value("--id")]) if value("--id") in s[plural] else end(error="not found")
    if value("--to") == "fail": end(error="Nobody is called fail")
    s["count"] = s.get("count", 0) + 1
    id = value("--id") or "new-%d" % s["count"]
    if kind == "doctor": s["findings"] = [f for f in s["findings"] if "fix" not in f]
    elif verb == "join":
        if os.environ.get("OUTBUILD_JOIN_TOKEN") != "secret": end(error="no invitation")
        s["agents"][id] = {"id": id, "display_name": id, "status": "ACTIVE", "role": "Assistant", "principal_type": "AGENT"}
    elif verb in ("release", "cancel", "offer"):
        s["tasks"][id].update(status={"release": "OPEN", "cancel": "CANCELLED", "offer": "OFFERED"}[verb], changed=s["count"])
        if verb == "release": s["tasks"][id].pop("owner", None)
    json.dump(s, open(here + "/state.json", "w"))
    who = (bound + " in " + os.environ.get("OUTBUILD_PROJECT_ID", "?") + (" with " + os.environ["OUTBUILD_JOIN_TOKEN"] if "OUTBUILD_JOIN_TOKEN" in os.environ else "")) if bound else actor
    open(here + "/changes", "a").write(who + ": " + " ".join(words).replace("\n", "\\n") + "\n")
    end({"healthy": False, "findings": s["findings"]} if kind == "doctor" else {"entity_id": id, "sequence": s["count"], "actor": actor, "type": kind + "." + verb})
    """#
}
