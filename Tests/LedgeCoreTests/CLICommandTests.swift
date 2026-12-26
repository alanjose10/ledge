import Foundation
import Testing
import LedgeCore

private func parsed(_ arguments: [String]) -> CLICommand? {
    try? CLICommand.parse(arguments).get()
}

private func isUsageError(_ arguments: [String]) -> Bool {
    if case .failure = CLICommand.parse(arguments) { return true }
    return false
}

private func entry(_ name: String, _ value: JSONValue) -> StateEntry {
    StateEntry(topic: Topic(name)!, value: value, updatedAt: Date(timeIntervalSince1970: 0))
}

@Suite struct CLICommandTests {
    // Checks that each command line form gives its command.
    @Test func parsesEachCommand() {
        #expect(parsed(["ping"]) == .ping)
        #expect(parsed(["publish", "a.b", "{\"x\":1}"]) == .publish(topic: "a.b", value: .literal("{\"x\":1}"), ttl: nil))
        #expect(parsed(["publish", "a.b", "-", "--ttl", "600"]) == .publish(topic: "a.b", value: .stdin, ttl: 600))
        #expect(parsed(["publish", "a.b", "-5"]) == .publish(topic: "a.b", value: .literal("-5"), ttl: nil))
        #expect(isUsageError(["--ttl", "5", "publish", "a.b", "1"]))
        #expect(parsed(["state", "get", "a.b"]) == .stateGet("a.b"))
        #expect(parsed(["state", "list"]) == .stateList(nil))
        #expect(parsed(["state", "list", "a."]) == .stateList("a."))
        #expect(parsed(["state", "delete", "a.b"]) == .stateDelete("a.b"))
        #expect(parsed(["state", "watch", "a.*"]) == .stateWatch("a.*"))
        #expect(parsed(["page", "Work"]) == .page(.name("Work")))
        #expect(parsed(["page", "next"]) == .page(.next))
        #expect(parsed(["page", "previous"]) == .page(.previous))
        #expect(parsed(["reload"]) == .reload)
        #expect(parsed(["help"]) == .help)
        #expect(parsed(["--help"]) == .help)
        #expect(parsed(["-h"]) == .help)
        #expect(parsed([]) == .help)
    }

    // Checks the two forms of the version command, and that it takes no argument.
    @Test func parsesVersion() {
        #expect(parsed(["version"]) == .version)
        #expect(parsed(["--version"]) == .version)
        #expect(isUsageError(["version", "x"]))
        #expect(isUsageError(["--version", "x"]))
        #expect(CLICommand.usage.contains("ledgectl version | --version"))
    }

    // Checks that version prints the given line, and ends with no request and no read of stdin.
    @Test func versionFinishesWithTheLine() {
        var didReadStdin = false
        let step = CLICommand.version.step(readStdin: { didReadStdin = true; return Data() }, versionLine: { "Ledge 0.2.0" })
        #expect(step == .finish(CLIOutput(stdout: ["Ledge 0.2.0"], stderr: [], status: 0)))
        #expect(!didReadStdin)
    }

    // Checks that no other command asks for the version line, so only version reads the bundle.
    @Test func otherCommandsDoNotAskForTheVersion() {
        let commands: [CLICommand] = [
            .ping, .help, .reload, .layoutProblems, .stateGet("a.b"), .page(.next), .claudeHook, .claudeHookIgnored,
            .publish(topic: "a.b", value: .literal("1"), ttl: nil),
        ]
        var didAsk = false
        for command in commands {
            _ = command.step(readStdin: { Data() }, versionLine: { didAsk = true; return "" })
        }
        #expect(!didAsk)
    }

    // The CLI no longer accepts or advertises the media commands.
    @Test func retiredMediaCLI() {
        for command in ["toggle", "next", "previous"] {
            #expect(isUsageError(["media", command]))
        }
        #expect(!CLICommand.usage.contains("ledgectl media"))
    }

