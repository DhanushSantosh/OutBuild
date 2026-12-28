import Foundation
import XCTest
@testable import OutBuildDesktop

/// RFC 0054 step 3: the app never opens Terminal and never shows CLI commands.
final class NoTerminalTests: XCTestCase {
    private static let app = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func sources() throws -> [(name: String, text: String)] {
        let root = Self.app.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 20)
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    func testTheAppCannotOpenTerminal() throws {
        var files = try sources()
        files.append(("build-preview.sh", try String(
            contentsOf: Self.app.appendingPathComponent("build-preview.sh"), encoding: .utf8)))
        let launchers = ["osascript", "AppleScript", "NSAppleEvent", "com.apple.Terminal", "Terminal.app",
                         "application \"Terminal\"", "/bin/sh", "/bin/zsh", "/bin/bash", ".command\""]
        for (name, text) in files {
            for launcher in launchers where name != "build-preview.sh" || launcher.contains("pple") {
                XCTAssertFalse(text.contains(launcher), "\(name) contains \(launcher)")
            }
        }
    }

    func testNoCommandTextInTheInterface() throws {
        let command = try NSRegularExpression(pattern: #""[^"]*\b(?:outbuild|ob) (?:-|[a-z])[^"]*""#)
        for (name, text) in try sources() where name != "AppWording.swift" {
            for line in text.split(separator: "\n") {
                let line = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("//") { continue }
                XCTAssertNil(command.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), "\(name): \(line)")
            }
        }
    }

    /// Each CLI message, and a piece of it that must still be in the Go source.
    /// If the CLI's wording changes, this fails instead of the app quietly
    /// showing a command again.
    func testCLIAdviceNamesTheAppsControls() throws {
        let cases: [(source: String, fragment: String, message: String, expected: String)] = [
            ("internal/protocol/transitions.go", "register it with `outbuild provider add %s`",
             "provider is not registered: provider \"gemini\"; register it with `outbuild provider add gemini` (known providers: codex)",
             "provider is not registered: provider \"gemini\"; register it under Providers (known providers: codex)"),
            ("internal/protocol/transitions.go", "reactivate it with `outbuild provider add %s`",
             "provider \"gemini\" is retired; reactivate it with `outbuild provider add gemini` before registering \"gemini-1\"",
             "provider \"gemini\" is retired; reactivate it under Providers before registering \"gemini-1\""),
            ("internal/protocol/transitions.go", "revoke it first with `outbuild agent grant --revoke --id %s`",
             "\"codex-2\" already has an unused grant until 2026-12-27T00:00:00Z; revoke it first with `outbuild agent grant --revoke --id codex-2`",
             "\"codex-2\" already has an unused grant until 2026-12-27T00:00:00Z; withdraw it under Agents first"),
            ("internal/protocol/transitions.go", "the owner withdraws it with `outbuild agent grant --revoke --id %s`",
             "or the owner withdraws it with `outbuild agent grant --revoke --id codex-2`",
             "or the owner withdraws it under Agents"),
            ("internal/protocol/transitions.go", "activate orchestrators with `outbuild agent activate`",
             "a grant can't confer the ORCHESTRATOR role; activate orchestrators with `outbuild agent activate`",
             "a grant can't confer the ORCHESTRATOR role; activate orchestrators under Agents"),
            ("internal/protocol/transitions.go", "request one with outbuild approval request --action %s, then",
             "no approved, unexpired approval has action \"task.takeover:t\"; request one with outbuild approval request --action task.takeover:t, then have an owner approve it",
             "no approved, unexpired approval has action \"task.takeover:t\"; request one for that action under Approvals, then have an owner approve it"),
            ("internal/protocol/transitions.go", "request a fresh approval with a new ID: outbuild approval request --id <new-id> --action %s, then",
             "takeover approval has expired; request a fresh approval with a new ID: outbuild approval request --id <new-id> --action task.takeover:t, then have an owner approve it",
             "takeover approval has expired; request a new one for task.takeover:t under Approvals, then have an owner approve it"),
            ("internal/protocol/transitions.go", "; the limit applies however the body is supplied, including --body-file. Put longer content in a document (outbuild document create --body-file <path>) and reference",
             "message body exceeds 1200 characters (got 1300); the limit applies however the body is supplied, including --body-file. Put longer content in a document (outbuild document create --body-file <path>) and reference its ID in the message",
             "message body exceeds 1200 characters (got 1300). Put longer content in a document and reference its ID in the message"),
            ("internal/app/user_upgrade.go", "run `outbuild project upgrade`\"",
             "this project has confirmation-required migrations; run `outbuild project upgrade`",
             "this project has confirmation-required migrations; choose Upgrade Projects… in Settings → Integrations"),
            ("internal/app/cmd_core.go", "Run `outbuild project upgrade`; it plans",
             "Run `outbuild project upgrade`; it plans, backs up, resumes, and verifies the project in one operation.",
             "Choose Upgrade Projects… in Settings → Integrations; it plans, backs up, resumes, and verifies the project in one operation."),
            ("internal/app/cmd_core.go", "Run `outbuild project upgrade plan` and repair",
             "Run `outbuild project upgrade plan` and repair the reported compatibility problem.",
             "Choose Upgrade Projects… in Settings → Integrations and repair the reported compatibility problem."),
            ("internal/projectlifecycle/lifecycle.go", "run `outbuild project upgrade plan` again",
             "the project's upgrade plan changed after it was reviewed; run `outbuild project upgrade plan` again",
             "the project's upgrade plan changed after it was reviewed; choose Upgrade Projects… in Settings → Integrations"),
            ("internal/doctor/doctor.go", "Run `outbuild agent elevate-key` -- without it",
             "Run `outbuild agent elevate-key` -- without it, sensitive actions need no passphrase.",
             "Set up your elevated key under Agents -- without it, sensitive actions need no passphrase."),
            ("internal/service/service.go", "run `outbuild agent elevate-key` first",
             "owner has no registered elevated key -- run `outbuild agent elevate-key` first",
             "owner has no registered elevated key -- set up your elevated key under Agents first"),
            ("internal/app/cmd_skill.go", "run `outbuild skill install`",
             "OutBuild skills are missing or out of date: a; run `outbuild skill install`",
             "OutBuild skills are missing or out of date: a; install them under Skills")
        ]
        let repository = Self.app.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for item in cases {
            let source = try String(contentsOf: repository.appendingPathComponent(item.source), encoding: .utf8)
            XCTAssertTrue(source.contains(item.fragment), "\(item.source) no longer says: \(item.fragment)")
            XCTAssertEqual(OutBuildClient.Failure(message: item.message).message, item.expected)
        }
        for untouched in ["unknown flag: --check", "unknown command \"workspace\" for \"outbuild\"", "The authority is offline."] {
            XCTAssertEqual(AppWording.adapt(untouched), untouched)
        }
    }
}
