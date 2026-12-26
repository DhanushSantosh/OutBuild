import Foundation
import XCTest
@testable import OutBuildDesktop

final class NativeWorkspaceTests: XCTestCase {
    func testReviewBelongsToReviewerEvenAfterLeaseExpires() throws {
        let json = #"{"id":"review","title":"Recovery","status":"REVIEW","owner":"claude","reviewer":"codex","lease_until":"2020-01-01T00:00:00Z"}"#
        let task = try JSONDecoder().decode(DetailedTask.self, from: Data(json.utf8))
        XCTAssertTrue(task.requiresReview(by: "codex"))
        XCTAssertFalse(task.requiresReview(by: "claude"))
    }

    func testBrandingUsesBuiltInActorPrefixesOnly() {
        XCTAssertEqual(ProviderMark.builtIn("codex-review"), "codex")
        XCTAssertEqual(ProviderMark.builtIn("Claude"), "claude")
        XCTAssertEqual(ProviderMark.builtIn("opencode-2"), "opencode")
        XCTAssertNil(ProviderMark.builtIn("codexclone"))
        XCTAssertNil(ProviderMark.builtIn("custom"))
    }

    @MainActor
    func testInboxNavigationAndDraftIsolation() async {
        let workspace = Workspace()
        let project = URL(fileURLWithPath: "/tmp/test-project")
        let key = ReplyKey(project: project, actor: "codex", message: "first")
        workspace.replyDrafts[key] = "Keep this draft"
        workspace.expandedEvidence = true
        workspace.inboxFilter = .unread
        workspace.jump(to: .inbox("action:first"))
        XCTAssertEqual(workspace.inboxFilter, .all)
        XCTAssertFalse(workspace.expandedEvidence)
        workspace.jump(to: .task("linked"))
        XCTAssertEqual(workspace.replyDrafts[key], "Keep this draft")
        XCTAssertNil(workspace.replyDrafts[ReplyKey(project: project, actor: "claude", message: "first")])
        let reply = PendingReply(key: key, recipient: "claude", subject: "Test", task: nil, body: "Keep this draft")
        let sent = await workspace.sendReply(reply)
        XCTAssertFalse(sent)
        XCTAssertEqual(workspace.replyDrafts[key], reply.body)
    }

    @MainActor
    func testAcknowledgementAndProjectSwitch() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["OUTBUILD_DESKTOP_TEST_PROJECT"] else {
            throw XCTSkip("Requires the disposable OutBuild integration fixture")
        }
        let secondPath = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_OTHER_PROJECT"])
        let profile = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_PROFILE"])
        let id = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_ACTION"])
        let workspace = Workspace()

        await workspace.openInteractive(URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.section, .inbox)
        XCTAssertEqual(workspace.selectedProfile?.id, profile)
        XCTAssertEqual(workspace.currentActor, "fixture-owner")
        XCTAssertNil(workspace.error)
        XCTAssertTrue(workspace.canAcknowledge)
        XCTAssertEqual(workspace.actions[id]?.status, "PENDING")
        let entry = try XCTUnwrap(workspace.allInboxEntries.first { $0.target == .action(id: id) })
        workspace.jump(to: .inbox(entry.id))
        XCTAssertEqual(workspace.section, .inbox)
        XCTAssertEqual(workspace.selectedInboxID, entry.id)
        await workspace.verify()
        let original = try XCTUnwrap(workspace.verification)
        XCTAssertTrue(original.verified)

