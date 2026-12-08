import AppKit
import Foundation

// MARK: - Live Subprocess Streaming Client (`watch`, `invocation listen`)

enum OutBuildStreamClient {
    static func streamLines(
        executable: URL = OutBuildClient.installedCLI,
        project: URL,
        profile: LocalProfile?,
        command: [String]
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(200)) { continuation in
            let process = Process()
            process.executableURL = executable
            var args = ["--project", project.path, "--non-interactive"]
            if let profile { args += ["--profile", profile.name] }
            args += command
            process.arguments = args
            process.currentDirectoryURL = project
            process.standardInput = FileHandle.nullDevice

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            let reader = pipe.fileHandleForReading
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }

            do {
                try process.run()
            } catch {
                continuation.finish(throwing: error)
                return
            }
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global(qos: .utility).async {
                defer { try? reader.close() }
                var pending = Data()
                var lastLine = ""
                func emit(_ data: Data.SubSequence) {
                    let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty {
                        lastLine = line
                        continuation.yield(line)
                    }
                }
                while true {
                    let chunk = reader.availableData
                    if chunk.isEmpty { break }
                    pending.append(chunk)
                    while let end = pending.firstIndex(of: 0x0A) {
                        emit(pending[..<end])
                        pending.removeSubrange(...end)
                    }
                    if pending.count > 256 * 1024 {
                        continuation.finish(throwing: OutBuildClient.Failure(message: "The OutBuild stream returned an oversized line."))
                        return
                    }
                }
                // The pipe can deliver its final bytes after process exit.
                emit(pending[...])
                exited.wait()
                if process.terminationStatus == 0 {
                    continuation.finish()
                } else {
                    continuation.finish(throwing: OutBuildClient.Failure(
                        message: lastLine.isEmpty ? "The OutBuild stream stopped." : lastLine,
                        exitStatus: process.terminationStatus
                    ))
                }
            }
        }
    }
}

// MARK: - Managed Long-Running Processes & Native Terminal / Local-Signer Launcher

@MainActor
final class ManagedProcessController: ObservableObject {
    @Published private(set) var processes: [ManagedProcessEntry] = []

    private var activeTasks: [String: Process] = [:]

    func start(
        id: String,
        title: String,
        project: URL,
        profile: LocalProfile?,
        command: [String]
    ) {
        stop(id: id)

        let cli = OutBuildClient.installedCLI
        var args = ["--project", project.path]
        if let profile { args += ["--profile", profile.name] }
        args += command
        let display = ([cli.lastPathComponent] + args).joined(separator: " ")

        let entry = ManagedProcessEntry(
            id: id,
            title: title,
            commandDisplay: display,
            running: true,
            exitCode: nil,
            logs: ["Starting: \(display)"]
        )
        if let idx = processes.firstIndex(where: { $0.id == id }) {
            processes[idx] = entry
        } else {
            processes.insert(entry, at: 0)
        }

        let proc = Process()
        proc.executableURL = cli
        proc.arguments = args
        proc.currentDirectoryURL = project
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            let lines = chunk
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeTasks[id] === proc else { return }
                self.appendLogs(id: id, lines: lines)
            }
        }

        proc.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let code = finished.terminationStatus
            Task { @MainActor [weak self] in
                guard let self, self.activeTasks[id] === finished else { return }
                self.markStopped(id: id, exitCode: code)
            }
        }

        do {
            try proc.run()
            activeTasks[id] = proc
        } catch {
            appendLogs(id: id, lines: ["Failed to start: \(error.localizedDescription)"])
            markStopped(id: id, exitCode: -1)
        }
    }

    func stop(id: String) {
        if let proc = activeTasks.removeValue(forKey: id), proc.isRunning {
            proc.terminate()
        }
        markStopped(id: id, exitCode: nil)
    }

    func stopAll() {
        for (_, proc) in activeTasks where proc.isRunning {
            proc.terminate()
        }
        activeTasks.removeAll()
        for idx in processes.indices {
            processes[idx].running = false
        }
    }

    private func appendLogs(id: String, lines: [String]) {
        guard let idx = processes.firstIndex(where: { $0.id == id }) else { return }
        processes[idx].logs.append(contentsOf: lines)
        if processes[idx].logs.count > 250 {
            processes[idx].logs.removeFirst(processes[idx].logs.count - 250)
        }
    }

    private func markStopped(id: String, exitCode: Int32?) {
        activeTasks.removeValue(forKey: id)
        guard let idx = processes.firstIndex(where: { $0.id == id }) else { return }
        processes[idx].running = false
        processes[idx].exitCode = exitCode
    }

    /// Launches an interactive CLI session or local elevated signer cleanly in Terminal.app
    /// using the exact installed CLI, project path, and selected profile.
    static func openInTerminal(project: URL, profile: LocalProfile?, command: [String]) {
        let cliPath = OutBuildClient.installedCLI.path
        var argv = [cliPath, "--project", project.path]
        if let profile { argv += ["--profile", profile.name] }
        argv += command
        let shellLine = "cd \(shellQuote(project.path)) && " + argv.map(shellQuote).joined(separator: " ")

        let script = """
        tell application "Terminal"
            activate
            do script "\(appleScriptEscape(shellLine))"
        end tell
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }

    static func shellCommandString(project: URL, profile: LocalProfile?, command: [String]) -> String {
        var argv = ["ob", "--project", project.path]
        if let profile { argv += ["--profile", profile.name] }
        argv += command
        return argv.map(shellQuote).joined(separator: " ")
    }

    private static func shellQuote(_ value: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./:=@"))
        if !value.isEmpty && value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
