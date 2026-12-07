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

        await workspace.open(URL(fileURLWithPath: path, isDirectory: true))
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

        await workspace.open(URL(fileURLWithPath: secondPath, isDirectory: true))
        XCTAssertNil(workspace.error)
        XCTAssertNil(workspace.selectedProfile)
        XCTAssertFalse(workspace.canAcknowledge)
    }
}
