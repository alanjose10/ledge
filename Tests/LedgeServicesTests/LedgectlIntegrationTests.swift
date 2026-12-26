import Darwin
import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

private final class Token {}

private struct LedgectlError: Error, CustomStringConvertible {
    var description: String
}

private struct Finished {
    var status: Int32
    var stdout: String
    var stderr: String
}

/// The stdin of a `ledgectl` process.
private enum Input {
    case none
    case text(String)
    /// A pipe whose write end the test holds open.
    case pipe(Pipe)
}

/// A running `ledgectl` process. Its output goes to files, so a full pipe never blocks it.
private final class Ledgectl: @unchecked Sendable {
    static let timeLimit: TimeInterval = 10

    private let process = Process()
    private let exited = DispatchSemaphore(value: 0)
    private let stdoutURL: URL
    private let stderrURL: URL

    /// The binary that `swift build` made, next to the test bundle.
    static let builtBinary = Bundle(for: Token.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ledgectl")

    /// The environment holds `LEDGE_SOCKET`, if not nil, and `extraEnvironment` only.
    /// `binary` is a copy of the built binary or a link to it. Without it, the built binary runs.
    init(
        _ arguments: [String], socket: String?, folder: String, input: Input = .none,
        extraEnvironment: [String: String] = [:], binary: URL = Ledgectl.builtBinary
    ) throws {
        guard FileManager.default.isExecutableFile(atPath: binary.path(percentEncoded: false)) else {
            throw LedgectlError(description: "ledgectl is not at \(binary.path(percentEncoded: false)); run swift build first")
        }
        let name = URL(filePath: folder).appending(path: UUID().uuidString)
        stdoutURL = name.appendingPathExtension("out")
        stderrURL = name.appendingPathExtension("err")
        FileManager.default.createFile(atPath: stdoutURL.path(percentEncoded: false), contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path(percentEncoded: false), contents: nil)
        process.executableURL = binary
        process.arguments = arguments
        var environment = extraEnvironment
        if let socket { environment["LEDGE_SOCKET"] = socket }
        process.environment = environment
        process.standardOutput = try FileHandle(forWritingTo: stdoutURL)
        process.standardError = try FileHandle(forWritingTo: stderrURL)
        // Text goes through a file and not a pipe: a write to a pipe of a process that exited would raise SIGPIPE here.
        switch input {
        case .none:
            process.standardInput = FileHandle.nullDevice
        case .text(let stdin):
            let stdinURL = name.appendingPathExtension("in")
            try Data(stdin.utf8).write(to: stdinURL)
            process.standardInput = try FileHandle(forReadingFrom: stdinURL)
        case .pipe(let pipe):
            process.standardInput = pipe
        }
        let exited = self.exited
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
    }

    var stdout: String { (try? String(contentsOf: stdoutURL, encoding: .utf8)) ?? "" }

    /// Waits for the exit. A process that runs past the time limit is stopped, and the wait throws.
    func wait() throws -> Finished {
        if exited.wait(timeout: .now() + Ledgectl.timeLimit) == .timedOut {
            process.terminate()
            throw LedgectlError(description: "ledgectl ran longer than \(Int(Ledgectl.timeLimit)) s")
        }
        process.waitUntilExit()
        return Finished(
            status: process.terminationStatus,
            stdout: stdout,
            stderr: (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? "")
    }

    /// Waits until stdout holds `line` as a full line, for at most the time limit.
    func waitForLine(_ line: String) -> Bool {
        waitUntilBlocking(timeout: .seconds(Ledgectl.timeLimit), poll: .milliseconds(20)) {
            stdout.split(separator: "\n", omittingEmptySubsequences: false).contains(Substring(line))
        }
    }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        process.waitUntilExit()
    }
}

/// A server on a new temporary socket, with a fake workspace and fake pages.
private final class Fixture {
    let folder: String
    let socket: String
    let store = StateStore()
    let pages = RecordingPages()
    /// Set when `ledgectl` finds the socket through `LEDGE_HOME` and not through `LEDGE_SOCKET`.
    let home: String?
    private let server: SocketServer

