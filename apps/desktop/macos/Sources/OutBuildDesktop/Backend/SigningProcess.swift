import Darwin
import Foundation

/// Exactly what one owner action signs. The app freezes this when the person
/// confirms, and every event from the CLI must match it (RFC 0054).
struct SigningContext: Equatable, Sendable {
    let projectID: String
    let actor: String
    let action: String
    let target: String
}

/// One structured event the CLI writes to its private terminal.
struct SigningEvent: Decodable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case passphrase
        case newPassphrase = "new_passphrase"
        case confirmPassphrase = "confirm_passphrase"
        case confirmProjectDelete = "confirm_project_delete"
    }

    let v: Int
    let event: String
    let kind: String?
    let step: Int?
    let project_id: String
    let actor: String
    let action: String
    let target: String
    let idempotency_key: String?
    let path: String?
    let runtime_mode: String?
    let authority_url: String?

    var promptKind: Kind? { kind.flatMap(Kind.init(rawValue:)) }

    func matches(_ context: SigningContext) -> Bool {
        v == SigningProcess.protocolVersion && project_id == context.projectID && actor == context.actor
            && action == context.action && target == context.target
    }
}

/// Splits terminal output into events. Each is a record separator, a JSON
/// object and a line ending. Nothing else may appear on this terminal.
struct SigningEventReader {
    struct Malformed: Error {}

    private static let separator: UInt8 = 0x1e
    private static let limit = 64 * 1024
    private var frame: [UInt8]?

    mutating func read(_ bytes: some Sequence<UInt8>) throws -> [SigningEvent] {
        var events: [SigningEvent] = []
        for byte in bytes {
            switch (byte, frame) {
            case (Self.separator, nil):
                frame = []
            case (0x0a, let line?):
                guard let event = try? JSONDecoder().decode(SigningEvent.self, from: Data(line)) else { throw Malformed() }
                events.append(event)
                frame = nil
            case (0x0a, nil), (0x0d, _):
                continue
            case (_, let line?) where byte != Self.separator && line.count < Self.limit:
                frame?.append(byte)
            default:
                throw Malformed()
            }
        }
        return events
    }
}

/// Runs one CLI command with a private pseudo-terminal as its standard input.
/// Prompts arrive on that terminal and answers go back over it. Standard output
/// and standard error stay ordinary pipes.
final class SigningProcess: @unchecked Sendable {
    static let protocolVersion = 1
    /// The terminal completes a line of at most 1,024 bytes.
    static let answerLimit = 1000

    enum Update: Sendable {
        case prompt(SigningEvent)
        case submitting(SigningEvent)
        case exited(OutBuildSystemClient.RawOutput, trusted: Bool)
    }

    let updates: AsyncStream<Update>

    private let executable: URL
    private let arguments: [String]
    private let directory: URL
    private let context: SigningContext
    private let continuation: AsyncStream<Update>.Continuation
    private let queue = DispatchQueue(label: "dev.outbuild.desktop.signing")
    private let process = Process()

    // Only touched on `queue`.
    private var reader = SigningEventReader()
    private var master: Int32 = -1
    private var source: DispatchSourceRead?
    private var remaining: [SigningEvent.Kind]
    private var step = 0
    private var awaitingAnswer = false
    private var submitted = false
    private var trusted = true

    init(executable: URL, arguments: [String], directory: URL, context: SigningContext) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
        self.context = context
        remaining = Self.prompts(for: context.action)
        (updates, continuation) = AsyncStream.makeStream()
    }

    /// The prompts a command may show, in order. The CLI may stop early.
    static func prompts(for action: String) -> [SigningEvent.Kind] {
        switch action {
        case "agent.elevate-key": [.newPassphrase, .confirmPassphrase, .passphrase]
        case "project.delete": [.confirmProjectDelete, .passphrase]
        default: [.passphrase]
        }
    }

    static func accepts(_ answer: String) -> Bool {
        !answer.isEmpty && answer.utf8.count <= answerLimit
            && !answer.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    func start() throws {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw OutBuildClient.Failure(message: "OutBuild CLI not found at \(executable.path).")
        }
        var slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else {
            throw OutBuildClient.Failure(message: "macOS could not open a private terminal for signing.")
        }
        for descriptor in [master, slave] { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        _ = fcntl(master, F_SETFL, O_NONBLOCK)

        let out = Pipe(), err = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        process.standardOutput = out
        process.standardError = err
        let finished = DispatchGroup()
        finished.enter()
        process.terminationHandler = { _ in finished.leave() }
        do {
            try process.run()
        } catch {
            close(master)
            close(slave)
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        source.setEventHandler { [weak self] in self?.readTerminal() }
        source.setCancelHandler { [master] in close(master) }
        queue.sync { self.source = source }
        source.resume()

        final class Output: @unchecked Sendable { var out = Data(), err = Data() }
        let output = Output()
        DispatchQueue.global(qos: .userInitiated).async(group: finished) {
            output.out = out.fileHandleForReading.readDataToEndOfFile()
        }
        DispatchQueue.global(qos: .userInitiated).async(group: finished) {
            output.err = err.fileHandleForReading.readDataToEndOfFile()
        }
        finished.notify(queue: queue) { [self] in
            // This side of the terminal stays open until now so that an event
            // written just before the CLI exits is still read.
            readTerminal()
            awaitingAnswer = false
            source.cancel()
            close(slave)
            continuation.yield(.exited(.init(
                status: process.terminationStatus, stdoutData: output.out, stderrData: output.err
            ), trusted: trusted))
            continuation.finish()
        }
    }

    /// Answers the prompt that is waiting. A second answer is ignored.
    func answer(_ text: String) {
        queue.async { [self] in
            guard awaitingAnswer, trusted, Self.accepts(text) else { return }
            awaitingAnswer = false
            let line = Array(text.utf8) + [0x0a]
            if write(master, line, line.count) != line.count { reject() }
        }
    }

    func cancel() {
        queue.async { [self] in stop() }
    }

    private func stop() {
        awaitingAnswer = false
        if process.isRunning { process.terminate() }
    }

    private func reject() {
        trusted = false
        stop()
    }

    private func readTerminal() {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while trusted {
            let count = Darwin.read(master, &buffer, buffer.count)
            guard count > 0 else { return }
            do {
                for event in try reader.read(buffer[..<count]) where trusted { handle(event) }
            } catch {
                reject()
            }
        }
    }

    private func handle(_ event: SigningEvent) {
        guard event.matches(context), !submitted, !awaitingAnswer else { return reject() }
        switch event.event {
        case "prompt":
            step += 1
            guard event.step == step, let kind = event.promptKind, kind == remaining.first else { return reject() }
            remaining.removeFirst()
            awaitingAnswer = true
            continuation.yield(.prompt(event))
        case "submitting":
            guard event.idempotency_key?.isEmpty == false else { return reject() }
            submitted = true
            continuation.yield(.submitting(event))
        default:
            reject()
        }
    }
}
