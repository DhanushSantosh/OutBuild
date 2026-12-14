import Foundation
import XCTest
@testable import OutBuildDesktop

final class CommandCatalogTests: XCTestCase {
    func testArgumentParsingPreservesValuesWithoutEvaluatingShellSyntax() throws {
        let input = #"--resource docs --resource 'App folder' --title "It's ready" --body '$(exit 9)' --tag x\ y "" -- -name"#
        XCTAssertEqual(try CLIArguments.parse(input),
                       ["--resource", "docs", "--resource", "App folder", "--title", "It's ready",
                        "--body", "$(exit 9)", "--tag", "x y", "", "--", "-name"])
        XCTAssertThrowsError(try CLIArguments.parse("'incomplete"))
        XCTAssertThrowsError(try CLIArguments.parse("unfinished\\"))
    }

    func testRealCatalogUsesTheSameProjectAndSigningProfileAsTheCLI() async throws {
        guard let binary = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_CLI"] else {
            throw XCTSkip("Set OUTBUILD_DESKTOP_CLI to a matching build for catalog acceptance")
        }
        let executable = URL(fileURLWithPath: binary)
        let catalog = try await OutBuildSystemClient.commandCatalog(executable: executable)
        let history = try XCTUnwrap(catalog.first { $0.path == "outbuild history" })
        XCTAssertEqual(try history.arguments(from: "--actor reviewer", useWorkspaceIdentity: true),
                       ["history", "--actor", "reviewer"])
        let task = try XCTUnwrap(catalog.first { $0.path == "outbuild task create" })
        XCTAssertTrue(task.matchesSearch(["OUTBUILD", "create", "--resource"]))
        XCTAssertFalse(task.matchesSearch(["task", "--body-file"]))
        XCTAssertThrowsError(try task.arguments(from: "--profile=other", useWorkspaceIdentity: true))
        let version = try XCTUnwrap(catalog.first { $0.path == "outbuild version" })
        let output = try await OutBuildSystemClient.runCatalogCommand(
            version, input: "--json", project: nil, profile: nil, executable: executable
        )
        XCTAssertEqual(output.status, 0)
        XCTAssertTrue(output.stdout.contains("outbuild/v1"))

        let env = ProcessInfo.processInfo.environment
        guard let path = env["OUTBUILD_DESKTOP_TEST_PROJECT"], let name = env["OUTBUILD_DESKTOP_TEST_PROFILE"] else {
            return
        }
        let project = URL(fileURLWithPath: path)
        let profiles: Profiles = try await OutBuildClient(executable: executable, project: project).request(["profile", "list"])
        let profile = try XCTUnwrap(profiles.profiles[name])
        let agent = try XCTUnwrap(profiles.profiles.values.first { $0.actor == "codex-fixture" })
        XCTAssertNil(LocalProfile.owner(in: project, among: [agent]))
        XCTAssertEqual(LocalProfile.owner(in: project, among: [agent, profile]), profile)
        do {
            _ = try await OutBuildSystemClient.runCatalogCommand(
                task, input: "--id refused --title refused --branch dev --resource docs",
                project: project, profile: agent, executable: executable
            )
            XCTFail("The command runner accepted an agent profile")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("owner"))
        }
        let taskOutput = try await OutBuildSystemClient.runCatalogCommand(
            task, input: #"--json --id catalog-fixture --title 'Catalog task' --branch dev --resource docs"#,
            project: project, profile: profile, executable: executable
        )
        XCTAssertEqual(taskOutput.status, 0, taskOutput.stderr)
        let cli = OutBuildClient(executable: executable, project: project, profile: profile)
        let state: ProjectStatus = try await cli.request(["status"])
        XCTAssertEqual(state.acting_as.actor, profile.actor)
        XCTAssertEqual(state.tasks["catalog-fixture"]?.title, "Catalog task")
    }
}
