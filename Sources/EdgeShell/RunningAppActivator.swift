import AppKit
import EdgeWidgets

/// Brings an app that already runs to the front. The bundle identifier comes from untrusted state, so it is only a
/// lookup key: this never launches an app and never opens a URL or a path.
@MainActor final class RunningAppActivator: AppActivating {
    func activateRunningApp(bundleID: String) {
        // The system can refuse the activation when this app is not active; that is accepted.
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
    }
}
