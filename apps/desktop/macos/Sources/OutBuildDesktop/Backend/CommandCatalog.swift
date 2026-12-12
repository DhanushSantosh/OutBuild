import Foundation

struct CatalogCommand: Decodable, Identifiable, Hashable, Sendable {
    struct Flag: Decodable, Identifiable, Hashable, Sendable {
        let name: String
        let shorthand: String?
        let usage: String
        let type: String
        var id: String { name }
    }

    let path: String
    let use: String
    let summary: String
    let flags: [Flag]
    let runnable: Bool
    let requires_project: Bool
    let requires_terminal: Bool
    let local_actor_flag: Bool
    let required_flags: [String]?

    var id: String { path }
    var words: [String] { path.split(separator: " ").dropFirst().map(String.init) }
    var label: String { words.isEmpty ? "OutBuild" : words.joined(separator: " ") }

    func matchesSearch(_ terms: [String]) -> Bool {
        terms.allSatisfy { term in
            path.localizedCaseInsensitiveContains(term)
                || summary.localizedCaseInsensitiveContains(term)
                || flags.contains { "--\($0.name)".localizedCaseInsensitiveContains(term) }
        }
    }

    func arguments(from input: String, useWorkspaceIdentity: Bool) throws -> [String] {
        let arguments = try CLIArguments.parse(input)
        if useWorkspaceIdentity {
            let contextFlags = local_actor_flag ? ["--project", "--profile"] : ["--project", "--profile", "--actor"]
            for argument in arguments.prefix(while: { $0 != "--" }) {
                let name = argument.prefix(while: { $0 != "=" })
                if contextFlags.contains(String(name)) {
                    throw OutBuildClient.Failure(message: "Choose the folder and signing profile above, or use Terminal for identity overrides.")
                }
            }
        }
        return words + arguments
    }
}

enum CLIArguments {
    /// Split CLI arguments without running a shell or interpreting substitutions.
    static func parse(_ input: String) throws -> [String] {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var escaped = false
        var started = false

        for character in input {
            if character == "\0" {
                throw OutBuildClient.Failure(message: "Arguments cannot contain a null character.")
            }
            if escaped {
                word.append(character)
                escaped = false
            } else if character == "\\" && quote != "'" {
                escaped = true
                started = true
            } else if let active = quote {
                if character == active { quote = nil } else { word.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                started = true
            } else if character.isWhitespace {
                if started { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(character)
                started = true
            }
        }
        guard !escaped, quote == nil else {
            throw OutBuildClient.Failure(message: "Finish the quoted or escaped argument.")
        }
        if started { words.append(word) }
        return words
    }
}

extension OutBuildSystemClient {
    private struct CatalogEnvelope: Decodable {
        let api_version: String
        let ok: Bool
        let result: [CatalogCommand]?
    }

    static func commandCatalog(executable: URL = OutBuildClient.installedCLI) async throws -> [CatalogCommand] {
        let raw = try await runRaw(executable: executable, arguments: ["--json", "command-catalog"], timeout: 10)
        guard raw.status == 0,
              let envelope = try? JSONDecoder().decode(CatalogEnvelope.self, from: Data(raw.stdout.utf8)),
              envelope.api_version == "outbuild/v1", envelope.ok, let entries = envelope.result else {
            throw OutBuildClient.Failure(
                message: "Install the matching OutBuild CLI to load its command catalog.",
                exitStatus: raw.status
            )
        }
        return entries
    }

    static func contextArguments(project: URL?, profile: LocalProfile?, localActorFlag: Bool = false) -> [String] {
        (project.map { ["--project", $0.path] } ?? []) + (localActorFlag ? [] : (profile.map { ["--actor", $0.actor] } ?? []))
    }

    static func runCatalogCommand(
        _ command: CatalogCommand, input: String, project: URL?, profile: LocalProfile?,
        executable: URL = OutBuildClient.installedCLI
    ) async throws -> RawOutput {
        guard command.runnable, !command.requires_terminal else {
            throw OutBuildClient.Failure(message: "Run this command in Terminal.")
        }
        if command.requires_project && (project == nil || profile == nil) {
            throw OutBuildClient.Failure(message: "Choose a project folder and signing profile.")
        }
        if command.path == "outbuild init" && project == nil {
            throw OutBuildClient.Failure(message: "Choose a folder to initialize.")
        }
        if let profile, project?.standardizedFileURL.resolvingSymlinksInPath().path !=
            URL(fileURLWithPath: profile.project_root).standardizedFileURL.resolvingSymlinksInPath().path {
            throw OutBuildClient.Failure(message: "The signing profile belongs to another project folder.")
        }
        let argv = try command.arguments(from: input, useWorkspaceIdentity: true)
        return try await runRaw(
            executable: executable,
            arguments: ["--no-color", "--non-interactive"] + contextArguments(project: project, profile: profile, localActorFlag: command.local_actor_flag) + argv,
            workingDirectory: project,
            timeout: 60
        )
    }
}
