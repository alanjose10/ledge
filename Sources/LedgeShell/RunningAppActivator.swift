import AppKit
import LedgeCore
import LedgeServices
import LedgeWidgets

/// Brings an app that already runs to the front. The bundle identifier comes from untrusted state, so it is only a
/// lookup key: this never launches an app and never opens a URL or a path. It never activates the dashboard itself.
@MainActor final class RunningAppActivator: PaneActivating {
    func activatePane(_ pane: String, terminal: String) {
        Task {
            if await LocalSessions.selectPane(pane) { activateRunningApp(bundleID: terminal) }
        }
    }

    func activateRunningApp(bundleID: String) {
        guard ClaudeSession.mayActivate(terminal: bundleID, ownBundleID: Bundle.main.bundleIdentifier) else { return }
        // A second guard: whatever the lookup gives, this process never activates itself.
        let ownProcess = NSRunningApplication.current.processIdentifier
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { $0.processIdentifier != ownProcess }
        // The system can refuse the activation when this app is not active; that is accepted.
        app?.activate()
    }
}
