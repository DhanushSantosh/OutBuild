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

        await workspace.openInteractive(URL(fileURLWithPath: secondPath, isDirectory: true))
        XCTAssertNil(workspace.error)
        XCTAssertNil(workspace.selectedProfile)
        XCTAssertFalse(workspace.canAcknowledge)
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
}
