import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

private final class FakeWorkspace: WorkspaceOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    private var _apps: [String?] = []
    let error: (any Error)?

    init(error: (any Error)? = nil) { self.error = error }

    var urls: [URL] { lock.withLock { _urls } }
    var apps: [String?] { lock.withLock { _apps } }

    func openApp(bundleID: String?, path: String?) async throws {
        lock.withLock { _apps.append(bundleID ?? path) }
        if let error { throw error }
    }

    func openURL(_ url: URL) async throws {
        lock.withLock { _urls.append(url) }
        if let error { throw error }
    }
}

@MainActor private final class FakePages: PageSwitching {
    var targets: [PageTarget] = []
    var error: ActionError?
    func switchPage(_ target: PageTarget) throws {
        targets.append(target)
        if let error { throw error }
    }
}

private struct Boom: Error {}

private func failure(_ result: Result<Void, ActionError>) -> ActionError? {
    if case .failure(let error) = result { return error }
    return nil
}

private func isFailed(_ result: Result<Void, ActionError>) -> Bool {
    if case .failure(.failed) = result { return true }
    return false
}

private let example = URL(string: "https://example.com")!

@Suite struct ActionRunnerTests {
    // The layout can open only its own file, even when its path has URL delimiters.
    @Test func openLayoutUsesActiveFile() async throws {
        let directory = URL(fileURLWithPath: "/tmp/Ledge #1 % café", isDirectory: true)
        let store = LayoutStore(directory: directory, sizeRule: { _ in .any })
        let workspace = FakeWorkspace()
        let runner = ActionRunner(
            workspace: workspace, keys: FakeKeys(), commands: FakeCommands(), pages: { nil },
            layoutFileURL: store.fileURL)
        let json = #"{"kind":"open-layout","path":"/tmp/other.json","url":"https://example.com"}"#
        let action = try JSONDecoder().decode(Action.self, from: Data(json.utf8))

        // A socket request must not reach the workspace.
        let denied = await runner.dispatcher(origin: .socket).run(action)
        #expect(failure(denied) == .forbidden(kind: "open-layout"))
        #expect(workspace.urls.isEmpty)

        // A tap must pass the file to the default app exactly once.
        let result = await runner.dispatcher(origin: .layout).run(action)
        #expect(failure(result) == nil)
        #expect(workspace.urls == [directory.appending(path: "layout.json")])
        #expect(workspace.apps.isEmpty)
    }

    // The action fails if the active file has no local URL.
    @Test func openLayoutNeedsActiveFile() async {
        let workspace = FakeWorkspace()
        for url in [nil, example] {
            let runner = ActionRunner(
                workspace: workspace, keys: FakeKeys(), commands: FakeCommands(), pages: { nil },
                layoutFileURL: url)
            #expect(isFailed(await runner.run(.openLayout, origin: .layout)))
        }
        #expect(workspace.urls.isEmpty)
        #expect(workspace.apps.isEmpty)
    }

