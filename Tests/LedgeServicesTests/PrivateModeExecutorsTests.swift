import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

@Suite struct PrivateModeExecutorsTests {
    private let off = ActionError.failed("off in private mode")

    /// The runner as private mode makes it: only the page switcher is real.
    private func runner(pages: RecordingPages? = nil) -> ActionRunner {
        ActionRunner(
            workspace: PrivateModeWorkspace(), keys: PrivateModeKeystrokes(), commands: PrivateModeCommands(),
            media: PrivateModeMedia(), pages: { pages })
    }

    private func failure(_ result: Result<Void, ActionError>) -> ActionError? {
        if case .failure(let error) = result { return error }
        return nil
    }

    // Checks that a keystroke action fails with a fixed cause in private mode.
    @Test func keystrokeFails() async {
        let result = await runner().run(.keystroke(KeyChord(modifiers: [], key: .character("a"))), origin: .layout)
        #expect(failure(result) == off)
    }

    // Checks that a media action from the socket fails with a fixed cause in private mode.
    @Test func mediaFails() async {
        let result = await runner().run(.media(.toggle), origin: .socket)
        #expect(failure(result) == off)
        // The permission request does nothing and returns.
        await PrivateModeMedia().requestPermission()
    }

    // Checks that a tap on shell, shortcut, open-app or open-url fails with the same fixed cause.
    @Test func sessionActionsFail() async {
        let actions: [Action] = [
            .shell(command: "true", cwd: nil), .shortcut(name: "x"),
            .openApp(bundleID: "com.apple.Safari", path: nil), .openURL(URL(string: "https://example.com")!),
        ]
        for action in actions {
            #expect(failure(await runner().run(action, origin: .layout)) == off, "\(action.kind)")
        }
    }

    // Checks that a page action still runs, and that a multi stops at its first session action.
    @Test func pageRunsAndMultiStops() async {
        let pages = RecordingPages()
        #expect(failure(await runner(pages: pages).run(.page(.next), origin: .layout)) == nil)
        let multi = Action.multi(actions: [.page(.previous), .shell(command: "true", cwd: nil), .page(.next)], delayMs: 0)
        #expect(failure(await runner(pages: pages).run(multi, origin: .layout)) == off)
        #expect(await pages.targets == [.next, .previous])
    }

    // Checks that the socket still refuses a session action with forbidden before it reaches an executor.
    @Test func socketSessionActionIsForbidden() async {
        let result = await runner().run(.shell(command: "true", cwd: nil), origin: .socket)
        #expect(failure(result) == .forbidden(kind: "shell"))
    }

    // Checks the executors directly: each throws and starts nothing.
    @Test func executorsThrow() async {
        await #expect(throws: (any Error).self) {
            _ = try await PrivateModeCommands().run(executable: "/usr/bin/true", arguments: [], cwd: nil, timeout: .seconds(1))
        }
        await #expect(throws: (any Error).self) { try await PrivateModeWorkspace().openApp(bundleID: "x", path: nil) }
        await #expect(throws: (any Error).self) { try await PrivateModeWorkspace().openURL(URL(string: "https://example.com")!) }
    }
}