    /// With `homeName`, the socket goes where the app puts it for the home `<folder>/<homeName>`.
    init(homeName: String? = nil, layoutProblems: [LayoutProblem]? = nil) throws {
        folder = try makeTemporaryDirectory()
        if let homeName {
            let home = folder + "/" + homeName
            try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: false)
            self.home = home
            socket = LedgePaths.socketPath(home: URL(filePath: home, directoryHint: .isDirectory), shortFolder: LedgePaths.userTemporaryFolder)
        } else {
            home = nil
            socket = folder + "/ledge.sock"
        }
        let pages = self.pages
        let runner = ActionRunner(workspace: RecordingWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { pages })
        let claude = ClaudeSessionService(store: store)
        let handler = if let layoutProblems {
            LedgeRequestHandler(store: store, runner: runner, reload: {}, claude: claude, layoutProblems: { layoutProblems })
        } else {
            LedgeRequestHandler(store: store, runner: runner, reload: {}, claude: claude)
        }
        server = SocketServer(path: socket, handler: handler)
        try server.start()
    }

    func stopServer() {
        server.stop()
    }

    func stop() {
        server.stop()
        try? FileManager.default.removeItem(atPath: folder)
    }

    func start(_ arguments: [String], stdin: String? = nil, extraEnvironment: [String: String] = [:]) throws -> Ledgectl {
        var environment = extraEnvironment
        if let home { environment[LedgePaths.homeEnvironmentKey] = home }
        return try Ledgectl(
            arguments, socket: home == nil ? socket : nil, folder: folder, input: stdin.map(Input.text) ?? .none,
            extraEnvironment: environment)
    }

    func run(_ arguments: [String], stdin: String? = nil, extraEnvironment: [String: String] = [:]) throws -> Finished {
        try start(arguments, stdin: stdin, extraEnvironment: extraEnvironment).wait()
    }
}

@Suite(.serialized) struct LedgectlIntegrationTests {
    // Checks publish then get through the real binary.
    @Test func publishThenGet() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // Publish exits with 0 and prints nothing.
        let publish = try fixture.run(["publish", "ci.build", #"{"state":"running","label":"api tests"}"#])
        #expect(publish.status == 0)
        #expect(publish.stdout.isEmpty)
        #expect(publish.stderr.isEmpty)

        // Get prints the value as one line of JSON with sorted keys.
        let get = try fixture.run(["state", "get", "ci.build"])
        #expect(get.status == 0)
        #expect(get.stdout == #"{"label":"api tests","state":"running"}"# + "\n")

        // Ping prints ok.
        let ping = try fixture.run(["ping"])
        #expect(ping.status == 0)
        #expect(ping.stdout == "ok\n")
    }

    // Checks a value from stdin and a TTL.
    @Test func publishFromStdinWithTTL() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // The value comes from stdin, and the TTL gives the entry an expiry.
        let publish = try fixture.run(["publish", "a.b", "-", "--ttl", "600"], stdin: #"{"n": 3}"# + "\n")
        #expect(publish.status == 0)
        let entry = await fixture.store.get(Topic("a.b")!)
        #expect(entry?.value == .object(["n": .number(3)]))
        #expect(entry?.expiresAt != nil)

        // Empty stdin is not JSON.
        let empty = try fixture.run(["publish", "a.c", "-"], stdin: "")
        #expect(empty.status == 1)
        #expect(empty.stderr == "ledgectl: the value is not JSON\n")
    }

    // Checks list and delete.
    @Test func listAndDelete() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        #expect(try fixture.run(["publish", "a.x", "1"]).status == 0)
        #expect(try fixture.run(["publish", "a.y", "2"]).status == 0)
        #expect(try fixture.run(["publish", "b.z", "3"]).status == 0)

        // List with a prefix prints one line for each entry: topic, tab, value.
        let list = try fixture.run(["state", "list", "a."])
        #expect(list.status == 0)
        #expect(list.stdout == "a.x\t1\na.y\t2\n")

        // Delete exits with 0 and prints nothing.
        let delete = try fixture.run(["state", "delete", "a.x"])
        #expect(delete.status == 0)
        #expect(delete.stdout.isEmpty)

        // A second delete gets not_found and exits with 1.
        let again = try fixture.run(["state", "delete", "a.x"])
        #expect(again.status == 1)
        #expect(again.stderr.contains("not_found"))
    }

