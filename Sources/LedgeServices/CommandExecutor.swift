import Darwin
import Foundation
import Synchronization

public struct CommandResult: Sendable, Equatable {
    public var exitCode: Int32

    public init(exitCode: Int32) {
        self.exitCode = exitCode
    }
}

public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult
}

public struct SystemCommands: CommandRunning {
    public init() {}

    public func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult {
        let directory = cwd ?? NSHomeDirectory()
        var isDirectory: ObjCBool = false
        guard FileManager.default.isExecutableFile(atPath: executable),
              FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw CannotStart() }
        let run = ProcessRun(executable: executable, arguments: arguments, directory: directory)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                run.start(timeout: timeout, continuation: continuation)
            }
        } onCancel: {
            run.stop(.cancelled)
        }
    }
}

/// One run of a process. It waits with handlers, so no thread of the cooperative pool blocks.
private final class ProcessRun: Sendable {
    enum StopReason { case timedOut, cancelled }

    private struct State {
        var continuation: CheckedContinuation<CommandResult, any Error>?
        var timer: Task<Void, Never>?
        var stopReason: StopReason?
        var hasLaunched = false
        var hasExited = false
        var output = Data()
    }

    private static let outputLogLimit = 2000
    private static let killDelay = Duration.seconds(2)

    private let process = Process()
    private let pipe = Pipe()
    private let state = Mutex(State())

    init(executable: String, arguments: [String], directory: String) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
    }

    func start(timeout: Duration, continuation: CheckedContinuation<CommandResult, any Error>) {
        let timer = Task { [self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            stop(.timedOut)
        }
        let earlyStop = state.withLock { state in
            state.continuation = continuation
            state.timer = timer
            return state.stopReason
        }
        if let earlyStop {
            timer.cancel()
            takeContinuation()?.resume(throwing: Self.error(for: earlyStop))
            return
        }
        process.terminationHandler = { [self] _ in exited() }
        do {
            try process.run()
        } catch {
            // The handler holds this object, and no exit comes to clear it.
            process.terminationHandler = nil
            timer.cancel()
            takeContinuation()?.resume(throwing: CannotStart())
            return
        }
        // The handler keeps this object, so the drain goes on to the end of the output, also after `run` returns.
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in drain(handle) }
        let mustSignal = state.withLock { state in
            state.hasLaunched = true
            return state.stopReason != nil && !state.hasExited
        }
        if mustSignal { signal() }
    }

    func stop(_ reason: StopReason) {
        let mustSignal = state.withLock { state in
            guard state.stopReason == nil, !state.hasExited else { return false }
            state.stopReason = reason
            return state.hasLaunched
        }
        if mustSignal { signal() }
    }

    private func signal() {
        process.terminate()
        let pid = process.processIdentifier
        Task { [self] in
            try? await Task.sleep(for: Self.killDelay)
            let isRunning = state.withLock { !$0.hasExited }
            if isRunning { kill(pid, SIGKILL) }
        }
    }

    private func exited() {
        process.terminationHandler = nil
        let (continuation, timer, reason) = state.withLock { state in
            state.hasExited = true
            defer { state.continuation = nil }
            return (state.continuation, state.timer, state.stopReason)
        }
        timer?.cancel()
        guard let continuation else { return }
        if let reason {
            continuation.resume(throwing: Self.error(for: reason))
        } else {
            continuation.resume(returning: CommandResult(exitCode: process.terminationStatus))
        }
    }

    private func drain(_ handle: FileHandle) {
        let data = handle.availableData
        guard data.isEmpty else {
            state.withLock { state in
                let room = Self.outputLogLimit - state.output.count
                if room > 0 { state.output.append(data.prefix(room)) }
            }
            return
        }
        handle.readabilityHandler = nil
        let text = state.withLock { String(decoding: $0.output, as: UTF8.self) }
        LedgeLog.action.debug("command output=\(text, privacy: .private)")
    }

    private func takeContinuation() -> CheckedContinuation<CommandResult, any Error>? {
        state.withLock { state in
            defer { state.continuation = nil }
            return state.continuation
        }
    }

    private static func error(for reason: StopReason) -> any Error {
        switch reason {
        case .timedOut: CommandTimedOut()
        case .cancelled: CommandCancelled()
        }
    }
}

/// A command that ended with a non-zero exit code.
struct CommandExitFailure: FixedCauseError {
    let code: Int32
    var cause: String { "exit \(code)" }
}

struct CannotStart: FixedCauseError {
    var cause: String { "cannot start" }
}

struct CommandTimedOut: FixedCauseError {
    var cause: String { "timed out" }
}

struct CommandCancelled: FixedCauseError {
    var cause: String { "cancelled" }
}
