import Foundation

public struct UsageError: Error, Sendable, Equatable {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

/// One command of `edgectl`.
public enum CLICommand: Sendable, Equatable {
    case ping
    case publish(topic: String, value: ValueSource, ttl: Double?)
    case stateGet(String), stateList(String?), stateDelete(String), stateWatch(String)
    case page(PageTarget)
    case media(MediaCommand)
    case reload
    case layoutProblems
    case help
    /// `edgectl` handles these three in `main.swift` before the parse, so that every form ends silently.
    case claudeHook, claudeHookPrintSettings, claudeHookIgnored

    public enum ValueSource: Sendable, Equatable { case literal(String), stdin }

    public static let usage = """
        usage:
          edgectl ping
          edgectl publish <topic> <json|-> [--ttl <seconds>]
          edgectl state get <topic>
          edgectl state list [prefix]
          edgectl state delete <topic>
          edgectl state watch <pattern>
          edgectl page <name|next|previous>
          edgectl media <toggle|next|previous>
          edgectl reload
          edgectl layout problems
          edgectl claude-hook
          edgectl claude-hook --print-settings
          edgectl help | --help | -h

        claude-hook reads one Claude Code hook payload on stdin and sends it to the app.
        It prints nothing and always exits with 0, also when the app does not run.
        claude-hook --print-settings prints the hooks block to add to the Claude Code settings.
        layout problems prints one line for each problem: widget id, page index and code.
        It exits with 0 when the layout has no problems, and with 1 when it has problems.
        """

    /// Parses the arguments without the program name. Options come after the command words.
    public static func parse(_ arguments: [String]) -> Result<CLICommand, UsageError> {
        guard let word = arguments.first else { return .success(.help) }
        let rest = Array(arguments.dropFirst())
        switch word {
        case "help", "--help", "-h":
            return none(rest, .help)
        case "ping":
            return none(rest, .ping)
        case "reload":
            return none(rest, .reload)
        case "claude-hook":
            switch rest {
            case []: return .success(.claudeHook)
            case ["--print-settings"]: return .success(.claudeHookPrintSettings)
            // A hook must never fail, so a bad form is not a usage error.
            default: return .success(.claudeHookIgnored)
            }
        case "layout":
            guard rest == ["problems"] else { return failure("layout needs problems") }
            return .success(.layoutProblems)
        case "publish":
            return parsePublish(rest)
        case "state":
            return parseState(rest)
        case "page":
            guard rest.count == 1 else { return failure("page needs one name, next or previous") }
            switch rest[0] {
            case "next": return .success(.page(.next))
            case "previous": return .success(.page(.previous))
            default: return .success(.page(.name(rest[0])))
            }
        case "media":
            guard rest.count == 1, let command = MediaCommand(rawValue: rest[0]) else {
                return failure("media needs toggle, next or previous")
            }
            return .success(.media(command))
        default:
            return failure("unknown command: \(word)")
        }
    }

    private static func parsePublish(_ arguments: [String]) -> Result<CLICommand, UsageError> {
        var positional: [String] = []
        var ttl: Double?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--ttl" {
                guard ttl == nil else { return failure("--ttl is given more than once") }
                guard index + 1 < arguments.count else { return failure("--ttl needs a number of seconds") }
                guard let seconds = Double(arguments[index + 1]), seconds > 0, seconds <= StateStore.maxTTL else {
                    return failure("--ttl needs a number of seconds above 0 and at most 315360000")
                }
                ttl = seconds
                index += 2
            } else if argument.hasPrefix("--") {
                return failure("unknown option: \(argument)")
            } else {
                positional.append(argument)
                index += 1
            }
        }
        // The value is not echoed in an error: it can hold private data.
        guard positional.count == 2 else { return failure("publish needs a topic and one value") }
        let value: ValueSource = positional[1] == "-" ? .stdin : .literal(positional[1])
        return .success(.publish(topic: positional[0], value: value, ttl: ttl))
    }

    private static func parseState(_ arguments: [String]) -> Result<CLICommand, UsageError> {
        guard let word = arguments.first else { return failure("state needs get, list, delete or watch") }
        let rest = Array(arguments.dropFirst())
        switch word {
        case "get":
            guard rest.count == 1 else { return failure("state get needs one topic") }
            return .success(.stateGet(rest[0]))
        case "list":
            guard rest.count <= 1 else { return failure("state list takes at most one prefix") }
            return .success(.stateList(rest.first))
        case "delete":
            guard rest.count == 1 else { return failure("state delete needs one topic") }
            return .success(.stateDelete(rest[0]))
        case "watch":
            guard rest.count == 1 else { return failure("state watch needs one pattern") }
            return .success(.stateWatch(rest[0]))
        default:
            return failure("unknown state command: \(word)")
        }
    }

    private static func none(_ rest: [String], _ command: CLICommand) -> Result<CLICommand, UsageError> {
        rest.isEmpty ? .success(command) : failure("too many arguments")
    }

    private static func failure(_ message: String) -> Result<CLICommand, UsageError> {
        .failure(UsageError(message: message))
    }
}

