import Darwin
import LedgeCore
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

/// The version line of the app bundle that holds this binary.
func versionLine() -> String {
    // `Bundle.main` takes the folder of the link as the bundle when the binary runs through a symlink,
    // as it does with Homebrew and with `make install`. The real path of the binary gives the bundle.
    let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path(percentEncoded: false)
    let bundle = executable.flatMap(AppVersion.bundlePath(ofExecutable:)).flatMap(Bundle.init(path:))
    return AppVersion.line(info: bundle?.infoDictionary)
}

func run() -> CLIOutput {
    let command: CLICommand
    switch CLICommand.parse(Array(CommandLine.arguments.dropFirst())) {
    case .failure(let error): return CLIOutput(usageError: error)
    case .success(let parsed): command = parsed
    }
    let request: Request
    switch command.step(readStdin: { FileHandle.standardInput.readDataToEndOfFile() }, versionLine: versionLine) {
    case .finish(let output): return output
    case .send(let next): request = next
    }
    let path: String
    switch LedgePaths.clientSocketPath(environment: ProcessInfo.processInfo.environment) {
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
    guard arguments == ["claude-hook"], let payload = readStdin(limit: ClaudeHookCLI.maxStdinBytes) else { _exit(0) }
    let environment = ProcessInfo.processInfo.environment
    // A home that is not usable sends nothing: the hook must not reach the default folder by mistake.
    // The connect comes first, so with no app the hook never spawns tmux.
    if case .success(let path) = LedgePaths.clientSocketPath(environment: environment),
       let client = try? SocketClient(path: path, timeout: ClaudeHookCLI.timeout),
       let request = ClaudeHookCLI.request(
           stdin: payload, now: Date(), environment: environment,
           tmuxLookup: { tmuxSessionOutput(pane: $0, path: environment["PATH"]) }) {
        _ = try? client.request(request)
    }
    _exit(0)
}

/// The raw output of `tmux display-message` for the pane, or nil on any failure or after `tmuxTimeout`.
func tmuxSessionOutput(pane: String, path: String?) -> String? {
    guard let executable = ClaudeHookCLI.tmuxExecutableCandidates(path: path)
        .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = ["display-message", "-p", "-t", pane, "#S"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    guard (try? process.run()) != nil else { return nil }
    guard finished.wait(timeout: .now() + ClaudeHookCLI.tmuxTimeout) == .success else {
        process.terminate()
        return nil
    }
    guard process.terminationStatus == 0 else { return nil }
    return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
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

func finish(_ output: CLIOutput) -> Never {
    write(output.stdout, to: stdout)
    write(output.stderr, to: stderr)
    exit(output.status)
}

finish(run())