    // Checks that each bad command line gives a usage error.
    @Test func usageErrors() {
        let bad: [[String]] = [
            ["publish"], ["publish", "a.b"], ["publish", "a.b", "1", "--ttl"], ["publish", "a.b", "1", "--ttl", "x"],
            ["publish", "a.b", "1", "extra"], ["state"], ["state", "get"], ["state", "dance"], ["page"], ["dance"],
            ["publish", "a.b", "1", "--ttl", "0"], ["publish", "a.b", "1", "--ttl", "-3"],
            ["publish", "a.b", "1", "--ttl", "inf"], ["publish", "a.b", "1", "--ttl", "nan"],
            ["publish", "a.b", "1", "--ttl", "5", "--ttl", "6"], ["publish", "a.b", "1", "--other"],
            ["ping", "x"], ["reload", "x"], ["help", "x"], ["page", "a", "b"], ["state", "list", "a", "b"],
            ["publish", "a.b", "1", "--ttl", "315360001"], ["publish", "a.b", "1", "--ttl", "1e19"],
            ["publish", "a.b", "1", "--ttl", "1e300"], ["media"], ["media", "stop"], ["media", "next", "x"],
        ]
        for arguments in bad {
            #expect(isUsageError(arguments), "\(arguments)")
        }
    }

    // Checks that a TTL of 10 years is the largest that ledgectl accepts.
    @Test func ttlBound() {
        #expect(parsed(["publish", "a.b", "1", "--ttl", "315360000"]) == .publish(topic: "a.b", value: .literal("1"), ttl: 315_360_000))
    }

