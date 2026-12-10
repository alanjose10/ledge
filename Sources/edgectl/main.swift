import Darwin
import EdgeCore
import Foundation

// A closed stdout pipe must end the tool through a failed write, not through a signal.
signal(SIGPIPE, SIG_IGN)

// Before the parse: no form of `claude-hook` may print a usage error or exit with another code.
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "claude-hook" {
    runClaudeHook()
}

/// Writes each line and flushes. Returns false if a write fails.
@discardableResult
func write(_ lines: [String], to stream: UnsafeMutablePointer<FILE>) -> Bool {
    for line in lines where fputs(line + "\n", stream) < 0 {
        return false
    }
    return fflush(stream) == 0
}

func clientError(_ error: any Error) -> CLIOutput {
    CLIOutput(clientError: error as? SocketClientError ?? .badMessage("unknown error"))
}

/// Prints each event until the server closes the connection or stdout closes.
func watch(_ client: SocketClient) -> CLIOutput {
    do {
        try client.setReadTimeout(0)
        while true {
            guard case .event(let change) = try client.readMessage() else { continue }
            guard write([CLICommand.eventLine(change)], to: stdout) else { return .success }
        }
    } catch SocketClientError.closed {
        return .success
    } catch {
        return clientError(error)
    }
}

func run() -> CLIOutput {
    let command: CLICommand
    switch CLICommand.parse(Array(CommandLine.arguments.dropFirst())) {
    case .failure(let error): return CLIOutput(usageError: error)
    case .success(let parsed): command = parsed
    }
    let request: Request
    switch command.step(readStdin: { FileHandle.standardInput.readDataToEndOfFile() }) {
    case .finish(let output): return output
    case .send(let next): request = next
    }
    let path: String
    switch EdgePaths.clientSocketPath(environment: ProcessInfo.processInfo.environment) {
    case .failure(let error): return CLIOutput(homeError: error)
    case .success(let value): path = value
    }
    let client: SocketClient
    let output: CLIOutput
    do {
        client = try SocketClient(path: path, timeout: 2)
        output = command.output(for: try client.request(request))
    } catch {
        return clientError(error)
    }
    guard case .stateWatch = command, output.status == 0 else { return output }
    return watch(client)
}

/// Claude Code runs this for each hook. It never prints, always exits with 0, and ends at
/// `ClaudeHookCLI.deadline` whatever it waits for: Claude Code applies no timeout to an async hook.
func runClaudeHook() -> Never {
    let watchdog = DispatchSource.makeTimerSource(queue: .global())
    watchdog.setEventHandler { _exit(0) }
    watchdog.schedule(deadline: .now() + ClaudeHookCLI.deadline)
    watchdog.resume()

    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["claude-hook", "--print-settings"] {
        // A person runs this form, not a hook, so a slow terminal must not cut the output.
        watchdog.cancel()
        if let path = executablePath() {
            write([ClaudeHookCLI.settingsBlock(executablePath: path)], to: stdout)
        } else {
            write(["edgectl: cannot find the path of edgectl"], to: stderr)
        }
        exit(0)
    }
    guard arguments == ["claude-hook"], let payload = readStdin(limit: ClaudeHookCLI.maxStdinBytes) else { _exit(0) }
    let environment = ProcessInfo.processInfo.environment
    // A home that is not usable sends nothing: the hook must not reach the default folder by mistake.
    if let request = ClaudeHookCLI.request(stdin: payload, now: Date(), environment: environment),
       case .success(let path) = EdgePaths.clientSocketPath(environment: environment),
       let client = try? SocketClient(path: path, timeout: ClaudeHookCLI.timeout) {
        _ = try? client.request(request)
    }
    _exit(0)
}

/// All of stdin, or nil if it holds more than `limit` bytes or a read fails.
func readStdin(limit: Int) -> Data? {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 65_536)
    while true {
        let count = read(STDIN_FILENO, &chunk, chunk.count)
        if count == 0 { return data }
        if count < 0 {
            if errno == EINTR { continue }
            return nil
        }
        data.append(contentsOf: chunk[0..<count])
        if data.count > limit { return nil }
    }
}

/// The path of this binary. Argument 0 is a bare name when the shell found the tool through `PATH`.
func executablePath() -> String? {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size) + 1)
    guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
    let raw = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    return ClaudeHookCLI.absolutePath(raw, currentDirectory: FileManager.default.currentDirectoryPath)
}

func finish(_ output: CLIOutput) -> Never {
    write(output.stdout, to: stdout)
    write(output.stderr, to: stderr)
    exit(output.status)
}

finish(run())
