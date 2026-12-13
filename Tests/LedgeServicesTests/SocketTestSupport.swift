import Darwin
import Foundation
import Synchronization
import LedgeCore
@testable import LedgeServices

final class Counter: Sendable {
    private let count = Mutex(0)

    var value: Int { count.withLock { $0 } }

    func increment() { count.withLock { $0 += 1 } }
}

final class RecordingWorkspace: WorkspaceOpening {
    private let calls = Counter()

    var callCount: Int { calls.value }

    func openApp(bundleID: String?, path: String?) async throws { calls.increment() }

    func openURL(_ url: URL) async throws { calls.increment() }
}

/// A call order shared by fakes, so a test can check the order across fakes.
final class CallLog: Sendable {
    private let entries = Mutex<[(label: String, at: ContinuousClock.Instant)]>([])

    var labels: [String] { entries.withLock { $0.map(\.label) } }
    var times: [ContinuousClock.Instant] { entries.withLock { $0.map(\.at) } }

    func record(_ label: String) { entries.withLock { $0.append((label, .now)) } }
}

struct FakeFailure: Error {}

final class FakeKeys: KeystrokePosting {
    private let chords = Mutex<[KeyChord]>([])
    private let log: CallLog?
    let error: (any Error)?

    init(log: CallLog? = nil, error: (any Error)? = nil) {
        self.log = log
        self.error = error
    }

    var posted: [KeyChord] { chords.withLock { $0 } }

    func post(_ chord: KeyChord) async throws {
        chords.withLock { $0.append(chord) }
        log?.record("keys")
        if let error { throw error }
    }
}

/// A settable Accessibility permission that counts each read. It never calls the system.
final class FakeAccessibility: AccessibilityChecking {
    private let state: Mutex<(granted: Bool, reads: Int)>

    init(granted: Bool = true) {
        state = Mutex((granted, 0))
    }

    var granted: Bool {
        get { state.withLock { $0.granted } }
        set { state.withLock { $0.granted = newValue } }
    }

    var reads: Int { state.withLock { $0.reads } }

    func isGranted() -> Bool {
        state.withLock { state in
            state.reads += 1
            return state.granted
        }
    }
}

final class FakeCommands: CommandRunning {
    struct Call: Equatable {
        var executable: String
        var arguments: [String]
        var cwd: String?
        var timeout: Duration
    }

    private let recorded = Mutex<[Call]>([])
    private let log: CallLog?
    let exitCode: Int32
    let error: (any Error)?

    init(exitCode: Int32 = 0, log: CallLog? = nil, error: (any Error)? = nil) {
        self.exitCode = exitCode
        self.log = log
        self.error = error
    }

    var calls: [Call] { recorded.withLock { $0 } }

    func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult {
        recorded.withLock { $0.append(Call(executable: executable, arguments: arguments, cwd: cwd, timeout: timeout)) }
        log?.record("command")
        if let error { throw error }
        return CommandResult(exitCode: exitCode)
    }
}

/// Records each media command. Throws `error` after the record when it is set.
final class FakeMedia: MediaControlling {
    private let recorded = Mutex<[MediaCommand]>([])
    let error: (any Error)?

    init(error: (any Error)? = nil) { self.error = error }

    var commands: [MediaCommand] { recorded.withLock { $0 } }

    func send(_ command: MediaCommand) async throws {
        recorded.withLock { $0.append(command) }
        if let error { throw error }
    }

    func requestPermission() async {}
}

/// Records each timer call. Throws `error` after the record when it is set.
final class FakeTimers: TimerControlling {
    struct Call: Equatable {
        let op: TimerOp
        let id: String
    }

    private let recorded = Mutex<[Call]>([])
    let error: (any Error)?

    init(error: (any Error)? = nil) { self.error = error }

    var calls: [Call] { recorded.withLock { $0 } }

    func perform(_ op: TimerOp, id: String) async throws {
        recorded.withLock { $0.append(Call(op: op, id: id)) }
        if let error { throw error }
    }
}

/// Records each level call.
final class FakeLevels: LevelControlling {
    private let recorded = Mutex<[LevelOp]>([])
    var calls: [LevelOp] { recorded.withLock { $0 } }
    func perform(_ op: LevelOp) async throws { recorded.withLock { $0.append(op) } }
}

@MainActor final class RecordingPages: PageSwitching {
    var targets: [PageTarget] = []

    nonisolated init() {}

    func switchPage(_ target: PageTarget) throws {
        targets.append(target)
    }
}

func makeTemporaryDirectory() throws -> String {
    var template = Array("/tmp/ledge-XXXXXX".utf8CString)
    guard mkdtemp(&template) != nil else { throw SocketClientError.system(errno) }
    return String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

func failureCode(_ reply: Reply) -> ErrorCode? {
    if case .failure(let error) = reply { return error.code }
    return nil
}

/// A plain POSIX client socket, for bytes that `SocketClient` cannot send.
final class RawSocket {
    enum ReadResult: Equatable {
        case line(Data)
        case closed
        case timedOut
    }

    private(set) var descriptor: Int32
    private var pending = Data()

    init(path: String, timeout: Int = 2) throws {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw SocketClientError.system(errno) }
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard RawSocket.connect(descriptor, path: path) == 0 else {
            let code = errno
            close()
            throw SocketClientError.system(code)
        }
    }

    deinit { close() }

    func close() {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    static func connect(_ descriptor: Int32, path: String) -> Int32 {
        var address = RawSocket.address(path)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func address(_ path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in path.utf8.enumerated() { buffer[index] = byte }
        }
        return address
    }

    /// Returns false if a write fails, for example because the server closed the connection.
    @discardableResult
    func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                if count <= 0 { return false }
                offset += count
            }
            return true
        }
    }

    func readLine() -> ReadResult {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                pending = Data(pending[(newline + 1)...])
                return .line(Data(line))
            }
            let count = read(descriptor, &chunk, chunk.count)
            if count == 0 { return .closed }
            if count < 0 {
                if errno == EINTR { continue }
                return errno == EAGAIN ? .timedOut : .closed
            }
            pending.append(contentsOf: chunk[0..<count])
        }
    }

    func readMessage() -> ServerMessage? {
        guard case .line(let line) = readLine() else { return nil }
        return try? WireCodec.decodeServerMessage(line)
    }
}

/// Makes a socket file that nothing listens on, as a crash leaves it.
func makeStaleSocketFile(_ path: String) throws {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw SocketClientError.system(errno) }
    defer { close(descriptor) }
    var address = RawSocket.address(path)
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bound == 0 else { throw SocketClientError.system(errno) }
}