    // Checks that ledgectl refuses a value too deep for a request before it connects; the request object is one level.
    @Test func deepValueFinishes() {
        let nested = { (depth: Int) in Data((String(repeating: "[", count: depth) + String(repeating: "]", count: depth)).utf8) }
        let tooDeep = CLIOutput(stdout: [], stderr: ["ledgectl: the value is too deep"], status: 1)
        guard case .send(.publish(_, let value, _)) = CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { nested(31) }) else {
            Issue.record("a value of 31 levels did not give a request")
            return
        }
        #expect(JSONDepth.maximum(of: value) == 31)
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { nested(32) }) == .finish(tooDeep))
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { nested(400) }) == .finish(tooDeep))
        #expect(CLICommand.publish(topic: "a.b", value: .literal(String(decoding: nested(400), as: UTF8.self)), ttl: nil)
            .step(readStdin: { Data() }) == .finish(tooDeep))
        // A UTF-16 value is refused before the parse: the scanner reads UTF-8 only.
        let wide = String(decoding: nested(400), as: UTF8.self).data(using: .utf16LittleEndian) ?? Data()
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { wide }) == .finish(tooDeep))
    }

    // Checks the value check of publish: any JSON value passes, other text and empty input fail.
    @Test func parsesPublishValues() {
        #expect(CLICommand.jsonValue(from: Data("{\"x\":1}".utf8)) == .object(["x": .number(1)]))
        #expect(CLICommand.jsonValue(from: Data("\"text\"".utf8)) == .string("text"))
        #expect(CLICommand.jsonValue(from: Data("42\n".utf8)) == .number(42))
        #expect(CLICommand.jsonValue(from: Data("null".utf8)) == .null)
        #expect(CLICommand.jsonValue(from: Data("nope".utf8)) == nil)
        #expect(CLICommand.jsonValue(from: Data("{\"x\":".utf8)) == nil)
        #expect(CLICommand.jsonValue(from: Data()) == nil)
    }

    // Checks the request that each command sends.
    @Test func buildsRequests() {
        let noInput: () -> Data = { Data() }
        #expect(CLICommand.ping.step(readStdin: noInput) == .send(.ping))
        #expect(CLICommand.publish(topic: "a.b", value: .literal("[1]"), ttl: 5).step(readStdin: noInput)
            == .send(.publish(topic: "a.b", value: .array([.number(1)]), ttl: 5)))
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { Data("true".utf8) })
            == .send(.publish(topic: "a.b", value: .bool(true), ttl: nil)))
        #expect(CLICommand.stateGet("a.b").step(readStdin: noInput) == .send(.get(topic: "a.b")))
        #expect(CLICommand.stateList(nil).step(readStdin: noInput) == .send(.list(prefix: nil)))
        #expect(CLICommand.stateList("a.").step(readStdin: noInput) == .send(.list(prefix: "a.")))
        #expect(CLICommand.stateDelete("a.b").step(readStdin: noInput) == .send(.delete(topic: "a.b")))
        #expect(CLICommand.stateWatch("a.*").step(readStdin: noInput) == .send(.subscribe(pattern: "a.*")))
        #expect(CLICommand.page(.next).step(readStdin: noInput)
            == .send(.action(.object(["kind": .string("page"), "to": .string("next")]))))
        #expect(CLICommand.page(.previous).step(readStdin: noInput)
            == .send(.action(.object(["kind": .string("page"), "to": .string("previous")]))))
        #expect(CLICommand.page(.name("Work")).step(readStdin: noInput)
            == .send(.action(.object(["kind": .string("page"), "name": .string("Work")]))))
        #expect(CLICommand.reload.step(readStdin: noInput) == .send(.reload))
        #expect(CLICommand.help.step(readStdin: noInput) == .finish(CLIOutput(stdout: [CLICommand.usage], stderr: [], status: 0)))
    }

    // Checks that a bad publish value stops before a request, and that the error text does not hold the value.
    @Test func badPublishValueFinishes() {
        let notJSON = CLIOutput(stdout: [], stderr: ["ledgectl: the value is not JSON"], status: 1)
        #expect(CLICommand.publish(topic: "a.b", value: .literal("secret"), ttl: nil).step(readStdin: { Data() }) == .finish(notJSON))
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { Data() }) == .finish(notJSON))
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).step(readStdin: { Data("secret".utf8) }) == .finish(notJSON))
    }

    // Checks the output of each command for its reply.
    @Test func formatsReplies() {
        let silent = CLIOutput(stdout: [], stderr: [], status: 0)
        #expect(CLICommand.ping.output(for: .version(1)) == CLIOutput(stdout: ["ok"], stderr: [], status: 0))
        #expect(CLICommand.publish(topic: "a.b", value: .stdin, ttl: nil).output(for: .ok) == silent)
        #expect(CLICommand.stateDelete("a.b").output(for: .ok) == silent)
        #expect(CLICommand.page(.next).output(for: .ok) == silent)
        #expect(CLICommand.reload.output(for: .ok) == silent)
        #expect(CLICommand.stateWatch("a.*").output(for: .ok) == silent)

        let value = JSONValue.object(["state": .string("running"), "label": .string("api tests")])
        #expect(CLICommand.stateGet("a.b").output(for: .entry(entry("a.b", value)))
            == CLIOutput(stdout: [#"{"label":"api tests","state":"running"}"#], stderr: [], status: 0))
        #expect(CLICommand.stateList(nil).output(for: .entries([entry("a.x", .number(1)), entry("a.y", .string("t"))]))
            == CLIOutput(stdout: ["a.x\t1", "a.y\t\"t\""], stderr: [], status: 0))
        #expect(CLICommand.stateList(nil).output(for: .entries([])) == silent)

        // An error reply gives its code and message on stderr and status 1.
        #expect(CLICommand.stateGet("a.b").output(for: .failure(ProtocolError(code: .notFound, message: "topic not found")))
            == CLIOutput(stdout: [], stderr: ["ledgectl: not_found: topic not found"], status: 1))
        // A reply of the wrong kind is an error.
        #expect(CLICommand.stateGet("a.b").output(for: .ok).status == 1)
        #expect(CLICommand.ping.output(for: .entries([])).status == 1)
    }

    // Checks the line for each watch event.
    @Test func formatsEvents() {
        #expect(CLICommand.eventLine(.set(entry("a.x", .number(1)))) == "set\ta.x\t1")
        #expect(CLICommand.eventLine(.set(entry("a.x", .object(["b": .null, "a": .bool(true)])))) == "set\ta.x\t{\"a\":true,\"b\":null}")
        #expect(CLICommand.eventLine(.removed(Topic("a.x")!)) == "removed\ta.x")
    }

    // Checks the usage error and the client error outputs and their exit codes.
    @Test func formatsErrors() {
        #expect(CLIOutput(usageError: UsageError(message: "unknown command"))
            == CLIOutput(stdout: [], stderr: ["ledgectl: unknown command", CLICommand.usage], status: 1))
        #expect(CLIOutput(clientError: .notRunning) == CLIOutput(stdout: [], stderr: ["ledgectl: the app does not run"], status: 2))
        let others: [SocketClientError] = [.pathTooLong, .timedOut, .closed, .system(EACCES), .badMessage("x")]
        for error in others {
            let output = CLIOutput(clientError: error)
            #expect(output.status == 1)
            #expect(output.stdout.isEmpty)
            #expect(output.stderr.count == 1)
            #expect(output.stderr.first?.hasPrefix("ledgectl: ") == true)
        }
    }

    // Checks the forms of claude-hook: one form runs, and every other form is ignored with no usage error.
    @Test func parsesClaudeHook() {
        #expect(parsed(["claude-hook"]) == .claudeHook)
        for arguments in [["claude-hook", "x"], ["claude-hook", "--print-settings"], ["claude-hook", "--help"]] {
            #expect(parsed(arguments) == .claudeHookIgnored, "\(arguments)")
        }
        #expect(CLICommand.usage.contains("ledgectl claude-hook\n"))
        #expect(!CLICommand.usage.contains("--print-settings"))
    }

    // Checks the plugin hooks file: one group for each of the 13 events, and each group runs the plugin command.
    @Test func pluginHooksShape() throws {
        #expect(ClaudeHookCLI.events == [
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PermissionDenied", "PostToolUse",
            "PostToolUseFailure", "Notification", "Elicitation", "ElicitationResult", "Stop", "StopFailure", "SessionEnd",
        ])
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: repositoryFile("claude-plugin/hooks/hooks.json")))
        guard case .object(let root) = json, case .object(let hooks)? = root["hooks"] else {
            Issue.record("the file has no hooks object")
            return
        }
        #expect(Array(root.keys) == ["hooks"])
        #expect(Set(hooks.keys) == Set(ClaudeHookCLI.events))
        // The command finds the dev link first, then a Homebrew link, then the inherited PATH.
        // A hook whose binary is absent (during `make app`) must still exit with 0 and print nothing.
        #expect(ClaudeHookCLI.pluginCommand
            == #"PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" ledgectl claude-hook 2>/dev/null || true"#)
        let group: JSONValue = .array([.object(["hooks": .array([.object([
            "type": .string("command"), "command": .string(ClaudeHookCLI.pluginCommand),
            "async": .bool(true), "timeout": .number(5),
        ])])])])
        for (name, value) in hooks {
            #expect(value == group, "\(name)")
        }
    }

    // Checks that the marketplace in the repository root lists the plugin under its own name.
    @Test func pluginMarketplace() throws {
        let decode = { (path: String) in try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: repositoryFile(path))) }
        let marketplace = try decode(".claude-plugin/marketplace.json")
        let plugin = try decode("claude-plugin/.claude-plugin/plugin.json")
        #expect(marketplace["name"] == .string("ledge"))
        #expect(plugin["name"] == .string("ledge"))
        guard case .array(let entries)? = marketplace["plugins"] else {
            Issue.record("the marketplace has no plugins list")
            return
        }
        #expect(entries.count == 1)
        #expect(entries.first?["name"] == .string("ledge"))
        #expect(entries.first?["source"] == .string("./claude-plugin"))
    }

    // Checks that a large and deep payload gives a small request: only the known fields reach the request.
    @Test func requestFromPayload() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let request = await Task {
            let deep = String(repeating: "[", count: 400) + String(repeating: "]", count: 400)
            let payload = #"{"session_id":"abc","hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"/Users/example/proj","tool_input":"#
                + deep + #","tool_response":""# + String(repeating: "x", count: 3_000_000) + #""}"#
            return ClaudeHookCLI.request(stdin: Data(payload.utf8), now: now, environment: [:])
        }.value
        let expected = ClaudeHookEvent(sessionID: "abc", cwd: "/Users/example/proj", eventName: "PostToolUse", toolName: "Bash")
        #expect(request == .claudeHook(event: expected, at: now, terminal: nil))
        if let request {
            #expect(WireCodec.encode(request, id: .number(1)).count < 2048)
        }
    }

    // Checks that input that is not a hook payload, or is above 16 MiB, gives no request.
    @Test func requestRejectsBadInput() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let bad = ["", "nope", "[]", #"{"hook_event_name":"Stop"}"#, #"{"session_id":5,"hook_event_name":"Stop"}"#]
        for text in bad {
            #expect(ClaudeHookCLI.request(stdin: Data(text.utf8), now: now, environment: [:]) == nil, "\(text)")
        }
        let valid = Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8)
        #expect(ClaudeHookCLI.request(stdin: valid, now: now, environment: [:]) != nil)
        // The same payload with trailing spaces is still JSON, but above the limit.
        var padded = valid
        padded.append(Data(repeating: 0x20, count: ClaudeHookCLI.maxStdinBytes + 1 - valid.count))
        #expect(ClaudeHookCLI.request(stdin: padded, now: now, environment: [:]) == nil)
    }

    // Checks the terminal: a bundle identifier of 1 to 255 characters of A-Za-z0-9.- is kept, all else dropped.
    @Test func terminalFromEnvironment() {
        let key = "__CFBundleIdentifier"
        #expect(ClaudeHookCLI.terminal(environment: [key: "com.mitchellh.ghostty"]) == "com.mitchellh.ghostty")
        #expect(ClaudeHookCLI.terminal(environment: [key: "com.Apple-Terminal.2"]) == "com.Apple-Terminal.2")
        #expect(ClaudeHookCLI.terminal(environment: [key: String(repeating: "a", count: 255)]) == String(repeating: "a", count: 255))
        let combining = "a" + String(repeating: "\u{0301}", count: 300)
        for bad in ["bad id!", "", String(repeating: "a", count: 256), "com.example_term", "com.é", combining] {
            #expect(ClaudeHookCLI.terminal(environment: [key: bad]) == nil, "\(bad)")
        }
        #expect(ClaudeHookCLI.terminal(environment: [:]) == nil)
        let payload = Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8)
        let now = Date(timeIntervalSince1970: 1)
        #expect(ClaudeHookCLI.request(stdin: payload, now: now, environment: [key: "com.mitchellh.ghostty"])
            == .claudeHook(event: ClaudeHookEvent(sessionID: "s", eventName: "Stop"), at: now, terminal: "com.mitchellh.ghostty"))
    }

    // Checks that the lookup runs only for a tmux environment and that the request carries a valid name.
    @Test func tmuxFromEnvironment() {
        let payload = Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8)
        let now = Date(timeIntervalSince1970: 1)
        let event = ClaudeHookEvent(sessionID: "s", eventName: "Stop")
        let inTmux = ["TMUX": "/tmp/tmux-501/default,1,0", "TMUX_PANE": "%7"]
        var panes: [String] = []
        let request = ClaudeHookCLI.request(stdin: payload, now: now, environment: inTmux) { pane in
            panes.append(pane)
            return "work\n"
        }
        #expect(panes == ["%7"])
        #expect(request == .claudeHook(event: event, at: now, terminal: nil, tmux: "work"))

        for environment in [[:], ["TMUX": "x"], ["TMUX_PANE": "%7"], ["TMUX": "", "TMUX_PANE": "%7"],
                            ["TMUX": "x", "TMUX_PANE": "-t"], ["TMUX": "x", "TMUX_PANE": "%7 "], ["TMUX": "x", "TMUX_PANE": "%"]] {
            var called = false
            let result = ClaudeHookCLI.request(stdin: payload, now: now, environment: environment) { _ in called = true; return "w" }
            #expect(!called, "\(environment)")
            #expect(result == .claudeHook(event: event, at: now, terminal: nil, tmux: nil))
        }
        for output in [nil, "", "\n", "a\nb"] {
            let result = ClaudeHookCLI.request(stdin: payload, now: now, environment: inTmux) { _ in output }
            #expect(result == .claudeHook(event: event, at: now, terminal: nil, tmux: nil), "\(String(describing: output))")
        }
        let cut = ClaudeHookCLI.request(stdin: payload, now: now, environment: inTmux) { _ in String(repeating: "x", count: 65) + "\n" }
        #expect(cut == .claudeHook(event: event, at: now, terminal: nil, tmux: String(repeating: "x", count: 64)))
        var untouched = false
        _ = ClaudeHookCLI.request(stdin: Data("nope".utf8), now: now, environment: inTmux) { _ in untouched = true; return "w" }
        #expect(!untouched)
    }

    // Checks the tmux program search: the PATH folders first, then the fixed folders, with no relative folder.
    @Test func tmuxCandidates() {
        #expect(ClaudeHookCLI.tmuxExecutableCandidates(path: nil)
            == ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"])
        #expect(ClaudeHookCLI.tmuxExecutableCandidates(path: "/x/bin::rel/bin:/usr/local/bin")
            == ["/x/bin/tmux", "/usr/local/bin/tmux", "/opt/homebrew/bin/tmux", "/usr/bin/tmux"])
    }

    // Checks the socket path: the environment wins, an empty value counts as not set.
    @Test func socketPathFromEnvironment() throws {
        let home = LedgePaths.configDirectory
        let fallback = home.appending(path: "ledge.sock").path(percentEncoded: false)
        #expect(home.path(percentEncoded: false) == NSHomeDirectory() + "/.config/ledge/")
        #expect(LedgePaths.socketPath(environment: [:], home: home, shortFolder: "/s") == fallback)
        #expect(LedgePaths.socketPath(environment: ["LEDGE_SOCKET": ""], home: home, shortFolder: "/s") == fallback)
        #expect(LedgePaths.socketPath(environment: ["LEDGE_SOCKET": "/tmp/x/ledge.sock"], home: home, shortFolder: "/s")
            == "/tmp/x/ledge.sock")
        // With no variable set, ledgectl uses the default folder as before.
        #expect(try LedgePaths.clientSocketPath(environment: [:]).get() == fallback)
        #expect(LedgePaths.clientSocketPath(environment: ["LEDGE_HOME": "x"]) == .failure(.notAbsolute))
    }

    // Checks the parse of layout problems.
    @Test func parsesLayoutProblems() {
        #expect(parsed(["layout", "problems"]) == .layoutProblems)
        #expect(isUsageError(["layout"]))
        #expect(isUsageError(["layout", "other"]))
        #expect(isUsageError(["layout", "problems", "extra"]))
        #expect(CLICommand.layoutProblems.step(readStdin: { Data() }) == .send(.layoutProblems))
        #expect(CLICommand.usage.contains("ledgectl layout problems"))
    }

    // Checks that layout problems exits with 0 and no output for no problems, and with 1 and one line each else.
    @Test func layoutProblemsOutput() {
        #expect(CLICommand.layoutProblems.output(for: .problems([])) == CLIOutput(stdout: [], stderr: [], status: 0))
        let problems = [
            LayoutProblem(code: .unsupportedSize, widgetID: "w1", page: 0),
            LayoutProblem(code: .fileNotValid),
        ]
        #expect(CLICommand.layoutProblems.output(for: .problems(problems))
            == CLIOutput(stdout: ["w1\t0\tunsupported-size", "-\t-\tfile-not-valid"], stderr: [], status: 1))
        // Another reply is an error.
        #expect(CLICommand.layoutProblems.output(for: .ok).status == 1)
        #expect(CLICommand.ping.output(for: .problems([])).status == 1)
    }

    // Checks that a bad home gives exit code 2 and a fixed message.
    @Test func homeErrorOutput() {
        let output = CLIOutput(homeError: .notAbsolute)
        #expect(output.status == 2)
        #expect(output.stdout.isEmpty)
        #expect(output.stderr == ["ledgectl: LEDGE_HOME is not an absolute path"])
    }
}

/// A file of the repository, found from the path of this source file.
private func repositoryFile(_ path: String, from source: String = #filePath) -> URL {
    URL(filePath: source).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: path)
}
