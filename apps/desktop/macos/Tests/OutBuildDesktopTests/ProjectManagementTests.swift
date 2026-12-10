import Foundation
import XCTest
@testable import OutBuildDesktop

final class ProjectManagementTests: XCTestCase {
    func testRelocateAndRemoveProjectClientDecodesCLIRoutes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ob-proj-mgmt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stub = dir.appendingPathComponent("outbuild-stub")
        let script = """
        #!/bin/sh
        if [ "$2" = "profile" ] && [ "$3" = "relocate" ]; then
          printf '{"api_version":"outbuild/v1","ok":true,"command":"profile.relocate","result":{"project_id":"%s","project_root":"%s","profiles_updated":["%s:owner"]}}\\n' "$5" "$7" "$5"
          exit 0
        fi
        if [ "$2" = "profile" ] && [ "$3" = "remove-project" ]; then
          printf '{"api_version":"outbuild/v1","ok":true,"command":"profile.remove-project","result":{"project_id":"%s","profiles_removed":["%s:owner"],"keyring_removed":["owner"],"warnings":[]}}\\n' "$5" "$5"
          exit 0
        fi
        printf '{"api_version":"outbuild/v1","ok":false,"error":{"code":"VALIDATION","message":"unexpected args"}}\\n'
        exit 2
        """
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let relocated = try await OutBuildSystemClient.relocateProject(
            projectID: "ob-demo",
            to: dir,
            executable: stub
        )
        XCTAssertEqual(relocated.project_id, "ob-demo")
        XCTAssertEqual(relocated.project_root, dir.path)
        XCTAssertEqual(relocated.profiles_updated, ["ob-demo:owner"])

        let removed = try await OutBuildSystemClient.removeProjectRegistration(
            projectID: "ob-demo",
            executable: stub
        )
        XCTAssertEqual(removed.project_id, "ob-demo")
        XCTAssertEqual(removed.profiles_removed, ["ob-demo:owner"])
        XCTAssertEqual(removed.keyring_removed, ["owner"])
    }
}