// MARK: - Requests and output

/// What `edgectl` prints, and its exit status. Each element of `stdout` and `stderr` is one line.
public struct CLIOutput: Sendable, Equatable {
    public var stdout: [String]
    public var stderr: [String]
    public var status: Int32

    public init(stdout: [String], stderr: [String], status: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.status = status
    }

    public static let success = CLIOutput(stdout: [], stderr: [], status: 0)

    public init(usageError: UsageError) {
        self.init(stdout: [], stderr: ["edgectl: \(usageError.message)", CLICommand.usage], status: 1)
    }

    /// Exit code 2, as for an app that does not run: no app can answer for this environment.
    public init(homeError: EdgePaths.HomeError) {
        self.init(stdout: [], stderr: ["edgectl: \(homeError.message)"], status: 2)
    }

    public init(clientError: SocketClientError) {
        let message: String
        switch clientError {
        case .notRunning:
            self.init(stdout: [], stderr: ["edgectl: the app does not run"], status: 2)
            return
        case .pathTooLong: message = "the socket path is too long"
        case .timedOut: message = "the app did not answer in time"
        case .closed: message = "the app closed the connection"
        case .system(let code): message = "a system call failed: \(String(cString: strerror(code)))"
        case .badMessage: message = "the app sent a bad message"
        }
        self.init(stdout: [], stderr: ["edgectl: \(message)"], status: 1)
    }

    static func failure(_ message: String) -> CLIOutput {
        CLIOutput(stdout: [], stderr: ["edgectl: \(message)"], status: 1)
    }
}

/// The next step of `edgectl` after the parse: send a request, or finish with no connection.
public enum CLIStep: Sendable, Equatable {
    case send(Request)
    case finish(CLIOutput)
}

extension CLICommand {
    /// Parses any JSON value, also a bare string or number. Empty input is not JSON.
    public static func jsonValue(from data: Data) -> JSONValue? {
        guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else { return nil }
        return try? EdgeJSON.decoder().decode(JSONValue.self, from: data)
    }

    /// The request to send. `publish` reads and checks its value here, before any connection.
    public func step(readStdin: () -> Data) -> CLIStep {
        switch self {
        case .help:
            return .finish(CLIOutput(stdout: [CLICommand.usage], stderr: [], status: 0))
        case .ping:
            return .send(.ping)
        case .publish(let topic, let source, let ttl):
            let data: Data
            switch source {
            case .literal(let text): data = Data(text.utf8)
            case .stdin: data = readStdin()
            }
            // Before the parse, which recurses once for each level. The request object adds one level.
            guard JSONDepth.maximum(in: data) < JSONDepth.limit else { return .finish(.failure("the value is too deep")) }
            guard let value = CLICommand.jsonValue(from: data) else { return .finish(.failure("the value is not JSON")) }
            return .send(.publish(topic: topic, value: value, ttl: ttl))
        case .stateGet(let topic):
            return .send(.get(topic: topic))
        case .stateList(let prefix):
            return .send(.list(prefix: prefix))
        case .stateDelete(let topic):
            return .send(.delete(topic: topic))
        case .stateWatch(let pattern):
            return .send(.subscribe(pattern: pattern))
        case .page(let target):
            var action: [String: JSONValue] = ["kind": .string("page")]
            switch target {
            case .next: action["to"] = .string("next")
            case .previous: action["to"] = .string("previous")
            case .name(let name): action["name"] = .string(name)
            case .index(let index): action["index"] = .number(Double(index))
            }
            return .send(.action(.object(action)))
        case .media(let command):
            return .send(.action(.object(["kind": .string("media"), "command": .string(command.rawValue)])))
        case .reload:
            return .send(.reload)
        case .layoutProblems:
            return .send(.layoutProblems)
        case .claudeHook, .claudeHookPrintSettings, .claudeHookIgnored:
            // `main.swift` runs these forms itself and never gets here.
            return .finish(.success)
        }
    }