        await workspace.acknowledge(id)
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.actions[id]?.status, "ACCEPTED")
        XCTAssertTrue(workspace.allInboxEntries.contains { $0.target == .action(id: id) && $0.needsAttention && !$0.isUnread })
        await workspace.acknowledge(id)
        await workspace.verify()
        XCTAssertEqual(workspace.verification?.events, original.events + 1)
        let key = ReplyKey(project: try XCTUnwrap(workspace.project), actor: workspace.currentActor, message: id)
        let reply = PendingReply(key: key, recipient: entry.sender, subject: "Re: " + entry.title,
                                 task: nil, body: "Reviewed in the desktop fixture.")
        workspace.replyDrafts[key] = reply.body
        let sent = await workspace.sendReply(reply)
        XCTAssertTrue(sent, workspace.error ?? "Reply failed")
        XCTAssertNil(workspace.replyDrafts[key])
        let duplicate = await workspace.sendReply(reply)
        XCTAssertFalse(duplicate)
        XCTAssertEqual(workspace.actions[id]?.status, "ACCEPTED")
        await workspace.verify()
        XCTAssertEqual(workspace.verification?.events, original.events + 2)
        let created = await workspace.createTask(
            id: "native-fixture-task", title: "Review notes", summary: "Desktop contract fixture",
            branch: "dev", repository: "fixture-repo", worktree: "", resources: ["docs"],
            risk: "ROUTINE", externalRef: ""
        )
        XCTAssertTrue(created, workspace.error ?? "Task creation failed")

        workspace.jump(to: .section(.overview))
        workspace.jump(to: .task("native-fixture-task"))
        XCTAssertEqual(workspace.section, .work)
        XCTAssertEqual(workspace.consumeTaskNavigation(), "native-fixture-task")
        XCTAssertNil(workspace.consumeTaskNavigation())
        workspace.workPath = ["native-fixture-task"]

        workspace.toggleWatchStream()
        defer { workspace.stopStreams() }
        for _ in 0..<60 {
            if !workspace.liveStreamEvents.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(workspace.liveStreamEvents.contains(where: { $0.line.contains("attention=") }))
        XCTAssertTrue(workspace.watchActive)

        await workspace.openInteractive(URL(fileURLWithPath: secondPath, isDirectory: true))
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.section, .inbox)
        XCTAssertEqual(workspace.selectedProfile?.actor, "fixture-owner")
        XCTAssertNotEqual(workspace.selectedProfile?.id, profile)
        XCTAssertTrue(workspace.canMutate)
        XCTAssertFalse(workspace.watchActive)
        XCTAssertTrue(workspace.liveStreamEvents.isEmpty)
        XCTAssertFalse(workspace.canGoBack)
        workspace.jump(to: .section(.agents))
        await workspace.open(URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.section, .work)
        XCTAssertEqual(workspace.selectedTaskID, "native-fixture-task")
        XCTAssertEqual(workspace.workPath, ["native-fixture-task"])
        XCTAssertEqual(workspace.selectedProfile?.id, profile)
        workspace.goBack()
        XCTAssertEqual(workspace.section, .overview)
        XCTAssertTrue(workspace.workPath.isEmpty)
        await workspace.open(URL(fileURLWithPath: secondPath, isDirectory: true))
        XCTAssertEqual(workspace.section, .agents)
        XCTAssertFalse(workspace.canGoForward)
        workspace.goBack()
        XCTAssertEqual(workspace.section, .inbox)
    }

    @MainActor
    func testTeamConnectivityControlsWrites() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let expectedConnectivity = env["OUTBUILD_DESKTOP_TEST_TEAM_CONNECTIVITY"] else {
            throw XCTSkip("Requires a disposable Team integration fixture")
        }
        let path = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_PROJECT"])
        let profile = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_PROFILE"])
        let action = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_ACTION"])
        let workspace = Workspace()

        await workspace.openInteractive(URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertEqual(workspace.selectedProfile?.id, profile)
        XCTAssertNil(workspace.error)
        let before = try XCTUnwrap(workspace.status?.integrity)
        XCTAssertTrue(before.verified)
        XCTAssertEqual(before.connectivity, expectedConnectivity)
        XCTAssertEqual(workspace.actions[action]?.status, "PENDING")

        let online = expectedConnectivity == "ONLINE"
        XCTAssertEqual(workspace.canMutate, online)
        await workspace.acknowledge(action)
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.actions[action]?.status, online ? "ACCEPTED" : "PENDING")
        XCTAssertEqual(workspace.status?.integrity.event_count, before.event_count + (online ? 1 : 0))
    }

    @MainActor
    func testElevatedApprovalRequiresTerminalAndClearsOnProjectSwitch() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let human = env["OUTBUILD_DESKTOP_TEST_ELEVATED_PROFILE"] else {
            throw XCTSkip("Requires a disposable human signer with an elevated key")
        }
        let path = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_PROJECT"])
        let other = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_OTHER_PROJECT"])
        let approval = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_APPROVAL"])
        let resultFile = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_SIGNING_COMMAND"])
        let workspace = Workspace()
        let command = ["approval", "approve", "--id", approval]

        await workspace.openInteractive(URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertEqual(workspace.selectedProfile?.id, human)
        let client = try XCTUnwrap(workspace.client)
        let before: Verification = try await client.request(["verify"])

        workspace.promptElevated(title: "Approve fixture", summary: "", impact: "", command: command)
        let humanRequest = try XCTUnwrap(workspace.elevatedRequest)
        let approvedWithoutTTY = await workspace.executeElevatedDirect(humanRequest)
        XCTAssertFalse(approvedWithoutTTY)
        XCTAssertTrue(workspace.error?.localizedCaseInsensitiveContains("passphrase") == true)

        let humanClient = try XCTUnwrap(workspace.client)
        let unchanged: Verification = try await humanClient.request(["verify"])
        XCTAssertEqual(unchanged.head, before.head)
        let terminalCommand = ManagedProcessController.shellCommandString(
            project: humanClient.project, profile: humanClient.profile, command: humanRequest.command
        )
        try terminalCommand.write(toFile: resultFile, atomically: true, encoding: .utf8)

        await workspace.openInteractive(URL(fileURLWithPath: other, isDirectory: true))
        XCTAssertNil(workspace.elevatedRequest)
        XCTAssertNotEqual(workspace.selectedProfile?.id, human)
        let launchedAfterSwitch = await workspace.launchElevatedInTerminal(humanRequest)
        XCTAssertFalse(launchedAfterSwitch)
    }

    @MainActor
    func testTerminalNavigationOrderAndHistory() {
        let workspace = Workspace()
        let pages = ProjectPage.hubs.flatMap(\.pages)
        XCTAssertEqual(ProjectPage.hubs.map(\.id), ["Command", "Work", "Team", "Relay", "Project"])
        XCTAssertEqual(pages.map(\.rawValue), [
            "Overview", "My work", "Blockers", "Approvals", "Tasks", "Documents",
            "Contracts & decisions", "Artifacts", "Drafts", "Archive search",
            "Agents", "Providers", "Inbox", "Activity", "Project settings", "Audit & health"
        ])
        for page in pages {
            workspace.jump(to: .page(page))
            XCTAssertEqual(workspace.page, page)
        }
        for page in pages.dropLast().reversed() {
            workspace.goBack()
            XCTAssertEqual(workspace.page, page)
        }
        workspace.goForward()
        XCTAssertEqual(workspace.page, .mine)
    }

    @MainActor
    func testHomeWaitsForDiscoveryBeforeTreatingAnEmptyListAsNoProjects() async {
        let workspace = Workspace()
        XCTAssertTrue(workspace.knownProjects.isEmpty)
        XCTAssertFalse(workspace.projectsLoaded)
        XCTAssertFalse(workspace.loadingProjects)
        XCTAssertFalse(workspace.hasNoProjects, "Home must not say there are no projects before discovery runs")
        await workspace.refreshKnownProjects()
        XCTAssertTrue(workspace.projectsLoaded)
        XCTAssertEqual(workspace.hasNoProjects, workspace.knownProjects.isEmpty)
    }

    @MainActor
    func testFreshLaunchOpensTheWelcomeHomeEvenWithProjects() async throws {
        let workspace = Workspace()
        XCTAssertTrue(workspace.opensWelcomeHome)
        await workspace.refreshKnownProjects()
        XCTAssertTrue(workspace.opensWelcomeHome, "Finding projects must not replace the welcome Home")
        guard let path = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_TEST_PROJECT"] else { return }
        XCTAssertFalse(workspace.knownProjects.isEmpty)
        await workspace.openInteractive(URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertFalse(workspace.opensWelcomeHome)
    }

    func testToolbarAccountsForBothSidebars() {
        let narrow = WorkspaceLayout(window: 920, sidebar: true)
        XCTAssertTrue(narrow.inspectorAsSheet)
        XCTAssertTrue(narrow.useSectionMenu(inspecting: true))
        let standard = WorkspaceLayout(window: 1280, sidebar: true)
        XCTAssertFalse(standard.inspectorAsSheet)
        XCTAssertFalse(standard.useSectionMenu(inspecting: false))
        XCTAssertTrue(standard.useSectionMenu(inspecting: true))
        XCTAssertFalse(WorkspaceLayout(window: 1280, sidebar: false).useSectionMenu(inspecting: true))
    }

    func testTimelineRequiresEntityTypeAndExplicitLink() throws {
        func event(_ type: String, _ id: String) throws -> HistoryEntry {
            let data = Data(#"{"event":{"id":"e","sequence":1,"actor":"a","type":"\#(type)","entity_id":"\#(id)"}}"#.utf8)
            return try JSONDecoder().decode(HistoryEntry.self, from: data)
        }
        XCTAssertTrue(try event("task.review", "task").belongs(to: "task", messages: []))
        XCTAssertTrue(try event("message.post", "note").belongs(to: "task", messages: ["note"]))
        XCTAssertFalse(try event("message.post", "task").belongs(to: "task", messages: []))
        XCTAssertFalse(try event("document.update", "task").belongs(to: "task", messages: ["task"]))
    }

    @MainActor
    func testTimelineReturnFromSignedActivity() {
        let workspace = Workspace()
        workspace.jump(to: .inbox("review:task"))
        workspace.inboxSurface = .timeline
        workspace.jump(to: .section(.activity))
        workspace.goBack()
        XCTAssertEqual(workspace.selectedInboxID, "review:task")
        XCTAssertEqual(workspace.inboxSurface, .timeline)
    }

    func testMissingAgentNameUsesIdentifier() throws {
        let data = Data(#"{"id":"codex","display_name":"   ","status":"ACTIVE"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DetailedAgent.self, from: data).displayLabel, "codex")
    }

    @MainActor
    func testBackRestoresDocumentSelectionAndForwardBranch() {
        let workspace = Workspace()
        workspace.jump(to: .document("first"))
        workspace.jump(to: .document("second"))
        workspace.goBack()
        XCTAssertEqual(workspace.selectedDocumentID, "first")
        workspace.goForward()
        XCTAssertEqual(workspace.selectedDocumentID, "second")
        workspace.goBack()
        workspace.jump(to: .document("third"))
        XCTAssertFalse(workspace.canGoForward)
    }

    func testProjectMonogramGeneration() {
        XCTAssertEqual(DiscoveredProject.makeMonogram(from: "OutBuild"), "OB")
        XCTAssertEqual(DiscoveredProject.makeMonogram(from: "Little Systems"), "LS")
        XCTAssertEqual(DiscoveredProject.makeMonogram(from: "my-app"), "MA")
        XCTAssertEqual(DiscoveredProject.makeMonogram(from: "backend"), "BA")
    }

    @MainActor
    func testNavigationHistoryBackAndForward() async {
        let workspace = Workspace()
        XCTAssertFalse(workspace.canGoBack)
        XCTAssertFalse(workspace.canGoForward)

        workspace.jump(to: .section(.work))
        workspace.jump(to: .section(.documents))
        XCTAssertEqual(workspace.section, .documents)
        XCTAssertEqual(workspace.navBackStack, [.inbox, .work])
        XCTAssertTrue(workspace.canGoBack)

        workspace.goBack()
        XCTAssertEqual(workspace.section, .work)
        XCTAssertTrue(workspace.canGoForward)

        workspace.goForward()
        XCTAssertEqual(workspace.section, .documents)
        XCTAssertFalse(workspace.canGoForward)

        await workspace.open(URL(fileURLWithPath: "/tmp/outbuild-missing-dir-\(UUID().uuidString)", isDirectory: true))
        XCTAssertTrue(workspace.navBackStack.isEmpty)
        XCTAssertTrue(workspace.navForwardStack.isEmpty)
    }

    func testCLIVersionBecomesOneRowPerValue() throws {
        func decode(_ json: String) -> OutBuildSystemClient.CLIVersion? {
            OutBuildSystemClient.decodeVersion(from: .init(status: 0, stdoutData: Data(json.utf8), stderrData: Data()))
        }
        let full = try XCTUnwrap(decode(#"{"api_version":"outbuild/v1","ok":true,"command":"version","result":{"arch":"arm64","build_id":"f8f0dfc","go":"go1.27.4","os":"darwin","project_format_version":1,"schema_version":"2.2.0","version":"1.1.1-rc.1.dev"}}"#))
        XCTAssertEqual(full.details.map(\.label), ["Version", "Build", "Schema", "Project Format", "Runtime", "Platform"])
        XCTAssertEqual(full.details.map(\.value), ["1.1.1-rc.1.dev", "f8f0dfc", "2.2.0", "1", "go1.27.4", "darwin/arm64"])

        let partial = try XCTUnwrap(decode(#"{"ok":true,"result":{"version":"1.0.0","build_id":""}}"#))
        XCTAssertEqual(partial.details.map(\.label), ["Version"])
        XCTAssertNil(decode("OutBuild\n\nVersion  1.0.0"))
    }
}
