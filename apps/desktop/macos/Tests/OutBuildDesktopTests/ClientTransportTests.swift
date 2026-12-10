import Foundation
import XCTest
@testable import OutBuildDesktop

final class ClientTransportTests: XCTestCase {
    func testSeparatesWarningsFromResultsAndPreservesFailureCodes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appendingPathComponent("outbuild")
        let script = """
        #!/bin/sh
        case "$*" in
          *status)
            printf '%s\\n' 'warning from daemon' >&2
            printf '%s\\n' '{"api_version":"outbuild/v1","ok":true,"result":"ready"}'
            ;;
          *verify)
            printf '%s\\n' '{"api_version":"outbuild/v1","ok":false,"error":{"code":"INTEGRITY","message":"Could not verify"}}' >&2
            exit 5
            ;;
        esac
        """
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let client = OutBuildClient(executable: binary, project: directory)

        let result: String = try await client.request(["status"])
        XCTAssertEqual(result, "ready")
        try await withThrowingTaskGroup(of: String.self) { requests in
            for _ in 0..<12 {
                requests.addTask { try await client.request(["status"]) }
            }
            for try await completed in requests {
                XCTAssertEqual(completed, "ready")
            }
        }
        do {
            let _: String = try await client.request(["verify"])
            XCTFail("Verification should fail")
        } catch let error as OutBuildClient.Failure {
            XCTAssertEqual(error.code, "INTEGRITY")
            XCTAssertEqual(error.exitStatus, 5)
            XCTAssertEqual(error.localizedDescription, "Could not verify")
        }
    }

    @MainActor
    func testTerminalCommandUsesAbsoluteCLIAndPreservesArguments() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OutBuild Review's " + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("outbuild")
        try "#!/bin/sh\nprintf '%s\\n' \"$PWD\" \"$@\"\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let profile = LocalProfile(name: "fixture:reviewer", actor: "reviewer", project_root: directory.path)
        let reason = "It's ready $test"
        let command = ManagedProcessController.shellCommandString(
            project: directory, profile: profile, command: ["approval", "grant", "--reason", reason],
            executable: executable
        )
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-fc", command]
        process.environment = ["PATH": "/usr/bin:/bin"]
        let stdout = Pipe()
        process.standardOutput = stdout
        try process.run()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init), [
            directory.path, "--project", directory.path, "--profile", profile.name, "approval", "grant", "--reason", reason
        ])
    }
}
