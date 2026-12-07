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
        struct Failure: Decodable { let message: String }
        let api_version: String
        let ok: Bool
        let result: T?
        let error: Failure?
    }

    struct Failure: LocalizedError {
        let message: String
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
            process.executableURL = executable
            process.currentDirectoryURL = project
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timer)
            defer { timer.cancel() }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            guard let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: data),
                  envelope.api_version == "outbuild/v1" else {
                throw Failure(message: "OutBuild returned an unreadable response. Check the CLI version and project path, then retry.")
            }
            guard process.terminationStatus == 0, envelope.ok, let value = envelope.result else {
                throw Failure(message: envelope.error?.message ?? "OutBuild could not complete the request.")
            }
            return value
        }.value
    }
}