    /// The output for the reply to this command's request.
    public func output(for reply: Reply) -> CLIOutput {
        if case .failure(let error) = reply {
            return .failure("\(error.code.rawValue): \(error.message)")
        }
        switch (self, reply) {
        case (.ping, .version), (.ping, .ok):
            return CLIOutput(stdout: ["ok"], stderr: [], status: 0)
        case (.publish, .ok), (.stateDelete, .ok), (.stateWatch, .ok), (.page, .ok), (.media, .ok), (.reload, .ok), (.claudeHook, .ok):
            return .success
        case (.stateGet, .entry(let entry)):
            return CLIOutput(stdout: [CLICommand.json(entry.value)], stderr: [], status: 0)
        case (.layoutProblems, .problems(let problems)):
            return CLIOutput(stdout: problems.map(\.line), stderr: [], status: problems.isEmpty ? 0 : 1)
        case (.stateList, .entries(let entries)):
            let lines = entries.map { "\($0.topic.name)\t\(CLICommand.json($0.value))" }
            return CLIOutput(stdout: lines, stderr: [], status: 0)
        default:
            return .failure("the app sent an unexpected reply")
        }
    }

    /// One line of `state watch` output.
    public static func eventLine(_ change: StateChange) -> String {
        switch change {
        case .set(let entry): "set\t\(entry.topic.name)\t\(json(entry.value))"
        case .removed(let topic): "removed\t\(topic.name)"
        }
    }

    /// The value came from decoded JSON, so it holds no NaN and the encode cannot fail.
    private static func json(_ value: JSONValue) -> String {
        guard let data = try? EdgeJSON.encoder().encode(value) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Claude Code hooks

/// The parts of `edgectl claude-hook` that need no process state.
public enum ClaudeHookCLI {
    /// The hook events that the settings block subscribes to.
    public static let events = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PermissionDenied", "PostToolUse",
        "PostToolUseFailure", "Notification", "Elicitation", "ElicitationResult", "Stop", "StopFailure", "SessionEnd",
    ]

    /// 16 MiB. A larger payload sends nothing.
    public static let maxStdinBytes = 16 * 1_048_576
    /// The socket client timeout.
    public static let timeout: TimeInterval = 0.3
    /// The process ends at this time, whatever it waits for.
    public static let deadline: DispatchTimeInterval = .milliseconds(400)

    /// The `hooks` object for the Claude Code settings, as pretty JSON with sorted keys.
    public static func settingsBlock(executablePath: String) -> String {
        let entry: JSONValue = .object([
            "type": .string("command"),
            // With no binary (during `make app`) the shell would print an error and exit with 127.
            "command": .string(shellQuoted(executablePath) + " claude-hook 2>/dev/null || true"),
            // Claude Code does not wait for an async hook.
            "async": .bool(true),
            "timeout": .number(5),
        ])
        let group: JSONValue = .array([.object(["hooks": .array([entry])])])
        let hooks = Dictionary(uniqueKeysWithValues: events.map { ($0, group) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // The value holds strings, booleans and an integer only, so the encode cannot fail.
        guard let data = try? encoder.encode(JSONValue.object(["hooks": .object(hooks)])) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The text in single quotes for `sh -c`; each `'` becomes `'\''`.
    public static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// An absolute path with no `.` or `..` components. Symlinks stay, so the path is the one the user ran.
    public static func absolutePath(_ path: String, currentDirectory: String) -> String {
        let absolute = path.hasPrefix("/") ? path : currentDirectory + "/" + path
        return URL(filePath: absolute).standardized.path(percentEncoded: false)
    }

    /// The request for one hook payload, or nil to send nothing.
    /// No `JSONValue` of the payload is made, so a large or deep `tool_input` never reaches a recursive decode.
    public static func request(stdin: Data, now: Date, environment: [String: String]) -> Request? {
        guard stdin.count <= maxStdinBytes, let event = ClaudeHookEvent.extract(from: stdin) else { return nil }
        return .claudeHook(event: event, at: now, terminal: terminal(environment: environment))
    }

    /// The bundle identifier of the terminal app when `ClaudeSession.isValidTerminal` accepts it.
    public static func terminal(environment: [String: String]) -> String? {
        guard let value = environment["__CFBundleIdentifier"], ClaudeSession.isValidTerminal(value) else { return nil }
        return value
    }
}
