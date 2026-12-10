import Darwin
import EdgeCore
import Foundation

// A closed stdout pipe must end the tool through a failed write, not through a signal.
signal(SIGPIPE, SIG_IGN)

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
    let client: SocketClient
    let output: CLIOutput
    do {
        client = try SocketClient(path: EdgePaths.socketPath(environment: ProcessInfo.processInfo.environment), timeout: 2)
        output = command.output(for: try client.request(request))
    } catch {
        return clientError(error)
    }
    guard case .stateWatch = command, output.status == 0 else { return output }
    return watch(client)
}

func finish(_ output: CLIOutput) -> Never {
    write(output.stdout, to: stdout)
    write(output.stderr, to: stderr)
    exit(output.status)
}

finish(run())
