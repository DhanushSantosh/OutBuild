import Darwin
import Foundation

/// Splits a byte stream into lines.
struct LineReader {
    struct TooLong: Error {}
    static let limit = 16 * 1024 * 1024
    private var pending = Data()

    mutating func read(_ bytes: Data) throws -> [Data] {
        pending.append(bytes)
        var lines: [Data] = []
        while let end = pending.firstIndex(of: 0x0a) {
            lines.append(Data(pending[pending.startIndex..<end]))
            pending = Data(pending[(end + 1)...])
        }
        if pending.count > Self.limit { throw TooLong() }
        return lines
    }
}

private enum UnixSocket {
    static func open() -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return -1 }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        return descriptor
    }

    /// Calls `body` with the socket address, or returns -1 when the path is too long.
    static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func write(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress! + sent, buffer.count - sent)
                if count < 0, errno == EINTR { continue }
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    static func read(_ descriptor: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            return count > 0 ? Data(buffer[..<count]) : nil
        }
    }
}

/// The app's end of the agent's only tool connection (RFC 0056): a socket in a
/// folder only this user can open, which answers nobody without the run's secret.
final class AgentSocket: @unchecked Sendable {
    typealias Handler = @Sendable (Data) async -> Data?

    let path: String
    let secret = UUID().uuidString + UUID().uuidString
    private let folder: String
    private let listener: Int32
    private let source: DispatchSourceRead
    private let handler: Handler

    init(handler: @escaping Handler) throws {
        func fail() -> OutBuildClient.Failure {
            OutBuildClient.Failure(message: "OutBuild could not open the agent's private connection.")
        }
        // The system's own temporary folder keeps the path short enough.
        var template = Array((NSTemporaryDirectory() + "outbuild-XXXXXX").utf8CString)
        guard mkdtemp(&template) != nil else { throw fail() }
        folder = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        path = folder + "/s"
        self.handler = handler
        listener = UnixSocket.open()
        let bound = UnixSocket.withAddress(path) { [listener] in bind(listener, $0, $1) }
        guard listener >= 0, bound == 0, listen(listener, 8) == 0 else {
            close(listener)
            try? FileManager.default.removeItem(atPath: folder)
            throw fail()
        }
        source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .global(qos: .userInitiated))
        source.setCancelHandler { [listener] in close(listener) }
        source.setEventHandler { [weak self] in self?.accept() }
        source.resume()
    }

    deinit { stop() }

    func stop() {
        source.cancel()
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func accept() {
        let descriptor = Darwin.accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(descriptor, &user, &group) == 0, user == getuid() else {
            close(descriptor)
            return
        }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        Thread.detachNewThread { [secret, handler] in
            let connection = Connection(descriptor)
            var reader = LineReader()
            var trusted = false
            while let bytes = UnixSocket.read(descriptor), let lines = try? reader.read(bytes) {
                for line in lines {
                    if trusted {
                        Task { if let answer = await handler(line) { connection.send(answer) } }
                    } else if line == Data(secret.utf8) {
                        trusted = true
                    } else {
                        return
                    }
                }
            }
        }
    }

    /// Closes when the reader and every answer still being written are done.
    private final class Connection: @unchecked Sendable {
        private let descriptor: Int32
        private let lock = NSLock()

        init(_ descriptor: Int32) { self.descriptor = descriptor }
        deinit { close(descriptor) }

        func send(_ line: Data) {
            lock.withLock { _ = UnixSocket.write(line + [0x0a], to: descriptor) }
        }
    }
}

/// The provider's program starts OutBuild itself with this argument to reach the
/// tools. It only passes lines between that program and the running app.
enum AgentRelay {
    static let argument = "--agent-tools"
    static let socketVariable = "OUTBUILD_AGENT_SOCKET"
    static let secretVariable = "OUTBUILD_AGENT_SECRET"

    static func run() -> Never {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment[socketVariable], let secret = environment[secretVariable] else { exit(2) }
        signal(SIGPIPE, SIG_IGN)
        let descriptor = UnixSocket.open()
        guard UnixSocket.withAddress(path, { connect(descriptor, $0, $1) }) == 0,
              UnixSocket.write(Data(secret.utf8) + [0x0a], to: descriptor) else { exit(1) }
        Thread.detachNewThread {
            while let bytes = UnixSocket.read(STDIN_FILENO) {
                guard UnixSocket.write(bytes, to: descriptor) else { exit(1) }
            }
            exit(0)
        }
        while let bytes = UnixSocket.read(descriptor) {
            guard UnixSocket.write(bytes, to: STDOUT_FILENO) else { exit(1) }
        }
        exit(0)
    }
}

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.dropFirst().first == AgentRelay.argument { AgentRelay.run() }
        DesktopApp.main()
    }
}
