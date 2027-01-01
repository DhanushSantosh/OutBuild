import Foundation
import XCTest
@testable import OutBuildDesktop

/// RFC 0054 step 2: controls that used to need the terminal.
@MainActor
final class OwnerControlsTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("controls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Updates

    /// `update --json` without `--check` installs at once, and `--yes` also
    /// upgrades every project, so neither may ever be sent.
    func testAnUpdateIsCheckedThenInstalledExactlyAsShown() async throws {
        let cli = try standIn("""
        case "$*" in
          *'update --check'*) ok '{"current":"1.1.0","latest":"v1.2.0","channel":"preview","update_available":true}' ;;
          *) ok '{"installed":true}' ;;
        esac
        """)
        let update = CLIUpdate(executable: cli)
        await update.install()
        XCTAssertEqual(try calls(), [], "Nothing installs before a check")
        await update.check(channel: "preview")
        let release = CLIRelease(current: "1.1.0", latest: "v1.2.0", channel: "preview", update_available: true)
        XCTAssertEqual(update.phase, .available(release))
        await update.install()
        XCTAssertEqual(update.phase, .installed(release))
        XCTAssertEqual(try calls(), [
            "--json --non-interactive update --check --channel preview",
            "--json --non-interactive update --version v1.2.0 --skip-project-upgrade",
        ])
    }

    func testUpdateFailuresAndCurrentReleases() async throws {
        let current = CLIUpdate(executable: try standIn(
            #"ok '{"current":"1.2.0","latest":"v1.2.0","channel":"stable","update_available":false}'"#
        ))
        await current.check(channel: "stable")
        await current.install()
        guard case .current = current.phase else { return XCTFail("\(current.phase)") }
        XCTAssertEqual(try calls().count, 1)

        let old = CLIUpdate(executable: try standIn("fail 'unknown flag: --check'"))
        await old.check(channel: "stable")
        guard case .failed(let message) = old.phase else { return XCTFail("\(old.phase)") }
        XCTAssertTrue(message.contains("too old"))
    }

    // MARK: Project upgrades

    func testOnlyListedProjectsAreUpgradedAndOneFailureDoesNotStopTheRest() async throws {
        let names = ["a-current", "b-pending", "c-broken", "d-unfinished", "e-removed"]
        for name in names.dropLast() {
            let config = folder.appendingPathComponent("\(name)/.outbuild")
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
            try #"{"project_id":"p"}"#.write(to: config.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        }
        let profiles = names.map { #""\#($0)":{"name":"\#($0)","project_root":"\#(folder.path)/\#($0)","project_id":"\#($0)","actor":"owner"}"# }
        let cli = try standIn("""
        plan() { ok "{\\"projects\\":[\(Self.plan("$1", interrupted: "$2").replacingOccurrences(of: "\"", with: "\\\""))]}"; }
        case "$*" in
          *'profile list') ok '{"active":"","profiles":{\(profiles.joined(separator: ","))}}' ;;
          *a-current*plan) plan null false ;;
          *d-unfinished*plan) plan '[]' true ;;
          *plan) plan '[\(Self.change)]' false ;;
          *c-broken*--plan*) fail 'no backup' ;;
          *) ok '{}' ;;
        esac
        """)
        let upgrades = ProjectUpgrades(executable: cli)
        await upgrades.load()
        XCTAssertNil(upgrades.problem)
        XCTAssertEqual(upgrades.rows.map(\.project.lastPathComponent), Array(names.dropLast()))
        XCTAssertEqual(upgrades.pendingCount, 3)
        XCTAssertFalse(try calls().contains { $0.contains("--plan") || $0.contains("--all-known") })
        try FileManager.default.removeItem(at: folder.appendingPathComponent("calls"))

        await upgrades.upgrade()
        XCTAssertEqual(upgrades.rows.map(\.state), [.current, .upgraded, .failed("no backup"), .upgraded])
        XCTAssertEqual(try calls(), ["b-pending", "c-broken", "d-unfinished"].map {
            "--project \(folder.path)/\($0) --json --non-interactive project upgrade --plan d1"
        })
    }

    /// Approval covers the plan that was on screen, not whatever is pending
    /// when the upgrade starts.
    func testAPlanThatChangedNeedsAFreshApproval() async throws {
        let project = folder.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".outbuild"), withIntermediateDirectories: true)
        try #"{"project_id":"p"}"#.write(to: project.appendingPathComponent(".outbuild/config.json"), atomically: true, encoding: .utf8)
        // Like the CLI, this applies only the digest that is pending now.
        let cli = try standIn("""
        now=$(cat '\(folder.path)/digest')
        case "$*" in
          *'profile list') ok '{"active":"","profiles":{"p":{"name":"p","project_root":"\(project.path)","project_id":"p","actor":"owner"}}}' ;;
          *plan) ok "$(cat '\(folder.path)/plan')" ;;
          *"--plan $now") ok '{}' ;;
          *) fail 'plan changed' UPGRADE_PLAN_CHANGED ;;
        esac
        """)
        func setPlan(_ digest: String, _ actions: String) throws {
            try digest.write(to: folder.appendingPathComponent("digest"), atomically: true, encoding: .utf8)
            try "{\"projects\":[\(Self.plan(actions, interrupted: "false", digest: digest))]}"
                .write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        }
        let upgrades = ProjectUpgrades(executable: cli)
        try setPlan("d1", "[\(Self.change)]")
        await upgrades.load()
        try setPlan("d2", "[\(Self.change),\(Self.change)]")
        await upgrades.upgrade()
        guard case .pending(let plan, changed: true) = upgrades.rows.first?.state else { return XCTFail("\(upgrades.rows)") }
        XCTAssertEqual(plan.digest, "d2")
        XCTAssertEqual(plan.changes.count, 2)
        XCTAssertEqual(try calls().filter { $0.contains("--plan") }.count, 1, "The new plan waits for the person")

        await upgrades.upgrade()
        XCTAssertEqual(upgrades.rows.map(\.state), [.upgraded])

        // Someone else finished it meanwhile.
        try setPlan("d3", "[\(Self.change)]")
        await upgrades.load()
        try setPlan("d4", "null")
        await upgrades.upgrade()
        XCTAssertEqual(upgrades.rows.map(\.state), [.current])
    }

    private static let change = #"{"component":"personal_authority_schema","from":"2","to":"3","operation":"migrate tables","automatic":false}"#

    private static func plan(_ actions: String, interrupted: String, digest: String = "d1") -> String {
        #"{"project_root":"x","project_id":"p","target_build_id":"b","actions":\#(actions),"requires_confirmation":true,"interrupted":\#(interrupted),"digest":"\#(digest)"}"#
    }

    // MARK: Skills

    func testSkillsReportWhetherTheProjectIsCurrent() async throws {
        func current(_ reply: String) async throws -> Bool {
            try await OutBuildClient(executable: standIn(reply), project: folder).skillsAreCurrent()
        }
        let installed = try await current(#"ok '{"changes":[],"checked":true}'"#)
        XCTAssertTrue(installed)
        let outdated = try await current("fail 'missing' VALIDATION")
        XCTAssertFalse(outdated)
        do {
            _ = try await current("fail 'broken' INTERNAL")
            XCTFail("Another failure says nothing about the skills")
        } catch {}
    }

    func testSkillTextOmitsItsMetadata() {
        XCTAssertEqual(AgentSkill.instructions(in: "---\nname: x\n---\n\n# Title\n\n---\nEnd"), "# Title\n\n---\nEnd")
        XCTAssertEqual(AgentSkill.instructions(in: "# Title"), "# Title")
        XCTAssertEqual(AgentSkill(name: "outbuild-task-handoff", version: "1", description: "").title, "Task handoff")
    }

    func testSkillTablesAndWrappedListItemsAreRead() {
        let source = "- one\n  more\n- two\n\n| CLI | MCP |\n| --- | :-: |\n| `a \\| b` | c |\n\ntext\n| not a table"
        XCTAssertEqual(MarkdownDocumentView(markdown: source).parseBlocks(source), [
            .bullet("one more"), .bullet("two"), .table([["CLI", "MCP"], ["`a | b`", "c"]]),
            .paragraph("text"), .paragraph("| not a table"),
        ])
    }

    func testListsKeepTheirLevelsAndQuotesStayTogether() {
        let source = "1. one\n   - inner\n     more\n      - deeper\n2) two\n\n- [x] done\n- [ ] open\n> first\n> second\n>\n> third"
        XCTAssertEqual(MarkdownDocumentView(markdown: source).parseBlocks(source), [
            .numbered(prefix: "1.", text: "one"), .bullet("inner more", indent: 1), .bullet("deeper", indent: 2),
            .numbered(prefix: "2.", text: "two"), .task("done", done: true), .task("open", done: false), .quote("first second\nthird"),
        ])
    }

    // MARK: Tasks and invitations

    func testTakeAndReleaseFollowTheTasksState() throws {
        func task(_ status: String, _ extra: String = "") throws -> DetailedTask {
            try JSONDecoder().decode(DetailedTask.self, from: Data(#"{"id":"t","title":"t","status":"\#(status)"\#(extra)}"#.utf8))
        }
        let past = #","owner":"a","lease_until":"2020-01-01T00:00:00Z""#
        let future = #","owner":"a","lease_until":"2020-01-01T00:00:00Z","stale_until":"2099-01-01T00:00:00Z""#
        XCTAssertTrue(try task("OPEN").canTake())
        XCTAssertTrue(try task("OFFERED").canTake())
        XCTAssertTrue(try task("IN_PROGRESS", past).canTake())
        XCTAssertFalse(try task("IN_PROGRESS", future).canTake())
        XCTAssertFalse(try task("REVIEW", past).canTake())
        XCTAssertFalse(try task("OPEN", #","archived":true"#).canTake())
        XCTAssertFalse(try task("OPEN").canRelease)
        XCTAssertTrue(try task("REVIEW").canRelease)
        XCTAssertFalse(try task("COMPLETED").canRelease)
    }

    func testOnlyUnusedInvitationsInDateAreOpen() throws {
        func grant(_ status: String, _ expiry: String) throws -> AgentGrant {
            try JSONDecoder().decode(AgentGrant.self, from: Data(#"{"agent_id":"codex","role":"REVIEWER","expires_at":"\#(expiry)","status":"\#(status)"}"#.utf8))
        }
        XCTAssertTrue(try grant("ISSUED", "2099-01-01T00:00:00Z").isUsable())
        XCTAssertFalse(try grant("ISSUED", "2020-01-01T00:00:00Z").isUsable())
        XCTAssertFalse(try grant("USED", "2099-01-01T00:00:00Z").isUsable())
        XCTAssertFalse(try grant("REVOKED", "2099-01-01T00:00:00Z").isUsable())
    }

    // MARK: Helpers

    /// A stand-in CLI that records its arguments and never touches OutBuild.
    private func standIn(_ steps: String) throws -> URL {
        let script = """
        #!/bin/sh
        printf '%s\\n' "$*" >> '\(folder.path)/calls'
        ok() { printf '{"api_version":"outbuild/v1","ok":true,"result":%s}\\n' "$1"; exit 0; }
        fail() { printf '{"api_version":"outbuild/v1","ok":false,"error":{"code":"%s","message":"%s"}}\\n' "${2:-ERROR}" "$1" >&2; exit 1; }
        \(steps)
        """
        let binary = folder.appendingPathComponent("outbuild")
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return binary
    }

    private func calls() throws -> [String] {
        let url = folder.appendingPathComponent("calls")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }
}
