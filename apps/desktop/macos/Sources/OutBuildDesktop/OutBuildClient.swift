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

    private struct Envelope<T: Decodable>: Decodable {
        struct CommandError: Decodable {
            let code: String
            let message: String
        }
        let api_version: String
        let ok: Bool
        let result: T?
        let error: CommandError?
    }

    struct Failure: LocalizedError {
        let message: String
        var code: String? = nil
        var exitStatus: Int32? = nil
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
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw Failure(message: "OutBuild CLI is missing at \(executable.path). Install a compatible CLI and reopen the project.")
        }
        let arguments = ["--project", project.path, "--json", "--non-interactive", "--timeout", "8s"]
            + (profile.map { ["--profile", $0.name] } ?? []) + command
        let executable = self.executable
        let project = self.project

        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let output = Pipe()
            let errors = Pipe()
            process.executableURL = executable
            process.currentDirectoryURL = project
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timer)
            defer { timer.cancel() }

            // Drain both streams so a warning on stderr cannot block or corrupt a JSON response.
            async let outputData = output.fileHandleForReading.readDataToEndOfFile()
            async let errorData = errors.fileHandleForReading.readDataToEndOfFile()
            let (stdout, stderr) = await (outputData, errorData)
            process.waitUntilExit()

            let decoder = JSONDecoder()
            if process.terminationStatus != 0 {
                let commandError = [stdout, stderr]
                    .compactMap { try? decoder.decode(Envelope<T>.self, from: $0) }
                    .first { $0.api_version == "outbuild/v1" && !$0.ok }?.error
                throw Failure(
                    message: commandError?.message ?? "OutBuild could not complete the request.",
                    code: commandError?.code,
                    exitStatus: process.terminationStatus
                )
            }
            guard let envelope = try? decoder.decode(Envelope<T>.self, from: stdout),
                  envelope.api_version == "outbuild/v1", envelope.ok, let value = envelope.result else {
                throw Failure(message: "OutBuild returned an unreadable response. Check the CLI version and project path, then retry.")
            }
            return value
        }.value
    }
}
