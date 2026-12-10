import Foundation
import Testing
import EdgeCore
@testable import EdgeServices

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
    // Checks that the layout origin runs open-url and the workspace gets the URL.
    @Test func layoutOriginRunsOpenURL() async {
        let workspace = FakeWorkspace()
        let runner = ActionRunner(workspace: workspace, pages: { nil })
        let result = await runner.run(.openURL(example), origin: .layout)
        #expect(failure(result) == nil)
        #expect(workspace.urls == [example])
    }

    // Checks that the socket origin may switch pages but may not open URLs or apps.
    @Test func socketOriginIsLimitedToPage() async {
        let workspace = FakeWorkspace()
        let pages = await MainActor.run { FakePages() }
        let runner = ActionRunner(workspace: workspace, pages: { pages })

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
        let runner = ActionRunner(workspace: FakeWorkspace(), pages: { nil })
        let result = await runner.run(.unsupported(kind: "keystroke"), origin: .layout)
        #expect(failure(result) == .unsupported(kind: "keystroke"))
    }

    // Checks that an error from the workspace becomes a failed result.
    @Test func executorErrorBecomesFailed() async {
        let runner = ActionRunner(workspace: FakeWorkspace(error: Boom()), pages: { nil })
        #expect(isFailed(await runner.run(.openURL(example), origin: .layout)))
        #expect(isFailed(await runner.run(.openApp(bundleID: "x", path: nil), origin: .layout)))
    }

    // Checks that a missing app gives the fixed cause in the result and in the log cause.
    @Test func appNotFoundHasFixedCause() async {
        let runner = ActionRunner(workspace: FakeWorkspace(error: AppNotFound()), pages: { nil })
        let result = await runner.run(.openApp(bundleID: "com.example.Missing", path: nil), origin: .layout)
        #expect(failure(result) == .failed("app not found"))
        #expect(RunFailure(thrown: AppNotFound()).cause == "app not found")
    }

    // Checks that the log cause of an executor error never holds a field value.
    @Test func logCauseHoldsNoFieldValue() {
        let path = "/Users/someone/Secret.app"
        let nsError = NSError(
            domain: NSCocoaErrorDomain, code: 4,
            userInfo: [NSFilePathErrorKey: path, NSLocalizedDescriptionKey: "Cannot open \(path)"])
        #expect(RunFailure(thrown: nsError).cause == "NSCocoaErrorDomain 4")
        #expect(RunFailure(thrown: Boom()).cause == "Boom")
        #expect(RunFailure(thrown: ActionError.failed(path)).cause == "failed")
    }

    // Checks that a page action fails when no page switcher exists.
    @Test func pageWithoutSwitcherFails() async {
        let runner = ActionRunner(workspace: FakeWorkspace(), pages: { nil })
        #expect(isFailed(await runner.run(.page(.name("Work")), origin: .layout)))
    }

    // Checks that an ActionError thrown by the page switcher passes through unchanged.
    @Test func switcherActionErrorPassesThrough() async {
        let pages = await MainActor.run { FakePages() }
        await MainActor.run { pages.error = .failed("unknown page") }
        let runner = ActionRunner(workspace: FakeWorkspace(), pages: { pages })
        let result = await runner.run(.page(.name("Nope")), origin: .layout)
        #expect(failure(result) == .failed("unknown page"))
    }

    // Checks that the dispatcher runs actions with the fixed layout origin.
    @Test func dispatcherUsesFixedOrigin() async {
        let workspace = FakeWorkspace()
        let runner = ActionRunner(workspace: workspace, pages: { nil })
        let layout = await runner.dispatcher(origin: .layout).run(.openURL(example))
        #expect(failure(layout) == nil)
        let socket = await runner.dispatcher(origin: .socket).run(.openURL(example))
        #expect(failure(socket) == .forbidden(kind: "open-url"))
        #expect(workspace.urls == [example])
    }
}