    // Checks that the layout origin runs open-url and the workspace gets the URL.
    @Test func layoutOriginRunsOpenURL() async {
        let workspace = FakeWorkspace()
        let runner = ActionRunner(workspace: workspace, keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        let result = await runner.run(.openURL(example), origin: .layout)
        #expect(failure(result) == nil)
        #expect(workspace.urls == [example])
    }

    // Checks that the socket origin may switch pages but may not open URLs or apps.
    @Test func socketOriginIsLimitedToPage() async {
        let workspace = FakeWorkspace()
        let pages = await MainActor.run { FakePages() }
        let runner = ActionRunner(workspace: workspace, keys: FakeKeys(), commands: FakeCommands(), pages: { pages })

        let denied = await runner.run(.openURL(example), origin: .socket)
        #expect(failure(denied) == .forbidden(kind: "open-url"))
        let deniedApp = await runner.run(.openApp(bundleID: "com.apple.Safari", path: nil), origin: .socket)
        #expect(failure(deniedApp) == .forbidden(kind: "open-app"))
        #expect(workspace.urls.isEmpty)
        #expect(workspace.apps.isEmpty)

        let allowed = await runner.run(.page(.next), origin: .socket)
        #expect(failure(allowed) == nil)
        let targets = await MainActor.run { pages.targets }
        #expect(targets == [.next])
    }

    // Checks that an unsupported kind fails with the unsupported error.
    @Test func unsupportedKindFails() async {
        let runner = ActionRunner(workspace: FakeWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        let result = await runner.run(.unsupported(kind: "calendar"), origin: .layout)
        #expect(failure(result) == .unsupported(kind: "calendar"))
    }

    // Checks that an error from the workspace becomes a failed result.
    @Test func executorErrorBecomesFailed() async {
        let runner = ActionRunner(workspace: FakeWorkspace(error: Boom()), keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        #expect(isFailed(await runner.run(.openURL(example), origin: .layout)))
        #expect(isFailed(await runner.run(.openApp(bundleID: "x", path: nil), origin: .layout)))
    }

    // Checks that a missing app gives the fixed cause in the result and in the log cause.
    @Test func appNotFoundHasFixedCause() async {
        let runner = ActionRunner(workspace: FakeWorkspace(error: AppNotFound()), keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        let result = await runner.run(.openApp(bundleID: "com.example.Missing", path: nil), origin: .layout)
        #expect(failure(result) == .failed("app not found"))
        #expect(RunFailure(thrown: AppNotFound()).cause == "app not found")
    }

    // Checks that the log cause and the result of an executor error never hold a field value.
    @Test func logCauseHoldsNoFieldValue() {
        let path = "/Users/someone/Secret.app"
        let nsError = NSError(
            domain: NSCocoaErrorDomain, code: 4,
            userInfo: [NSFilePathErrorKey: path, NSLocalizedDescriptionKey: "Cannot open \(path)"])
        #expect(RunFailure(thrown: nsError).cause == "NSCocoaErrorDomain 4")
        #expect(RunFailure(thrown: nsError).error == .failed("failed"))
        #expect(RunFailure(thrown: Boom()).cause == "Boom")
        #expect(RunFailure(thrown: ActionError.failed(path)).cause == "failed")
    }

    // Checks that a page action fails when no page switcher exists.
    @Test func pageWithoutSwitcherFails() async {
        let runner = ActionRunner(workspace: FakeWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        #expect(isFailed(await runner.run(.page(.name("Work")), origin: .layout)))
    }

    // Checks that an ActionError thrown by the page switcher passes through unchanged.
    @Test func switcherActionErrorPassesThrough() async {
        let pages = await MainActor.run { FakePages() }
        await MainActor.run { pages.error = .failed("unknown page") }
        let runner = ActionRunner(workspace: FakeWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { pages })
        let result = await runner.run(.page(.name("Nope")), origin: .layout)
        #expect(failure(result) == .failed("unknown page"))
    }

    // Checks that the dispatcher runs actions with the fixed layout origin.
    @Test func dispatcherUsesFixedOrigin() async {
        let workspace = FakeWorkspace()
        let runner = ActionRunner(workspace: workspace, keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        let layout = await runner.dispatcher(origin: .layout).run(.openURL(example))
        #expect(failure(layout) == nil)
        let socket = await runner.dispatcher(origin: .socket).run(.openURL(example))
        #expect(failure(socket) == .forbidden(kind: "open-url"))
        #expect(workspace.urls == [example])
    }

    private func makeRunner(
        keys: FakeKeys = FakeKeys(), commands: FakeCommands = FakeCommands(),
        pages: RecordingPages? = nil
    ) -> ActionRunner {
        ActionRunner(workspace: FakeWorkspace(), keys: keys, commands: commands, pages: { pages })
    }

    // Checks that a level action from the layout fails with "not available" until a service exists.
    @Test func levelNotAvailable() async {
        let runner = makeRunner()
        let result = await runner.run(.level(control: .volume, op: .toggleMute), origin: .layout)
        #expect(failure(result) == .failed("not available"))
    }

    // Checks that a level action goes to the service of its control, and a control with no service fails.
    @Test func levelRoutes() async {
        let volume = FakeLevels()
        let runner = ActionRunner(
            workspace: FakeWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { nil },
            levels: [.volume: volume])
        #expect(failure(await runner.run(.level(control: .volume, op: .set(value: 0.4, final: true)), origin: .layout)) == nil)
        #expect(volume.calls == [.set(value: 0.4, final: true)])
        let missing = await runner.run(.level(control: .edgeBrightness, op: .toggleMute), origin: .layout)
        #expect(failure(missing) == .failed("not available"))
        #expect(volume.calls.count == 1)
    }

    // The socket can still switch pages.
    @Test func socketCanRunPage() async {
        let pages = RecordingPages()
        let runner = makeRunner(pages: pages)
        #expect(failure(await runner.run(.page(.next), origin: .socket)) == nil)
        #expect(await MainActor.run { pages.targets } == [.next])
    }

    // The socket refuses other actions, even a multi with page actions only.
    @Test func socketStillCannotRunOtherKinds() async throws {
        let workspace = FakeWorkspace()
        let keys = FakeKeys()
        let commands = FakeCommands()
        let pages = RecordingPages()
        let runner = ActionRunner(workspace: workspace, keys: keys, commands: commands, pages: { pages })
        let denied: [Action] = [
            .openURL(example), .shell(command: "x", cwd: nil), .keystroke(try KeyChord(parsing: "a")), .timer(id: "focus", op: .toggle),
            .multi(actions: [.page(.next), .page(.previous)], delayMs: 0),
        ]
        for action in denied {
            #expect(failure(await runner.run(action, origin: .socket)) == .forbidden(kind: action.kind))
        }
        #expect(workspace.urls.isEmpty)
        #expect(keys.posted.isEmpty)
        #expect(commands.calls.isEmpty)
        #expect(await MainActor.run { pages.targets }.isEmpty)
    }

    // Checks that a timer action from the layout goes to the timer service with its op and id.
    @Test func timerRoutesToService() async {
        let timers = FakeTimers()
        let runner = ActionRunner(
            workspace: FakeWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { nil }, timers: timers)
        #expect(failure(await runner.run(.timer(id: "focus", op: .reset), origin: .layout)) == nil)
        #expect(timers.calls == [FakeTimers.Call(op: .reset, id: "focus")])
    }

    // Checks that a timer action with no timer service fails with a fixed cause.
    @Test func timerWithoutService() async {
        let runner = makeRunner()
        #expect(failure(await runner.run(.timer(id: "focus", op: .toggle), origin: .layout)) == .failed("no timer"))
    }

    // Checks that a keystroke action posts the chord.
    @Test func keystrokeGoesToPoster() async throws {
        let keys = FakeKeys()
        let chord = try KeyChord(parsing: "cmd+shift+p")
        let result = await makeRunner(keys: keys).run(.keystroke(chord), origin: .layout)
        #expect(failure(result) == nil)
        #expect(keys.posted == [chord])
    }

    // Checks that a shortcut action runs the shortcuts tool with the name.
    @Test func shortcutBuildsCommand() async {
        let commands = FakeCommands()
        _ = await makeRunner(commands: commands).run(.shortcut(name: "Toggle Focus"), origin: .layout)
        #expect(commands.calls == [.init(executable: "/usr/bin/shortcuts", arguments: ["run", "Toggle Focus"], cwd: nil, timeout: .seconds(30))])
    }

    // Checks that a shell action runs zsh with the command and the cwd.
    @Test func shellBuildsCommand() async {
        let commands = FakeCommands()
        _ = await makeRunner(commands: commands).run(.shell(command: "echo hi", cwd: "/tmp"), origin: .layout)
        #expect(commands.calls == [.init(executable: "/bin/zsh", arguments: ["-lc", "echo hi"], cwd: "/tmp", timeout: .seconds(30))])
    }

    // Checks that an empty cwd counts as absent and a leading tilde expands.
    @Test func shellNormalizesCwd() async {
        let commands = FakeCommands()
        let runner = makeRunner(commands: commands)
        _ = await runner.run(.shell(command: "x", cwd: ""), origin: .layout)
        _ = await runner.run(.shell(command: "x", cwd: "~/work"), origin: .layout)
        #expect(commands.calls.map(\.cwd) == [nil, NSString(string: "~/work").expandingTildeInPath])
    }

    // Checks that a non-zero exit code fails with the code in the message.
    @Test func nonZeroExitFails() async {
        let result = await makeRunner(commands: FakeCommands(exitCode: 3)).run(.shell(command: "false", cwd: nil), origin: .layout)
        #expect(failure(result) == .failed("exit 3"))
    }

    // Checks that an error thrown by an executor becomes a failed result with fixed text.
    @Test func newExecutorErrorBecomesFailed() async throws {
        let keys = FakeKeys(error: FakeFailure())
        let result = await makeRunner(keys: keys).run(.keystroke(try KeyChord(parsing: "a")), origin: .layout)
        #expect(failure(result) == .failed("failed"))
        let commands = FakeCommands(error: FakeFailure())
        #expect(isFailed(await makeRunner(commands: commands).run(.shortcut(name: "x"), origin: .layout)))
    }

    // Checks that multi runs its actions in order.
    @Test func multiRunsInOrder() async throws {
        let log = CallLog()
        let runner = makeRunner(keys: FakeKeys(log: log), commands: FakeCommands(log: log))
        let chord = try KeyChord(parsing: "a")
        let action = Action.multi(actions: [
            .keystroke(chord), .shell(command: "x", cwd: nil),
            .multi(actions: [.keystroke(chord), .shortcut(name: "s")], delayMs: 0),
        ], delayMs: 0)
        #expect(failure(await runner.run(action, origin: .layout)) == nil)
        #expect(log.labels == ["keys", "command", "keys", "command"])
    }

    // Checks that multi stops at the first failure and returns it.
    @Test func multiStopsAtFirstFailure() async throws {
        let log = CallLog()
        let runner = makeRunner(keys: FakeKeys(log: log), commands: FakeCommands(exitCode: 2, log: log))
        let chord = try KeyChord(parsing: "a")
        let action = Action.multi(actions: [.keystroke(chord), .shell(command: "x", cwd: nil), .keystroke(chord)], delayMs: 0)
        #expect(failure(await runner.run(action, origin: .layout)) == .failed("exit 2"))
        #expect(log.labels == ["keys", "command"])
    }

    // Checks that multi waits the delay between two actions.
    @Test func multiWaitsBetweenActions() async throws {
        let log = CallLog()
        let runner = makeRunner(keys: FakeKeys(log: log))
        let chord = try KeyChord(parsing: "a")
        _ = await runner.run(.multi(actions: [.keystroke(chord), .keystroke(chord)], delayMs: 150), origin: .layout)
        let times = log.times
        #expect(times.count == 2)
        #expect(times[0].duration(to: times[1]) >= .milliseconds(140))
    }

    // Checks that a cancelled task stops multi during the delay.
    @Test func multiStopsWhenCancelled() async throws {
        let log = CallLog()
        let runner = makeRunner(keys: FakeKeys(log: log))
        let chord = try KeyChord(parsing: "a")
        let task = Task { await runner.run(.multi(actions: [.keystroke(chord), .keystroke(chord)], delayMs: 5000), origin: .layout) }
        let inDelay = await waitUntil { log.labels == ["keys"] }
        try #require(inDelay, "The first keystroke did not go out in 2 s.")
        task.cancel()
        #expect(failure(await task.value) == .failed("cancelled"))
        #expect(log.labels == ["keys"])
    }

    // Checks that the socket origin cannot run the new kinds, also inside multi.
    @Test func socketCannotRunNewKinds() async throws {
        let keys = FakeKeys()
        let commands = FakeCommands()
        let runner = makeRunner(keys: keys, commands: commands)
        let denied: [Action] = [
            .keystroke(try KeyChord(parsing: "a")), .shell(command: "x", cwd: nil), .shortcut(name: "s"),
            .multi(actions: [.page(.next)], delayMs: 0),
        ]
        for action in denied {
            #expect(failure(await runner.run(action, origin: .socket)) == .forbidden(kind: action.kind))
        }
        #expect(keys.posted.isEmpty)
        #expect(commands.calls.isEmpty)
    }

    // Checks that the log names an unknown kind with a fixed word: its text comes from the layout or a client.
    @Test func logKindIsFixedForUnsupported() {
        #expect(ActionRunner.logKind(of: .unsupported(kind: "secret-/Users/x")) == "unsupported")
        #expect(ActionRunner.logKind(of: .page(.next)) == "page")
        #expect(ActionRunner.logKind(of: .shell(command: "x", cwd: nil)) == "shell")
    }

    // Checks that only a non-final level set logs at the debug level, so a slider drag gives one info or error line.
    @Test func dragSetLogsAtDebug() {
        #expect(ActionRunner.logsAtDebug(.level(control: .volume, op: .set(value: 0.4, final: false))))
        #expect(!ActionRunner.logsAtDebug(.level(control: .volume, op: .set(value: 0.4, final: true))))
        #expect(!ActionRunner.logsAtDebug(.level(control: .edgeBrightness, op: .toggleMute)))
        #expect(!ActionRunner.logsAtDebug(.page(.next)))
    }
}
