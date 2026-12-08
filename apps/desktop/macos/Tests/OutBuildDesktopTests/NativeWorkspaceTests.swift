import Foundation
import XCTest
@testable import OutBuildDesktop

final class NativeWorkspaceTests: XCTestCase {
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
        XCTAssertFalse(workspace.canAcknowledge)
        await workspace.selectProfile(profile)
        XCTAssertNil(workspace.error)
        XCTAssertTrue(workspace.canAcknowledge)
        XCTAssertEqual(workspace.actions[id]?.status, "PENDING")
        await workspace.verify()
        let original = try XCTUnwrap(workspace.verification)
        XCTAssertTrue(original.verified)

        await workspace.acknowledge(id)
        XCTAssertNil(workspace.error)
        XCTAssertEqual(workspace.actions[id]?.status, "ACCEPTED")
        await workspace.acknowledge(id)
        await workspace.verify()
        XCTAssertEqual(workspace.verification?.events, original.events + 1)
        let created = await workspace.createTask(
            id: "native-fixture-task", title: "Review notes", summary: "Desktop contract fixture",
            branch: "dev", repository: "fixture-repo", worktree: "", resources: ["docs"],
            risk: "ROUTINE", externalRef: ""
        )
        XCTAssertTrue(created, workspace.error ?? "Task creation failed")

        let runtimeID = "native-fixture-runtime"
        let actor = try XCTUnwrap(workspace.selectedProfile?.actor)
        let registered = await workspace.saveRuntime(
            id: runtimeID, agentID: actor, kind: "WORKER", connector: "MANUAL",
            reference: "", maxConcurrent: 1, scopes: ["docs"], capabilities: []
        )
        XCTAssertTrue(registered, workspace.error ?? "Runtime registration failed")
        let missingHostConfiguration = await workspace.saveRuntime(
            id: runtimeID, agentID: nil, kind: "WORKER", connector: "LOCAL_PROCESS",
            reference: "missing-fixture-config", maxConcurrent: 2, scopes: ["docs"], capabilities: ["review"]
        )
        XCTAssertFalse(missingHostConfiguration)
        XCTAssertTrue(workspace.error?.contains("not available on this host") == true)

        let configured = await workspace.saveRuntime(
            id: runtimeID, agentID: nil, kind: "WORKER", connector: "MCP",
            reference: "", maxConcurrent: 2, scopes: ["docs"], capabilities: ["review"]
        )
        XCTAssertTrue(configured, workspace.error ?? "Runtime configuration failed")
        let client = try XCTUnwrap(workspace.client)
        let state: FullProjectState = try await client.request(["status"])
        let runtime = try XCTUnwrap(state.agent_runtimes?[runtimeID])
        XCTAssertEqual(runtime.agent_id, actor)
        XCTAssertEqual(runtime.connector, "MCP")
        XCTAssertNil(runtime.config_reference)
        XCTAssertEqual(runtime.max_concurrent, 2)
        XCTAssertEqual(runtime.capabilities, ["review"])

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
        XCTAssertNil(workspace.selectedProfile)
        XCTAssertFalse(workspace.canAcknowledge)
        XCTAssertFalse(workspace.watchActive)
        XCTAssertTrue(workspace.liveStreamEvents.isEmpty)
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
        await workspace.selectProfile(profile)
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
        let agent = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_PROFILE"])
        let approval = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_APPROVAL"])
        let resultFile = try XCTUnwrap(env["OUTBUILD_DESKTOP_TEST_SIGNING_COMMAND"])
        let workspace = Workspace()
        let command = ["approval", "approve", "--id", approval]

        await workspace.openInteractive(URL(fileURLWithPath: path, isDirectory: true))
        await workspace.selectProfile(agent)
        let client = try XCTUnwrap(workspace.client)
        let before: Verification = try await client.request(["verify"])

        workspace.promptElevated(title: "Approve fixture", summary: "", impact: "", command: command)
        let agentRequest = try XCTUnwrap(workspace.elevatedRequest)
        let approvedAsAgent = await workspace.executeElevatedDirect(agentRequest)
        XCTAssertFalse(approvedAsAgent)

        await workspace.selectProfile(human)
        let replayed = await workspace.executeElevatedDirect(agentRequest)
        XCTAssertFalse(replayed)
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
        XCTAssertNil(workspace.selectedProfile)
        let launchedAfterSwitch = await workspace.launchElevatedInTerminal(humanRequest)
        XCTAssertFalse(launchedAfterSwitch)
    }
}
