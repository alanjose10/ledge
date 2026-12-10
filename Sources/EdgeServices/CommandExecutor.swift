public struct CommandResult: Sendable, Equatable {
    public var exitCode: Int32

    public init(exitCode: Int32) {
        self.exitCode = exitCode
    }
}

public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult
}

/// A placeholder until the process runner exists.
public struct SystemCommands: CommandRunning {
    public init() {}

    public func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult {
        throw NotImplemented()
    }
}

/// A command that ended with a non-zero exit code.
struct CommandExitFailure: FixedCauseError {
    let code: Int32
    var cause: String { "exit \(code)" }
}
