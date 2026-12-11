import Foundation
import XCTest
@testable import OutBuildDesktop

/// Codex review of fca9945: the desktop app must name a reviewer when it
/// sends a task for review, and must read every inbox page.
final class PagingAndReviewTests: XCTestCase {
    private func fakeCLI(_ body: String) throws -> (OutBuildClient, URL, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let log = directory.appendingPathComponent("calls.log")
        let binary = directory.appendingPathComponent("outbuild")
        let script = "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '\(log.path)'\n" + body
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return (OutBuildClient(executable: binary, project: directory), directory, log)
    }

    private func message(_ id: String) -> String {
        "\"" + id + "\":{\"id\":\"" + id + "\",\"kind\":\"FYI\",\"from\":\"codex\",\"subject\":\"s\",\"status\":\"OPEN\"}"
    }

    func testReviewNamesTheReviewer() async throws {
        let (client, directory, log) = try fakeCLI(#"printf '%s\n' '{"api_version":"outbuild/v1","ok":true,"result":{}}'"#)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await client.reviewTask(id: "t1", reviewer: "owner", summary: "Ready")
        let calls = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(calls.contains("task review --id t1 --reviewer owner --summary Ready"), calls)
    }

    func testInboxFollowsEveryPage() async throws {
        let page1 = #"{"api_version":"outbuild/v1","ok":true,"result":{\#(message("m1")),\#(message("m2"))},"next_cursor":"c2"}"#
        let page2 = #"{"api_version":"outbuild/v1","ok":true,"result":{\#(message("m3"))},"next_cursor":"c3"}"#
        let page3 = #"{"api_version":"outbuild/v1","ok":true,"result":{\#(message("m4"))}}"#
        let (client, directory, log) = try fakeCLI("""
        case "$*" in
          *"--cursor c2"*) printf '%s\\n' '\(page2)' ;;
          *"--cursor c3"*) printf '%s\\n' '\(page3)' ;;
          *) printf '%s\\n' '\(page1)' ;;
        esac
        """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = await client.fetchInbox(pageSize: 2)
        XCTAssertTrue(inbox.complete)
        XCTAssertEqual(Set(inbox.messages.keys), ["m1", "m2", "m3", "m4"])
        let calls = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(calls.count, 3)
    }

    func testInboxReportsAFailedPageAsIncomplete() async throws {
        let page1 = #"{"api_version":"outbuild/v1","ok":true,"result":{\#(message("m1"))},"next_cursor":"c2"}"#
        let (client, directory, _) = try fakeCLI("""
        case "$*" in
          *"--cursor c2"*) printf '%s\\n' '{"api_version":"outbuild/v1","ok":false,"error":{"code":"OFFLINE","message":"down"}}' >&2; exit 1 ;;
          *) printf '%s\\n' '\(page1)' ;;
        esac
        """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = await client.fetchInbox(pageSize: 1)
        XCTAssertFalse(inbox.complete)
        XCTAssertEqual(Set(inbox.messages.keys), ["m1"])
    }

    func testInboxStopsOnARepeatedCursor() async throws {
        let page = #"{"api_version":"outbuild/v1","ok":true,"result":{\#(message("m1"))},"next_cursor":"loop"}"#
        let (client, directory, log) = try fakeCLI("printf '%s\\n' '\(page)'")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = await client.fetchInbox(pageSize: 1)
        XCTAssertFalse(inbox.complete)
        let calls = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(calls.count, 2)
    }
}
