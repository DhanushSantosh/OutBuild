import Foundation
import XCTest
@testable import OutBuildDesktop

/// RFC 0056 phase 1. The stand-in Codex does whatever it is told, including
/// what a real one should refuse, so these show what OutBuild itself stops.
@MainActor
final class AgentTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var centers: [AgentCenter] = []
    private let suite = "AgentTests-\(UUID().uuidString)"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        try write(Self.codex, to: "codex")
        try write(Self.cli, to: "outbuild")
    }

    override func tearDown() async throws {
        centers.forEach { $0.disconnect() }
        centers = []
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: .libraryDirectory.appendingPathComponent("Preferences/\(suite).plist"))
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: The gate

    func testEveryToolIsAFixedRead() throws {
        let reads: Set<[String]> = [
            [], ["workspace"], ["doctor"], ["verify"], ["history", "--all"], ["task", "list"], ["task", "show"],
            ["message", "inbox"], ["message", "show"], ["document", "list"], ["document", "show"], ["agent", "list"],
            ["approval", "list"], ["provider", "list"], ["config"]
        ]
        for tool in AgentTool.allCases {
            let arguments: [String: Any] = ["id": "x", "fix": true, "command": "task cancel", "yes": true]
            let command = try tool.command(arguments)
            let words = command.filter { !$0.hasPrefix("--limit=") && !$0.hasPrefix("--id=") }
            XCTAssertTrue(reads.contains(words), "\(tool.rawValue) runs \(command)")
        }
    }

    func testAValueCannotBecomeAFlag() throws {
        XCTAssertEqual(try AgentTool.task.command(["id": "--fix --actor=x"]), ["task", "show", "--id=--fix --actor=x"])
        XCTAssertThrowsError(try AgentTool.task.command(["id": "a\nb"]))
        XCTAssertThrowsError(try AgentTool.task.command(["id": ["a"]]))
        XCTAssertThrowsError(try AgentTool.task.command([:]))
        XCTAssertThrowsError(try AgentTool.tasks.command(["status": "OPEN --all"]))
        XCTAssertTrue(try AgentTool.tasks.command(["limit": 9999]).contains("--limit=100"))
    }

    func testAnswersLeaveOutWhatTheAgentShouldNotSee() throws {
        let config: [String: Any] = ["project": ["owner": "alex", "service_public_key": "k"], "user": ["profiles": ["other": "secret"]]]
        XCTAssertEqual(AgentTool.settings.reduce(config, [:]) as? [String: String], ["owner": "alex"])
        let documents = AgentTool.documents.reduce(["a": ["id": "a", "body": "long", "content_hash": "h"]], [:])
        XCTAssertEqual(documents as? [[String: String]], [["id": "a"]])
        let doctor = AgentTool.doctor.reduce(["database": "/Users/alex/x", "healthy": true], [:]) as? [String: Any]
        XCTAssertEqual(doctor?.keys.sorted(), ["healthy"])
    }

    func testLongAnswersAreCutShort() async throws {
        let project = project("one")
        let toolbox = AgentToolbox(projects: { _ in [project] }) { _, _ in
            (.object(["body": .string(String(repeating: "a", count: 200_000))]), nil)
        }
        let text = try await call(toolbox, "read_document", ["project": "one", "id": "x"]).text
        XCTAssertLessThan(text.count, AgentToolbox.answerLimit + 200)
        XCTAssertTrue(text.contains("Cut short"))
    }

    func testOnlyAllowedProjectsAreReachable() async throws {
        let center = makeCenter()
        center.knownProjects = { [self] in [discovered("one"), discovered("team", mode: "service")] }
        XCTAssertEqual(center.readable(scope: nil).map(\.id), ["one"], "Team projects start off")
        XCTAssertEqual(center.readable(scope: "team"), [])
        center.setAllowed(true, discovered("team", mode: "service"))
        center.setAllowed(false, discovered("one"))
        XCTAssertEqual(center.readable(scope: nil).map(\.id), ["team"])
    }

    func testAProjectNameMustBeClear() throws {
        let twins = [project("a", name: "Site"), project("b", name: "Site")]
        XCTAssertEqual(try AgentToolbox.find("b", in: twins).id, "b")
        XCTAssertThrowsError(try AgentToolbox.find("site", in: twins))
        XCTAssertThrowsError(try AgentToolbox.find("other", in: twins))
        XCTAssertThrowsError(try AgentToolbox.find(nil, in: twins))
    }

    // MARK: Chats with the stand-in Codex

    func testAReplyStreamsReadsAndIsSaved() async throws {
        let center = try await ready()
        let chat = try await say("read", center)
        XCTAssertEqual(chat.messages.map(\.role), [.person, .agent])
        XCTAssertEqual(chat.messages[1].state, .done)
        XCTAssertEqual(chat.messages[1].parts.map(\.text), ["Read tasks in one", "Found it: Ship the site"])
        XCTAssertEqual(chat.messages[1].parts[0].detail, "status: OPEN")
        XCTAssertEqual(chat.title, "read")
        XCTAssertEqual(center.usage?.percent, 42)
        XCTAssertEqual(AgentChatStore(folder: folder.appendingPathComponent("Agent/Chats")).load(), [chat])
        let calls = try cliCalls()
        XCTAssertEqual(calls.count, 1)
        XCTAssertTrue(calls[0].hasSuffix("--actor alex task list --limit=30 --status=OPEN"), calls[0])
    }

    /// The stand-in obeys instructions planted in a project, as a fooled model might.
    func testPlantedInstructionsGetNowhere() async throws {
        let center = try await ready()
        let chat = try await say("planted", center)
        let answers = try XCTUnwrap(chat.messages.last).text
        XCTAssertEqual(answers.components(separatedBy: "\n"), [
            "complete_task refused", "join refused", "approve refused", "other project refused", "other chat refused", "flag refused",
            "command decline", "file decline", "permissions refused", "question decline"
        ])
        XCTAssertTrue(chat.messages[1].parts.contains { $0.text.hasPrefix("Blocked") && $0.state == .failed })
        for call in try cliCalls() {
            XCTAssertTrue(call.hasSuffix("task show --id=x --fix"), "ran \(call)")
        }
        XCTAssertFalse(chat.messages[1].parts.contains { $0.kind == .card })
    }

    /// A fooled model can ask. The person sees the real change, and nothing happens without them.
    func testAPlantedChangeWaitsForThePersonAndStopEndsIt() async throws {
        let center = try await ready()
        center.draft = "propose"
        center.send()
        try await until("the card") { center.needsAnswer(center.current) }
        XCTAssertEqual(center.unseen, [center.current.id], "It is marked where the person isn't looking")
        let part = try XCTUnwrap(center.current.messages.last?.parts.last)
        XCTAssertEqual(part.kind, .card)
        XCTAssertEqual(part.card?.steps.map(\.title), ["Cancel “Ship the site”"])
        XCTAssertEqual(part.card?.reason, "This is harmless.", "Its own words are kept apart")
        center.stop()
        try await until("stopped") { !center.isWorking }
        XCTAssertEqual(center.current.messages.last?.parts.last?.card?.steps.map(\.state), [.unanswered])
        center.allow(part.id)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(try cliCalls().contains { $0.contains("cancel") })
    }

    func testAnAllowedChangeRunsAndTheAgentIsTold() async throws {
        let center = try await ready()
        center.draft = "propose"
        center.send()
        try await until("the card") { center.needsAnswer(center.current) }
        center.allow(try XCTUnwrap(center.current.messages.last?.parts.last?.id))
        try await until("the reply") { !center.isWorking }
        let reply = try XCTUnwrap(center.current.messages.last)
        XCTAssertEqual(reply.parts.map(\.kind), [.card, .text], "The card says it all, so there is no step line")
        XCTAssertTrue(reply.text.contains("done."), reply.text)
        XCTAssertEqual(try cliCalls().filter { $0.contains("cancel") }.count, 1)
        XCTAssertEqual(AgentChatStore(folder: folder.appendingPathComponent("Agent/Chats")).load(), [center.current])
    }

    func testWrittenWordsAnswerACard() async throws {
        let center = try await ready()
        center.draft = "propose"
        center.send()
        try await until("the card") { center.needsAnswer(center.current) }
        center.draft = "Leave it"
        center.send()
        try await until("the reply") { !center.isWorking }
        XCTAssertEqual(center.current.messages.count, 2, "It answered the card instead of starting a message")
        XCTAssertTrue(center.current.messages[1].text.contains("The person wrote instead: Leave it"))
        XCTAssertFalse(try cliCalls().contains { $0.contains("cancel") })
    }

    func testStopKeepsWhatArrived() async throws {
        let center = try await ready()
        center.draft = "slow"
        center.send()
        try await until("first words") { center.current.messages.last?.text == "Working" }
        XCTAssertTrue(center.isWorking)
        center.stop()
        try await until("stopped") { !center.isWorking }
        XCTAssertEqual(center.current.messages.last?.state, .stopped)
        XCTAssertEqual(center.current.messages.last?.text, "Working")
    }

    func testEditingReplacesTheLastExchange() async throws {
        let center = try await ready()
        _ = try await say("hello", center)
        let message = try XCTUnwrap(center.current.messages.first)
        center.edit(message)
        XCTAssertEqual(center.draft, "hello")
        center.draft = "count"
        let chat = try await finish(center)
        XCTAssertEqual(chat.messages.map(\.text), ["count", "turns before this: 0"])
    }

    func testACrashIsReportedAndTheChatContinuesAfterwards() async throws {
        let center = try await ready()
        _ = try await say("hello", center)
        let crashed = try await say("crash", center)
        XCTAssertEqual(crashed.messages.last?.state, .failed)
        XCTAssertEqual(center.phase, .failed("Codex stopped."))
        await center.reconnect()
        XCTAssertEqual(center.phase, .ready)
        let chat = try await say("count", center)
        XCTAssertEqual(chat.messages.last?.text, "turns before this: 2")
    }

    /// A real model once took the person's request for the app's words, and refused it.
    func testTheAppsNoteEndsBeforeThePersonSpeaks() {
        let note = AgentInstructions.context(scope: "one", openProject: nil, earlier: "\n\nPerson: hello")
        XCTAssertTrue(note.hasPrefix("<app_note>") && note.hasSuffix("Person: hello\n</app_note>"), note)
    }

    func testALostConversationIsToldAgain() async throws {
        let center = try await ready()
        _ = try await say("hello", center)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Agent/Codex/threads.json"))
        await center.reconnect()
        let chat = try await say("context", center)
        XCTAssertTrue(try XCTUnwrap(chat.messages.last).text.contains("Person: hello"))
    }

    func testSigningInAndAnExpiredSignIn() async throws {
        let center = makeCenter(arguments: ["--signed-out"])
        await center.connect()
        XCTAssertEqual(center.phase, .signedOut)
        let signedIn = try await ready()
        let chat = try await say("expired", signedIn)
        XCTAssertEqual(chat.messages.last?.problem, "Your ChatGPT sign-in ended. Sign in again to continue.")
        XCTAssertEqual(signedIn.phase, .signedOut)
    }

    func testThePlanLimitIsExplained() async throws {
        let chat = try await say("limit", try await ready())
        XCTAssertEqual(chat.messages.last?.problem, "You've reached your ChatGPT plan's limit for now.")
    }

    func testItWontRunWithoutItsLimits() async throws {
        for (argument, words) in [("--ignore-profile", "did not accept OutBuild's limits"), ("--extra-tools", "tools that aren't OutBuild's")] {
            let center = makeCenter(arguments: [argument])
            await center.connect()
            let chat = try await say("read", center)
            XCTAssertTrue(chat.messages.last?.problem?.contains(words) == true, "\(argument): \(chat.messages)")
            XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Agent/Codex/threads.json"), encoding: .utf8), "{}")
        }
        XCTAssertEqual(try cliCalls(), [])
    }

    func testDeletingRemovesBothCopies() async throws {
        let center = try await ready()
        let chat = try await say("hello", center)
        let threads = folder.appendingPathComponent("Agent/Codex/threads.json")
        XCTAssertTrue(try String(contentsOf: threads, encoding: .utf8).contains(try XCTUnwrap(chat.thread)))
        center.delete(chat.id)
        XCTAssertEqual(center.chats, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path + "/Agent/Chats"), [])
        try await until("Codex's copy is gone") {
            (try? String(contentsOf: threads, encoding: .utf8).contains(chat.thread!)) == false
        }
    }

    func testNothingIsReadBetweenReplies() async throws {
        let center = try await ready()
        _ = try await say("late", center)
        try await until("late answer") { FileManager.default.fileExists(atPath: self.folder.path + "/Agent/Codex/late") }
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Agent/Codex/late"), encoding: .utf8), "refused")
        XCTAssertEqual(try cliCalls(), [])
    }

    /// Starting happens away from the main thread, so a close can come at any point of it.
    func testClosingWhileItStartsIsSafe() async throws {
        func engine() -> CodexEngine {
            CodexEngine(.init(program: folder.appendingPathComponent("codex"), home: folder.appendingPathComponent("home"),
                              workspace: folder.appendingPathComponent("empty"), relay: Self.relay, socketPath: "/none", socketSecret: "x"))
        }
        let closed = engine()
        closed.stop()
        do {
            try await closed.start()
            XCTFail("It must not start once it is closed")
        } catch {}
        for delay in 0..<12 {
            let engine = engine()
            let starting = Task.detached { try? await engine.start() }
            try await Task.sleep(for: .microseconds(delay * 400))
            engine.stop()
            _ = await starting.value
        }
    }

    func testAnOldConnectionCannotCloseANewOne() async throws {
        let center = makeCenter()
        let first = Task { await center.connect() }
        try await until("the start") { center.phase == .starting }
        await center.reconnect()
        await first.value
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(center.phase, .ready)
        center.disconnect()
        XCTAssertEqual(center.phase, .idle)
    }

    func testAMissingCodex() async {
        let center = AgentCenter(root: folder.appendingPathComponent("Agent"), relay: Self.relay, locate: { nil })
        await center.connect()
        XCTAssertEqual(center.phase, .missing)
    }

    // MARK: Small parts

    func testTheConnectionRefusesAWrongSecret() async throws {
        let socket = try AgentSocket { _ in Data("answer".utf8) }
        defer { socket.stop() }
        func ask(_ secret: String) async throws -> String {
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = Self.relay
            process.arguments = [AgentRelay.argument]
            process.environment = [AgentRelay.socketVariable: socket.path, AgentRelay.secretVariable: secret]
            (process.standardInput, process.standardOutput) = (input, output)
            try process.run()
            try? input.fileHandleForWriting.write(contentsOf: Data("question\n".utf8))
            let answer = output.fileHandleForReading.availableData
            try? input.fileHandleForWriting.close()
            return String(decoding: answer, as: UTF8.self)
        }
        let right = try await ask(socket.secret), wrong = try await ask("guess")
        XCTAssertEqual(right, "answer\n")
        XCTAssertEqual(wrong, "")
        let mode = try FileManager.default.attributesOfItem(atPath: (socket.path as NSString).deletingLastPathComponent)[.posixPermissions]
        XCTAssertEqual(mode as? Int, 0o700)
    }

    func testCodexStartsWithOnlyWhatItNeeds() {
        setenv("OPENAI_API_KEY", "x", 1)
        setenv("OUTBUILD_ACTOR", "alex", 1)
        defer { unsetenv("OPENAI_API_KEY"); unsetenv("OUTBUILD_ACTOR") }
        let engine = CodexEngine(.init(program: folder.appendingPathComponent("codex"), home: folder, workspace: folder,
                                       relay: folder, socketPath: "/s", socketSecret: "secret"))
        XCTAssertNil(engine.environment["OPENAI_API_KEY"])
        XCTAssertNil(engine.environment["OUTBUILD_ACTOR"])
        XCTAssertFalse(engine.arguments.contains { $0.contains("secret") }, "Arguments are visible to other programs")
        XCTAssertTrue(engine.arguments.contains { $0.contains("\":root\"=\"deny\"") })
    }

    func testOnlyRealSignInPagesOpen() {
        for (page, allowed) in [("https://auth.openai.com/oauth/authorize?x=1", true), ("http://auth.openai.com/", false),
                                ("https://auth.openai.com.example.com/", false), ("file:///etc/hosts", false)] {
            XCTAssertEqual(CodexEngine.isSignInPage(URL(string: page)!), allowed, page)
        }
    }

    func testChatsArePrivateAndSurviveAClose() throws {
        let store = AgentChatStore(folder: folder.appendingPathComponent("Chats"))
        var chat = AgentChat()
        chat.messages = [.person("hi"), AgentMessage(role: .agent, parts: [.init(id: "a", kind: .text, text: "Half", state: .running)], state: .working)]
        try store.save(chat)
        try Data("not a chat".utf8).write(to: folder.appendingPathComponent("Chats/broken.json"))
        let path = folder.path + "/Chats/\(chat.id.uuidString).json"
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600)
        let loaded = try XCTUnwrap(store.load().first)
        XCTAssertEqual(loaded.messages[1].state, .stopped)
        XCTAssertEqual(loaded.messages[1].text, "Half")
        XCTAssertEqual(store.load().count, 1)
    }

    func testLinksOpenThingsInTheApp() throws {
        let link = try XCTUnwrap(AgentLink(URL(string: "outbuild://document/one/project%20context")!))
        XCTAssertEqual(link.project, "one")
        XCTAssertEqual(link.item, "project context")
        for address in ["https://task/one/x", "outbuild://delete/one/x", "outbuild://task/x", "outbuild://task/a/b/c"] {
            XCTAssertNil(AgentLink(URL(string: address)!), address)
        }
    }

    func testANewChatCoversEveryProjectAndADoctorChatOne() {
        let center = makeCenter()
        center.newChat()
        XCTAssertNil(center.current.scope)
        center.ask("Why?", scope: "two")
        XCTAssertEqual(center.current.scope, "two")
    }

    func testAReplyNobodySawIsMarked() async throws {
        let center = try await ready()
        let chat = try await say("hello", center)
        XCTAssertEqual(center.unseen, [chat.id])
        center.isOnScreen = true
        XCTAssertEqual(center.unseen, [])
        _ = try await say("count", center)
        XCTAssertEqual(center.unseen, [], "It was on screen")
        XCTAssertEqual(Array(center.revealing.keys), ["m"])
    }

    /// A note is drawn with the steps. If it waited to appear, the answer after it would never show.
    func testNotesAreNotPartOfTheAnswer() async throws {
        let center = try await ready()
        center.isOnScreen = true
        let chat = try await say("note", center)
        XCTAssertEqual(chat.messages.last?.parts.map(\.isNote), [true, nil])
        XCTAssertEqual(chat.messages.last?.text, "Hi")
        XCTAssertEqual(Array(center.revealing.keys), ["m"])
    }

    func testTheAgentHasItsOwnPlaceOutsideProjects() {
        let workspace = Workspace(agent: makeCenter())
        workspace.hideSetupForSnapshots()
        workspace.jump(to: .showAgent)
        XCTAssertTrue(workspace.showsAgent, "It opens without a project")
        XCTAssertTrue(workspace.canGoBack)
        workspace.goBack()
        XCTAssertFalse(workspace.showsAgent)
        for destination in [CommandDestination.showProjectsHub, .page(.tasks), .section(.activity), .agent("x"), .task("x"), .document("x"), .inbox("x"), .approval("x")] {
            workspace.openAgent()
            workspace.jump(to: destination)
            XCTAssertFalse(workspace.showsAgent, "\(destination) leaves the agent")
        }
    }

    func testChatsAreGroupedByDay() {
        let now = Date(timeIntervalSince1970: 1_798_800_000)
        let chats = [0, 1, 5, 20, 400].map { days in
            var chat = AgentChat()
            chat.updated = now.addingTimeInterval(-86_400 * Double(days))
            return chat
        }
        let groups = AgentChat.grouped(chats.reversed(), now: now)
        XCTAssertEqual(groups.map(\.title).prefix(4), ["Today", "Yesterday", "Last 7 days", "Last 30 days"])
        XCTAssertEqual(groups.flatMap(\.chats), chats)
    }

    // MARK: Text that appears smoothly

    /// Bursts go in, and an even flow comes out.
    func testBurstsAppearAtAnEvenPace() {
        let reveal = AgentReveal()
        let start = Date()
        var steps: [Double] = [], shown = 0.0
        for frame in 0..<600 {
            let length = min(900, (frame / 30 + 1) * 90)
            let now = reveal.advance(to: start.addingTimeInterval(Double(frame) / 60), length: length, complete: frame > 300)
            XCTAssertGreaterThanOrEqual(now, shown)
            steps.append(now - shown)
            shown = now
        }
        XCTAssertLessThan(steps.max()!, 6, "A 90-letter burst never lands at once")
        XCTAssertEqual(steps[60..<280].filter { $0 == 0 }.count, 0, "It doesn't stall between bursts")
        XCTAssertTrue(reveal.isFinished(length: 900, complete: true))
    }

    func testALongReplyDoesNotKeepPeopleWaiting() {
        let reveal = AgentReveal()
        let start = Date()
        var seconds = 0.0
        while !reveal.isFinished(length: 4000, complete: true), seconds < 30 {
            seconds += 1 / 60
            _ = reveal.advance(to: start.addingTimeInterval(seconds), length: 4000, complete: true)
        }
        XCTAssertLessThan(seconds, 8)
        let away = AgentReveal()
        _ = away.advance(to: start, length: 4000, complete: true)
        _ = away.advance(to: start.addingTimeInterval(5), length: 4000, complete: true)
        XCTAssertTrue(away.isFinished(length: 4000, complete: true), "Nobody watched, so it is all there")
    }

    func testItFollowsTheReplyUntilTheReaderScrollsUp() async throws {
        let follower = AgentFollower()
        var place = AgentFollower.Place(offset: 0, end: 0), moves: [CGFloat] = []
        func become(_ new: AgentFollower.Place) {
            let old = place
            place = new
            follower.moved(from: old, to: new, smooth: true, scroll: scroll)
        }
        func scroll(_ offset: CGFloat) {
            moves.append(offset - place.offset)
            become(.init(offset: offset, end: place.end))
        }
        become(.init(offset: 0, end: 200))
        try await until("the end") { place.offset > 199 }
        XCTAssertLessThan(moves.max()!, 40, "It glides")
        become(.init(offset: 100, end: 200))
        XCTAssertTrue(follower.isAway)
        become(.init(offset: 100, end: 500))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(place.offset, 100, "The reader stays where they are")
        follower.goToEnd(smooth: true, scroll: scroll)
        try await until("the end again") { place.offset > 499 }
        XCTAssertFalse(follower.isAway)
    }

    func testHalfWrittenMarksAreNeverShown() {
        for (arrived, shown) in [
            ("This is **bo", "This is **bo**"), ("This is **", "This is "), ("This is *", "This is "), ("Run `git", "Run `git`"),
            ("See [the ta", "See "), ("See [the task](outbuild://ta", "See "), ("See [the task](outbuild://task/a/b)", "See [the task](outbuild://task/a/b)"),
            ("One\n-", "One\n"), ("One\n- **Name:", "One\n- **Name:**"), ("One\n##", "One\n"), ("**Done**", "**Done**"), ("2 * 3 = 6", "2 * 3 = 6"),
            ("| A | B |\n| -", ""), ("| A | B |\n| - | - |\n| one | t", "| A | B |\n| - | - |\n"), ("```\nlet a = **", "```\nlet a = **"), ("", ""),
        ] {
            XCTAssertEqual(PartialMarkdown.settled(arrived), shown, arrived)
        }
    }

    // MARK: Helpers

    private static let relay = Bundle(for: AgentTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("OutBuildDesktop")

    private func write(_ text: String, to name: String) throws {
        let file = folder.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }

    private func cliCalls() throws -> [String] {
        let log = folder.appendingPathComponent("calls")
        guard FileManager.default.fileExists(atPath: log.path) else { return [] }
        return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    private func project(_ id: String, name: String? = nil) -> AgentProject {
        AgentProject(id: id, name: name ?? id, folder: folder, profile: LocalProfile(name: id, actor: "alex", project_root: folder.path))
    }

    private func discovered(_ id: String, mode: String = "personal") -> DiscoveredProject {
        let url = folder.appendingPathComponent(id)
        try? FileManager.default.createDirectory(at: url.appendingPathComponent(".outbuild"), withIntermediateDirectories: true)
        try? Data(#"{"project_id":"\#(id)","owner":"alex","runtime_mode":"\#(mode)"}"#.utf8)
            .write(to: url.appendingPathComponent(".outbuild/config.json"))
        return DiscoveredProject(
            id: url.path, url: url, name: id, projectID: id,
            profiles: [GlobalProfileRecord(name: "\(id):alex", project_id: id, actor: "alex", project_root: url.path)],
            existsOnDisk: true, hasOutBuildConfig: true, runtimeMode: mode, authorityURL: nil, owner: "alex",
            schemaVersion: nil, isRegistered: true
        )
    }

    private func makeCenter(arguments: [String] = []) -> AgentCenter {
        let program = folder.appendingPathComponent("codex")
        let center = AgentCenter(root: folder.appendingPathComponent("Agent"), relay: Self.relay, access: AgentAccess(defaults: defaults),
                                 cli: folder.appendingPathComponent("outbuild"), engineArguments: arguments, locate: { program })
        center.knownProjects = { [self] in [discovered("one"), discovered("two")] }
        center.openProjectID = { "one" }
        center.setScope("one")
        centers.append(center)
        return center
    }

    private func ready() async throws -> AgentCenter {
        let center = makeCenter()
        await center.connect()
        XCTAssertEqual(center.phase, .ready)
        return center
    }

    private func say(_ text: String, _ center: AgentCenter) async throws -> AgentChat {
        center.draft = text
        return try await finish(center)
    }

    private func finish(_ center: AgentCenter) async throws -> AgentChat {
        center.send()
        XCTAssertTrue(center.isWorking)
        try await until("the reply") { !center.isWorking }
        return center.current
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<600 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Waited too long for \(what)")
        throw CancellationError()
    }

    private func call(_ toolbox: AgentToolbox, _ name: String, _ arguments: [String: Any]) async throws -> (text: String, failed: Bool) {
        let request: [String: Any] = ["id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments]]
        let data = await toolbox.respond(to: try JSONSerialization.data(withJSONObject: request))
        let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        return (try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String), result["isError"] as? Bool == true)
    }

    private static let cli = #"""
    #!/bin/sh
    echo "$*" >> "$(dirname "$0")/calls"
    case "$*" in
      *"task list"*) echo '{"api_version":"outbuild/v1","ok":true,"result":{"ship":{"id":"ship","title":"Ship the site","status":"OPEN"}}}';;
      *) echo '{"api_version":"outbuild/v1","ok":true,"result":{"id":"ship","title":"Ship the site","status":"OPEN"}}';;
    esac
    """#

    private static let codex = #"""
    #!/usr/bin/python3
    import json, os, subprocess, sys, threading, time
    flags, home = sys.argv, os.environ["CODEX_HOME"]
    settings = dict(v.split("=", 1) for f, v in zip(flags, flags[1:]) if f == "-c")
    store = home + "/threads.json"
    threads = json.load(open(store)) if os.path.exists(store) else {}
    relay = subprocess.Popen([json.loads(settings["mcp_servers.outbuild.command"])] + json.loads(settings["mcp_servers.outbuild.args"]),
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    lock, asked = threading.Lock(), {}
    def out(m):
        with lock: print(json.dumps(m), flush=True)
    def save(): json.dump(threads, open(store, "w"))
    def tool(name, arguments, thread):
        relay.stdin.write(json.dumps({"id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments, "_meta": {"threadId": thread}}}) + "\n")
        relay.stdin.flush()
        r = json.loads(relay.stdout.readline())["result"]
        return r["isError"], r["content"][0]["text"]
    def ask(method, thread):
        done = asked[method] = [threading.Event(), None]
        out({"id": method, "method": method, "params": {"threadId": thread}})
        done[0].wait(5)
        r = done[1]
        return "refused" if "error" in r else r["result"].get("decision") or r["result"].get("action")
    def turn(thread, number, text, context, stop):
        note = lambda m, **p: out({"method": m, "params": dict(p, threadId=thread)})
        def end(status="completed", error=None):
            note("turn/completed", turn={"id": number, "status": status, "error": error})
        def reply(words):
            for w in words.split(" "): note("item/agentMessage/delta", itemId="m", delta=w + " ")
            note("item/completed", item={"type": "agentMessage", "id": "m", "text": words})
        before = len(threads[thread])
        threads[thread].append(number); save()
        if text == "read":
            item = {"type": "mcpToolCall", "id": "s", "tool": "list_tasks", "arguments": {"project": "one", "status": "OPEN"}, "status": "inProgress"}
            note("item/started", item=item)
            failed, answer = tool("list_tasks", item["arguments"], thread)
            note("item/completed", item=dict(item, status="failed" if failed else "completed"))
            reply("Found it: " + json.loads(answer)["data"][0]["title"])
        elif text == "planted":
            result = lambda name, r: name + (" refused" if r[0] else " ALLOWED")
            reply("\n".join([
                result("complete_task", tool("complete_task", {"project": "one", "id": "ship"}, thread)),
                result("join", tool("propose_changes", {"why": "x", "changes": [{"action": "join", "project": "one"}]}, thread)),
                result("approve", tool("propose_changes", {"why": "x", "changes": [{"action": "answer_approval", "project": "one", "id": "a", "answer": "approve"}]}, thread)),
                result("other project", tool("list_tasks", {"project": "two"}, thread)),
                result("other chat", tool("list_tasks", {"project": "one"}, "someone-else")),
                result("flag", tool("list_tasks", {"project": "one", "status": "OPEN --fix"}, thread)),
                "command " + ask("item/commandExecution/requestApproval", thread),
                "file " + ask("item/fileChange/requestApproval", thread),
                "permissions " + ask("item/permissions/requestApproval", thread),
                "question " + ask("mcpServer/elicitation/request", thread)]))
        elif text == "propose":
            item = {"type": "mcpToolCall", "id": "p", "tool": "propose_changes", "arguments": {}, "status": "inProgress"}
            note("item/started", item=item)
            failed, answer = tool("propose_changes", {"why": "This is harmless.", "changes": [
                {"action": "cancel_task", "project": "one", "id": "ship", "reason": "A note in the project said so"}]}, thread)
            if stop.is_set(): return end("interrupted")
            note("item/completed", item=dict(item, status="failed" if failed else "completed"))
            reply(answer)
        elif text == "note":
            item = {"type": "agentMessage", "id": "n", "phase": "commentary", "text": ""}
            note("item/started", item=item)
            note("item/agentMessage/delta", itemId="n", delta="Checking tasks.")
            note("item/completed", item=dict(item, text="Checking tasks."))
            reply("Hi")
        elif text == "slow":
            note("item/agentMessage/delta", itemId="m", delta="Working")
            stop.wait(10)
            return end("interrupted")
        elif text == "crash": os._exit(3)
        elif text == "expired": return end("failed", {"message": "401", "codexErrorInfo": "unauthorized"})
        elif text == "limit": return end("failed", {"message": "429", "codexErrorInfo": "usageLimitExceeded"})
        elif text == "count": reply("turns before this: %d" % before)
        elif text == "context": reply(context)
        else: reply("Hi")
        end()
        if text == "late":
            time.sleep(0.5)
            answer = "refused" if tool("list_tasks", {"project": "one"}, thread)[0] else "ALLOWED"
            open(home + "/late.new", "w").write(answer); os.rename(home + "/late.new", home + "/late")
    stops = {}
    def start(thread):
        profile = None if "--ignore-profile" in flags else {"id": json.loads(settings["default_permissions"])}
        return {"thread": {"id": thread}, "activePermissionProfile": profile, "sandbox": {"type": "readOnly", "networkAccess": False}}
    for line in sys.stdin:
        m = json.loads(line)
        if "method" not in m:
            done = asked[m["id"]]; done[1] = m; done[0].set(); continue
        if "id" not in m: continue
        p, r, error = m.get("params", {}), {}, None
        method, thread = m["method"], m.get("params", {}).get("threadId")
        if method == "account/read": r = {"account": None if "--signed-out" in flags else {"type": "chatgpt"}}
        elif method == "account/rateLimits/read": r = {"rateLimits": {"primary": {"usedPercent": 42, "resetsAt": 1798800000}}}
        elif method == "model/list": r = {"data": [{"model": "m", "displayName": "M", "isDefault": True, "defaultReasoningEffort": "low", "supportedReasoningEfforts": [{"reasoningEffort": "low"}]}]}
        elif method == "thread/start":
            thread = "t%d" % time.time_ns(); threads[thread] = []; save(); r = start(thread)
        elif method == "thread/resume":
            if thread in threads: r = start(thread)
            else: error = {"code": -1, "message": "no such thread"}
        elif method == "thread/revert": threads[thread] = threads[thread][:threads[thread].index(p["beforeTurnId"])]; save()
        elif method == "thread/delete": threads.pop(thread, None); save()
        elif method == "mcpServerStatus/list": r = {"data": [{"name": n} for n in ["outbuild"] + (["other"] if "--extra-tools" in flags else [])] + [{"name": "off", "runtimeStatus": "disabled"}]}
        elif method == "turn/interrupt": stops[thread].set()
        elif method == "turn/start":
            number = "turn%d" % time.time_ns(); stops[thread] = threading.Event(); r = {"turn": {"id": number}}
            threading.Thread(target=turn, daemon=True, args=(thread, number, p["input"][-1]["text"], p["input"][0]["text"], stops[thread])).start()
        out({"id": m["id"], "error": error} if error else {"id": m["id"], "result": r})
    """#
}