    // Checks watch.
    @Test func watchPrintsChanges() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        #expect(try fixture.run(["publish", "a.x", "1"]).status == 0)

        let watch = try fixture.start(["state", "watch", "a.*"])
        defer { watch.terminate() }

        // A new subscription gets each current entry, so the set line shows with no new publish.
        #expect(watch.waitForLine("set\ta.x\t1"))

        // The set line proves the subscription is live, so a delete now gives a removed line.
        #expect(try fixture.run(["state", "delete", "a.x"]).status == 0)
        #expect(watch.waitForLine("removed\ta.x"))

        // A server that closes the connection ends the watch with exit 0.
        fixture.stopServer()
        #expect(try watch.wait().status == 0)
    }

    // Checks error replies and bad input.
    @Test func errorsExitWithOne() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // A core topic is read-only.
        let reserved = try fixture.run(["publish", "core.x", "1"])
        #expect(reserved.status == 1)
        #expect(reserved.stderr.contains("reserved_topic"))

        // A claude topic is read-only too: only claude-hook writes it.
        let claude = try fixture.run(["publish", "claude.session.x", "1"])
        #expect(claude.status == 1)
        #expect(claude.stderr.contains("reserved_topic"))
        let claudeDelete = try fixture.run(["state", "delete", "claude.other"])
        #expect(claudeDelete.status == 1)
        #expect(claudeDelete.stderr.contains("reserved_topic"))

        // A value that is not JSON fails before any connection: with no server it still exits with 1, not 2.
        let missing = try Ledgectl(["publish", "a.b", "nope"], socket: fixture.folder + "/absent.sock", folder: fixture.folder).wait()
        #expect(missing.status == 1)
        #expect(missing.stderr == "ledgectl: the value is not JSON\n")

        // An upper case topic is not valid.
        let invalid = try fixture.run(["publish", "A.b", "1"])
        #expect(invalid.status == 1)
        #expect(invalid.stderr.contains("invalid_topic"))

        // A usage error prints the message and the usage text.
        let usage = try fixture.run(["dance"])
        #expect(usage.status == 1)
        #expect(usage.stderr.hasPrefix("ledgectl: "))
        #expect(usage.stderr.contains("ledgectl state watch <pattern>"))
    }

    // Checks a publish line above 1 MiB (spec §13).
    @Test func oversizePublishGivesTooLarge() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // The value is 1.1 MB of JSON text from stdin, so its request line is above the limit.
        let value = "\"" + String(repeating: "x", count: 1_100_000) + "\""
        let publish = try fixture.run(["publish", "big.value", "-"], stdin: value)
        #expect(publish.status == 1)
        #expect(publish.stderr.hasPrefix("ledgectl: too_large"))

        // The server still runs.
        #expect(try fixture.run(["ping"]).stdout == "ok\n")
    }

    // Checks the exit code when no server runs.
    @Test func noServerExitsWithTwo() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }

        let start = Date()
        let result = try Ledgectl(["ping"], socket: folder + "/absent.sock", folder: folder).wait()
        #expect(result.status == 2)
        #expect(result.stderr == "ledgectl: the app does not run\n")
        #expect(Date().timeIntervalSince(start) < 1)
    }

    // Checks that version needs no app and no socket: the built binary has no bundle, so it prints the fixed line.
    @Test func versionWithNoBundle() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }

        for form in ["version", "--version"] {
            let result = try Ledgectl([form], socket: nil, folder: folder).wait()
            #expect(result.status == 0)
            #expect(result.stdout == "Ledge (unknown version)\n")
            #expect(result.stderr.isEmpty)
        }
    }

    // Checks the version of a binary in an app bundle, also through the links that Homebrew and `make install` make.
    @Test func versionOfABundleThroughLinks() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let files = FileManager.default
        let contents = folder + "/apps/Ledge.app/Contents"
        let binary = contents + "/MacOS/ledgectl"
        try files.createDirectory(atPath: contents + "/MacOS", withIntermediateDirectories: true)
        try files.createDirectory(atPath: folder + "/bin", withIntermediateDirectories: true)
        try files.copyItem(atPath: Ledgectl.builtBinary.path(percentEncoded: false), toPath: binary)
        // An absolute link, a relative link, and a link to a link.
        try files.createSymbolicLink(atPath: folder + "/bin/ledgectl", withDestinationPath: binary)
        try files.createSymbolicLink(
            atPath: folder + "/bin/relative", withDestinationPath: "../apps/Ledge.app/Contents/MacOS/ledgectl")
        try files.createSymbolicLink(atPath: folder + "/bin/chain", withDestinationPath: "ledgectl")
        let paths = [binary, folder + "/bin/ledgectl", folder + "/bin/relative", folder + "/bin/chain"]

        func write(version: String, build: String) throws {
            let info = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: URL(filePath: contents + "/Info.plist"))
        }

        // A release bundle: the build number is the version.
        try write(version: "3.4.5", build: "3.4.5")
        for path in paths {
            let result = try Ledgectl(["version"], socket: nil, folder: folder, binary: URL(filePath: path)).wait()
            #expect(result.status == 0, "\(path)")
            #expect(result.stdout == "Ledge 3.4.5\n", "\(path)")
            #expect(result.stderr.isEmpty, "\(path)")
        }

        // A source build: the build number of Resources/Info.plist.
        try write(version: "3.4.5", build: "1")
        for path in paths {
            let result = try Ledgectl(["version"], socket: nil, folder: folder, binary: URL(filePath: path)).wait()
            #expect(result.stdout == "Ledge 3.4.5 (source build)\n", "\(path)")
        }
    }

    // Checks the page command.
    @Test func pageRuns() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // The reserved word next sends a page target.
        #expect(try fixture.run(["page", "next"]).status == 0)
        // Any other word is a page name.
        #expect(try fixture.run(["page", "Work"]).status == 0)
        let pages = fixture.pages
        #expect(await MainActor.run { pages.targets } == [.next, .name("Work")])
    }

    // The binary rejects a retired command before it tries to connect to Ledge.
    @Test func retiredMediaCommand() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }

        // A missing socket would give status 2 if the CLI still sent the command.
        let result = try Ledgectl(["media", "next"], socket: folder + "/absent.sock", folder: folder).wait()
        #expect(result.status == 1)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.contains("unknown command: media"))
    }

    // Checks two publishers at the same instant (Review Focus 1).
    @Test func concurrentPublishers() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // Start all 20 processes first, then wait for each.
        let running = try (0..<20).map { try fixture.start(["publish", "c.t\($0)", "\($0)"]) }
        let results = try running.map { try $0.wait() }
        #expect(results.allSatisfy { $0.status == 0 })

        // The list has all 20 entries.
        let list = try fixture.run(["state", "list", "c."])
        #expect(list.status == 0)
        #expect(list.stdout.split(separator: "\n").count == 20)
    }

    // Checks one hook through the real binary.
    @Test func claudeHookPublishes() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // A SessionStart payload exits with 0 and prints nothing.
        let payload = #"{"session_id":"Hook-1","transcript_path":"/Users/example/t.jsonl","cwd":"/Users/example/code/proj","#
            + #""permission_mode":"default","hook_event_name":"SessionStart","source":"startup"}"#
        let hook = try fixture.run(["claude-hook"], stdin: payload, extraEnvironment: ["__CFBundleIdentifier": "com.example.term"])
        #expect(hook.status == 0)
        #expect(hook.stdout.isEmpty)
        #expect(hook.stderr.isEmpty)

        // The reply comes after the store update, so the topic exists when the process has exited.
        let session = try #require(await fixture.store.get(Topic("claude.session.hook-1")!)).value.decode(ClaudeSession.self)
        #expect(session.state == .idle)
        #expect(session.project == "proj")
        #expect(session.terminal == "com.example.term")
    }

    // Checks that ledgectl removes a session row that stays, for example after a crash of Claude Code.
    @Test func stateDeleteRemovesSessionRow() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // A hook makes the row.
        let payload = #"{"session_id":"Hook-2","hook_event_name":"UserPromptSubmit"}"#
        #expect(try fixture.run(["claude-hook"], stdin: payload).status == 0)
        #expect(await fixture.store.get(Topic("claude.session.hook-2")!) != nil)

        // state delete removes it, and a second delete gives not_found.
        let delete = try fixture.run(["state", "delete", "claude.session.hook-2"])
        #expect(delete.status == 0)
        #expect(await fixture.store.get(Topic("claude.session.hook-2")!) == nil)
        let again = try fixture.run(["state", "delete", "claude.session.hook-2"])
        #expect(again.status == 1)
        #expect(again.stderr.contains("not_found"))

        // A publish to a row stays refused.
        let publish = try fixture.run(["publish", "claude.session.hook-2", "1"])
        #expect(publish.status == 1)
        #expect(publish.stderr.contains("reserved_topic"))
    }

    // Checks a hook with no server (Review Focus 4).
    @Test func claudeHookWithNoServerIsSilent() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }

        // The time includes the process launch, so the median of 5 runs is below 500 ms and each run below 2 s.
        let payload = #"{"session_id":"s","hook_event_name":"Stop"}"#
        var durations: [TimeInterval] = []
        for _ in 0..<5 {
            let start = Date()
            let result = try Ledgectl(["claude-hook"], socket: folder + "/absent.sock", folder: folder, input: .text(payload)).wait()
            let duration = Date().timeIntervalSince(start)
            durations.append(duration)
            #expect(duration < 2)
            #expect(result.status == 0)
            #expect(result.stdout.isEmpty)
            #expect(result.stderr.isEmpty)
        }
        #expect(durations.sorted()[2] < 0.5, "\(durations)")
    }

    // Checks bad stdin and bad arguments.
    @Test func claudeHookBadInputIsSilent() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        // Stdin that is not JSON exits with 0, prints nothing and writes nothing.
        let notJSON = try fixture.run(["claude-hook"], stdin: "nope")
        #expect(notJSON.status == 0)
        #expect(notJSON.stdout.isEmpty)
        #expect(notJSON.stderr.isEmpty)
        #expect(await fixture.store.snapshot().isEmpty)

        // Every other argument form exits with 0 and prints nothing, also with a valid payload.
        let payload = #"{"session_id":"s","hook_event_name":"Stop"}"#
        for arguments in [["claude-hook", "x"], ["claude-hook", "--print-settings"], ["claude-hook", "--help"]] {
            let result = try fixture.run(arguments, stdin: payload)
            #expect(result.status == 0, "\(arguments)")
            #expect(result.stdout.isEmpty, "\(arguments)")
            #expect(result.stderr.isEmpty, "\(arguments)")
        }
        #expect(await fixture.store.snapshot().isEmpty)
    }

    // Checks the deadline: a stdin that never closes does not keep the process.
    @Test func claudeHookWithOpenStdinEnds() throws {
        let fixture = try Fixture()
        defer { fixture.stop() }

        let pipe = Pipe()
        let start = Date()
        let hook = try Ledgectl(["claude-hook"], socket: fixture.socket, folder: fixture.folder, input: .pipe(pipe))
        let result = try hook.wait()
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(result.status == 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
        // The write end stays open until the process has exited.
        try pipe.fileHandleForWriting.close()
    }

    // Checks the plugin command through sh: $HOME finds the linked ledgectl, and the hook reaches the server.
    @Test func pluginCommandPublishes() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let home = fixture.folder + "/home"
        try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
        let binary = Bundle(for: Token.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ledgectl")
        try FileManager.default.createSymbolicLink(atPath: home + "/.local/bin/ledgectl", withDestinationPath: binary.path(percentEncoded: false))

        // The command exits with 0, prints nothing and makes the session row.
        let payload = #"{"session_id":"Plugin-1","hook_event_name":"UserPromptSubmit"}"#
        let result = try shell(ClaudeHookCLI.pluginCommand, stdin: payload, environment: ["HOME": home, "LEDGE_SOCKET": fixture.socket], folder: fixture.folder)
        #expect(result.status == 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
        #expect(await fixture.store.get(Topic("claude.session.plugin-1")!) != nil)

        // With no ledgectl in the home, the command still exits with 0 and prints nothing.
        try FileManager.default.removeItem(atPath: home + "/.local/bin/ledgectl")
        let absent = try shell(ClaudeHookCLI.pluginCommand, stdin: payload, environment: ["HOME": home, "LEDGE_SOCKET": fixture.socket], folder: fixture.folder)
        #expect(absent.status == 0)
        #expect(absent.stdout.isEmpty)
        #expect(absent.stderr.isEmpty)
    }

    // Checks the plugin command through sh: with no ledgectl in the home, a folder on the inherited PATH supplies it.
    // A Homebrew link in /opt/homebrew/bin or /usr/local/bin comes first, and it also honours LEDGE_SOCKET.
    @Test func pluginCommandFindsLedgectlOnPath() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let home = fixture.folder + "/home"
        let bin = fixture.folder + "/bin"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        let binary = Bundle(for: Token.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ledgectl")
        try FileManager.default.createSymbolicLink(atPath: bin + "/ledgectl", withDestinationPath: binary.path(percentEncoded: false))

        // The command exits with 0, prints nothing and makes the session row.
        let payload = #"{"session_id":"Path-1","hook_event_name":"UserPromptSubmit"}"#
        let environment = ["HOME": home, "PATH": bin + ":/usr/bin:/bin", "LEDGE_SOCKET": fixture.socket]
        let result = try shell(ClaudeHookCLI.pluginCommand, stdin: payload, environment: environment, folder: fixture.folder)
        #expect(result.status == 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
        #expect(await fixture.store.get(Topic("claude.session.path-1")!) != nil)
    }

    // Checks the order: the ledgectl in ~/.local/bin runs, not a ledgectl in a folder of the inherited PATH.
    @Test func pluginCommandPrefersHomeLink() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let home = fixture.folder + "/home"
        let bin = fixture.folder + "/bin"
        try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        let binary = Bundle(for: Token.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ledgectl")
        try FileManager.default.createSymbolicLink(atPath: home + "/.local/bin/ledgectl", withDestinationPath: binary.path(percentEncoded: false))
        let marker = fixture.folder + "/wrong-ledgectl-ran"
        let decoy = "#!/bin/sh\ntouch '\(marker)'\n"
        FileManager.default.createFile(atPath: bin + "/ledgectl", contents: Data(decoy.utf8), attributes: [.posixPermissions: 0o755])

        // The home link reaches the server, and the decoy on the PATH never runs.
        let payload = #"{"session_id":"Order-1","hook_event_name":"UserPromptSubmit"}"#
        let environment = ["HOME": home, "PATH": bin + ":/usr/bin:/bin", "LEDGE_SOCKET": fixture.socket]
        let result = try shell(ClaudeHookCLI.pluginCommand, stdin: payload, environment: environment, folder: fixture.folder)
        #expect(result.status == 0)
        #expect(result.stderr.isEmpty)
        #expect(await fixture.store.get(Topic("claude.session.order-1")!) != nil)
        #expect(!FileManager.default.fileExists(atPath: marker))
    }

    // Checks that ledgectl finds the socket of a private home with no LEDGE_SOCKET.
    @Test func privateHomeFindsSocket() throws {
        let fixture = try Fixture(homeName: "home")
        defer { fixture.stop() }
        #expect(fixture.socket == fixture.home! + "/ledge.sock")

        let ping = try fixture.run(["ping"])
        #expect(ping.status == 0)
        #expect(ping.stdout == "ok\n")
    }

    // Checks that a home path too long for a socket address gives the same short path in the app and in ledgectl.
    @Test func longPrivateHomeFindsShortSocket() throws {
        let fixture = try Fixture(homeName: String(repeating: "h", count: 120))
        defer { fixture.stop() }
        #expect(!fixture.socket.hasPrefix(fixture.home!))
        #expect(fixture.socket.utf8.count <= LedgePaths.maxSocketPathBytes)

        #expect(try fixture.run(["publish", "a.b", "1"]).status == 0)
        let get = try fixture.run(["state", "get", "a.b"])
        #expect(get.status == 0)
        #expect(get.stdout == "1\n")
    }

    // Checks that an empty or relative home stops ledgectl with exit code 2 and never reaches a socket.
    @Test func badHomeExitsWithTwo() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let cases: [(String, String)] = [
            ("", "ledgectl: LEDGE_HOME is set but empty\n"),
            ("relative/home", "ledgectl: LEDGE_HOME is not an absolute path\n"),
            ("~/home", "ledgectl: LEDGE_HOME is not an absolute path\n"),
        ]
        for (value, message) in cases {
            let result = try Ledgectl(
                ["ping"], socket: nil, folder: folder, extraEnvironment: [LedgePaths.homeEnvironmentKey: value]).wait()
            #expect(result.status == 2, "\(value)")
            #expect(result.stdout.isEmpty)
            #expect(result.stderr == message)
        }
    }

    // Checks that a bad home makes claude-hook silent with exit code 0.
    @Test func badHomeClaudeHookIsSilent() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let payload = #"{"session_id":"s1","hook_event_name":"Stop"}"#
        let result = try Ledgectl(
            ["claude-hook"], socket: nil, folder: folder, input: .text(payload),
            extraEnvironment: [LedgePaths.homeEnvironmentKey: "relative"]).wait()
        #expect(result.status == 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
    }

    // Checks the output and the exit codes of layout problems.
    @Test func layoutProblems() throws {
        // No problems: no output and exit code 0.
        let clean = try Fixture(homeName: "home", layoutProblems: [])
        defer { clean.stop() }
        let none = try clean.run(["layout", "problems"])
        #expect(none.status == 0)
        #expect(none.stdout.isEmpty)
        #expect(none.stderr.isEmpty)

        // Problems: one line each, and exit code 1.
        let problems = [
            LayoutProblem(code: .unsupportedSize, widgetID: "clock", page: 0),
            LayoutProblem(code: .overlap, widgetID: "b", page: 1),
        ]
        let bad = try Fixture(homeName: "home", layoutProblems: problems)
        defer { bad.stop() }
        let some = try bad.run(["layout", "problems"])
        #expect(some.status == 1)
        #expect(some.stdout == "clock\t0\tunsupported-size\nb\t1\toverlap\n")
        #expect(some.stderr.isEmpty)
    }
}

/// Runs `command` with `/bin/sh -c`, as Claude Code runs a hook command.
private func shell(_ command: String, stdin: String, environment: [String: String], folder: String) throws -> Finished {
    let name = URL(filePath: folder).appending(path: UUID().uuidString)
    let stdinURL = name.appendingPathExtension("in")
    let stdoutURL = name.appendingPathExtension("out")
    let stderrURL = name.appendingPathExtension("err")
    try Data(stdin.utf8).write(to: stdinURL)
    FileManager.default.createFile(atPath: stdoutURL.path(percentEncoded: false), contents: nil)
    FileManager.default.createFile(atPath: stderrURL.path(percentEncoded: false), contents: nil)
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", command]
    process.environment = environment
    process.standardInput = try FileHandle(forReadingFrom: stdinURL)
    process.standardOutput = try FileHandle(forWritingTo: stdoutURL)
    process.standardError = try FileHandle(forWritingTo: stderrURL)
    try process.run()
    process.waitUntilExit()
    return Finished(
        status: process.terminationStatus,
        stdout: (try? String(contentsOf: stdoutURL, encoding: .utf8)) ?? "",
        stderr: (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? "")
}
