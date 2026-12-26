import AppKit
import Foundation

// MARK: - Live Subprocess Streaming Client (`watch`)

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
            if let profile { args += profile.identityArguments(for: command) }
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
