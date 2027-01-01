import Foundation

struct ProjectStatus: Decodable {
    struct Identity: Decodable {
        let actor: String
        let project_root: String
    }
    struct Integrity: Decodable {
        let connectivity: String
        let event_count: UInt64
        let verified: Bool
    }

    let acting_as: Identity
    let integrity: Integrity
    let agents: [String: Agent]
    let tasks: [String: WorkItem]
    let approvals: [String: Approval]
    let open_actions: [String: OpenAction]?
}

struct Agent: Decodable {
    let display_name: String
    let status: String
}

struct WorkItem: Decodable, Identifiable {
    let id: String
    let title: String
    let status: String
    let owner: String?
    let archived: Bool
}

struct Approval: Decodable, Identifiable {
    let id: String
    let action: String
    let tier: String
    let status: String
}

struct OpenAction: Decodable {
    let task_id: String?
    let subject: String
    let from: String
    let status: String
}

struct Attention: Decodable {
    let open_actions: [String: OpenAction]
}

struct LocalProfile: Decodable, Identifiable, Hashable {
    let name: String
    let actor: String
    let project_root: String
    var id: String { name }

    static func owner(in folder: URL, among profiles: [LocalProfile]) -> LocalProfile? {
        guard let config = OutBuildSystemClient.inspectPassiveConfig(at: folder).config,
              let owner = config.owner, let id = config.project_id, !owner.isEmpty, !id.isEmpty else { return nil }
        let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return profiles.first {
            $0.name == "\(id):\(owner)" && $0.actor == owner &&
                URL(fileURLWithPath: $0.project_root).standardizedFileURL.resolvingSymlinksInPath().path == path
        }
    }

    /// The global flags that sign `command` as this profile's actor (RFC
    /// 0051). `history` has its own `--actor` filter and is a read, so it
    /// gets none.
    func identityArguments(for command: [String]) -> [String] {
        command.first == "history" ? [] : ["--actor", actor]
    }
}

struct Profiles: Decodable {
    let profiles: [String: LocalProfile]
}

struct Verification: Decodable {
    let verified: Bool
    let events: UInt64
    let head: String
}

struct Receipt: Decodable {
    let actor: String
    let sequence: UInt64
}

struct OutBuildClient {
    var executable: URL
    var project: URL
    var profile: LocalProfile?
    /// Binds one command to an agent's identity (RFC 0051). Empty for the owner.
    var environment: [String: String] = [:]

    private struct Envelope<T: Decodable>: Decodable {
        struct CommandError: Decodable {
            let code: String
            let message: String
        }
        let api_version: String
        let ok: Bool
        let result: T?
        let error: CommandError?
        let next_cursor: String?
    }

    struct Failure: LocalizedError {
        let message: String
        let code: String?
        let exitStatus: Int32?

        init(message: String, code: String? = nil, exitStatus: Int32? = nil) {
            self.message = AppWording.adapt(message)
            self.code = code
            self.exitStatus = exitStatus
        }

        var errorDescription: String? { message }
    }

    static var installedCLI: URL {
        if let path = ProcessInfo.processInfo.environment["OUTBUILD_DESKTOP_CLI"],
           path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/outbuild")
    }

    func workspace() async throws -> (ProjectStatus, [String: OpenAction]) {
        do {
            let status: ProjectStatus = try await request(["workspace"])
            guard let actions = status.open_actions else {
                throw Failure(message: "OutBuild omitted workspace actions.")
            }
            return (status, actions)
        } catch let error as Failure where error.code == "VALIDATION"
            && error.message == "unknown command \"workspace\" for \"outbuild\"" {
            // The existing local v1 candidate predates the single-read contract.
            let status: ProjectStatus = try await request(["status"])
            let attention: Attention = try await request(["attention"])
            return (status, attention.open_actions)
        }
    }

    func request<T: Decodable & Sendable>(_ command: [String]) async throws -> T {
        try await requestPage(command).value
    }

    /// Runs a paged list command and returns one page with the cursor for
    /// the next, which is nil on the last page (R1 D14).
    func requestPage<T: Decodable & Sendable>(_ command: [String]) async throws -> (value: T, nextCursor: String?) {
        let arguments = ["--project", project.path, "--json", "--non-interactive", "--timeout", "8s"]
            + (profile?.identityArguments(for: command) ?? []) + command
        let output = try await OutBuildSystemClient.runRaw(
            executable: executable, arguments: arguments, workingDirectory: project, environment: environment, timeout: 15
        )
        return try Self.decode(output)
    }

    /// Reads the JSON envelope. The exit status and the envelope must agree.
    static func decode<T: Decodable & Sendable>(
        _ output: OutBuildSystemClient.RawOutput
    ) throws -> (value: T, nextCursor: String?) {
        let decoder = JSONDecoder()
        if output.status != 0 {
            let commandError = [output.stdoutData, output.stderrData]
                .compactMap { try? decoder.decode(Envelope<T>.self, from: $0) }
                .first { $0.api_version == "outbuild/v1" && !$0.ok }?.error
            throw Failure(
                message: commandError?.message ?? "OutBuild could not complete the request.",
                code: commandError?.code,
                exitStatus: output.status
            )
        }
        guard let envelope = try? decoder.decode(Envelope<T>.self, from: output.stdoutData),
              envelope.api_version == "outbuild/v1", envelope.ok, let value = envelope.result else {
            throw Failure(message: "OutBuild returned an unreadable response. Check the CLI version and project path, then retry.")
        }
        let cursor = envelope.next_cursor.flatMap { $0.isEmpty ? nil : $0 }
        return (value, cursor)
    }
}
