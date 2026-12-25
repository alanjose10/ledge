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

/// One run of a command. It waits with handlers, so no thread of the cooperative pool blocks.
///
/// The command leads a new process group, and each signal goes to that group, so the child processes of the command stop too.
/// `Process` also makes a group, but it collects the command at its exit. Then another process can get the group id,
/// so a later SIGKILL to the group is not safe. This class collects the command itself, after the last signal.
private final class ProcessRun: Sendable {
    enum StopReason { case timedOut, cancelled }

    private struct State {
        var continuation: CheckedContinuation<CommandResult, any Error>?
        var timer: Task<Void, Never>?
        var stopReason: StopReason?
        /// The pid of the command, which is also the id of its process group. It has a value from the start to the `reap`.
        /// The system gives the pid to no other process in that time, so a signal reaches only the group of this command.
        var group: pid_t?
        var hasExited = false
        var killWasSent = false
        var output = Data()
    }

    private static let outputLogLimit = 2000
    private static let killDelay = Duration.seconds(2)

    private let executable: String
    private let arguments: [String]
    private let directory: String
    private let pipe = Pipe()
    private let state = Mutex(State())

    init(executable: String, arguments: [String], directory: String) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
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
        let pid = spawn()
        // The command has its copy. While this copy is open, the output has no end.
        try? pipe.fileHandleForWriting.close()
        guard let pid else {
            timer.cancel()
            takeContinuation()?.resume(throwing: CannotStart())
            return
        }
        // The handler keeps this object, so the drain goes on to the end of the output, also after `run` returns.
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in drain(handle) }
        let mustSignal = state.withLock { state in
            state.group = pid
            return state.stopReason != nil
        }
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        exit.setEventHandler { [self] in
            exit.cancel()
            exited()
        }
        exit.activate()
        if mustSignal { signal() }
    }

    func stop(_ reason: StopReason) {
        let mustSignal = state.withLock { state in
            guard state.stopReason == nil, !state.hasExited else { return false }
            state.stopReason = reason
            return state.group != nil
        }
        if mustSignal { signal() }
    }

    /// Starts the command as `Process` does: in a new process group, with default signal actions and without the open files of the app.
    private func spawn() -> pid_t? {
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }

        // The app ignores SIGTERM and SIGINT. The command must not get that from the app, or the SIGTERM does not stop it.
        var noSignals = sigset_t()
        var allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        sigdelset(&allSignals, SIGKILL)
        sigdelset(&allSignals, SIGSTOP)
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT
        let output = pipe.fileHandleForWriting.fileDescriptor
        guard posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawnattr_setsigmask(&attributes, &noSignals) == 0,
              posix_spawnattr_setsigdefault(&attributes, &allSignals) == 0,
              posix_spawnattr_setflags(&attributes, Int16(flags)) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, output, STDERR_FILENO) == 0,
              posix_spawn_file_actions_addchdir_np(&actions, directory) == 0
        else { return nil }

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let environment = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { environment.forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, executable, &actions, &attributes, argv, environment) == 0 else { return nil }
        return pid
    }

    private func signal() {
        state.withLock { Self.send(SIGTERM, to: $0) }
        Task { [self] in
            try? await Task.sleep(for: Self.killDelay)
            state.withLock { state in
                Self.send(SIGKILL, to: state)
                state.killWasSent = true
                if state.hasExited { Self.reap(&state) }
            }
        }
    }

    /// Sends the signal to the process group of the command. Call it in the lock.
    private static func send(_ signal: Int32, to state: State) {
        // For `killpg`, the id 0 is the group of the caller. No signal must go to the group of the app.
        guard let group = state.group, group > 1, group != getpgrp() else { return }
        killpg(group, signal)
    }

    /// Collects the command, which is a zombie until then, and forgets the group. Call it in the lock.
    /// No signal goes to the group after this, because the system can give the id to another process.
    /// Returns the wait status, or nil if there is none.
    @discardableResult
    private static func reap(_ state: inout State) -> Int32? {
        guard let group = state.group else { return nil }
        state.group = nil
        var status: Int32 = 0
        while waitpid(group, &status, 0) == -1 {
            guard errno == EINTR else { return nil }
        }
        return status
    }

    private func exited() {
        let (continuation, timer, reason, status) = state.withLock { state in
            state.hasExited = true
            // After a stop, child processes can remain. The command stays a zombie until the SIGKILL goes to the group.
            // Its pid keeps the group id in that time.
            let status = state.stopReason == nil || state.killWasSent ? Self.reap(&state) : nil
            defer { state.continuation = nil }
            return (state.continuation, state.timer, state.stopReason, status)
        }
        timer?.cancel()
        guard let continuation else { return }
        if let reason {
            continuation.resume(throwing: Self.error(for: reason))
        } else {
            continuation.resume(returning: CommandResult(exitCode: Self.exitCode(status)))
        }
    }

    /// The exit code, or the signal number if a signal ended the command, as `Process.terminationStatus` gives them.
    private static func exitCode(_ status: Int32?) -> Int32 {
        guard let status else { return -1 }
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : signal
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
