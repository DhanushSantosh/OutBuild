import Darwin
import Foundation
import XCTest
@testable import OutBuildDesktop

final class StreamTransportTests: XCTestCase {
    private func fixture(_ script: String) throws -> (URL, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appendingPathComponent("outbuild")
        try ("#!/bin/sh\n" + script + "\n").write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return (directory, binary)
    }

    func testDrainsFinalOutputAndSurfacesExitFailure() async throws {
        let (project, cli) = try fixture("""
        printf '%s\\n' 'starting'
        printf '%s' 'authority unavailable' >&2
        exit 8
        """)
        var lines: [String] = []
        do {
            for try await line in OutBuildStreamClient.streamLines(executable: cli, project: project, profile: nil, command: ["watch"]) {
                lines.append(line)
            }
            XCTFail("A failed process should report its exit status")
        } catch let failure as OutBuildClient.Failure {
            XCTAssertEqual(failure.exitStatus, 8)
            XCTAssertEqual(failure.message, "authority unavailable")
        }
        XCTAssertEqual(lines, ["starting", "authority unavailable"])
    }

    func testCancellationStopsChildProcess() async throws {
        let (project, cli) = try fixture("""
        printf '%s\\n' "$$"
        exec /bin/sleep 20
        """)
        let started = expectation(description: "child output received")
        let child = Task {
            for try await line in OutBuildStreamClient.streamLines(executable: cli, project: project, profile: nil, command: ["watch"]) {
                try line.write(to: project.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
                started.fulfill()
            }
        }
        defer { child.cancel() }
        await fulfillment(of: [started], timeout: 3)
        let pid = try XCTUnwrap(Int32(String(contentsOf: project.appendingPathComponent("pid"), encoding: .utf8)))
        child.cancel()
        _ = try? await child.value
        for _ in 0..<40 {
            if kill(pid, 0) == -1 && errno == ESRCH { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("The cancelled stream child is still running")
    }

    @MainActor
    func testManagedProcessReplacementRetainsFinalOutputAndExitStatus() async throws {
        let (oldProject, original) = try fixture("printf 'old log\\n'; exec /bin/sleep 20")
        let (newProject, replacement) = try fixture("printf 'final log' >&2; exit 9")
        let controller = ManagedProcessController()
        defer { controller.stopAll() }
        controller.start(id: "fixture", title: "Original", project: oldProject,
                         profile: nil, command: ["watch"], executable: original)

        for _ in 0..<40 {
            if controller.processes.first?.logs.contains("old log") == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(controller.processes.first?.running, true)
        controller.start(id: "fixture", title: "Replacement", project: newProject,
                         profile: nil, command: ["watch"], executable: replacement)

        for _ in 0..<40 {
            if controller.processes.first?.running == false { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let entry = try XCTUnwrap(controller.processes.first)
        XCTAssertEqual(entry.title, "Replacement")
        XCTAssertFalse(entry.running)
        XCTAssertEqual(entry.exitCode, 9)
        XCTAssertEqual(entry.logs.last, "final log")
        XCTAssertFalse(entry.logs.contains("old log"))
    }
}
