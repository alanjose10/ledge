import AppKit
import EdgeCore
import EdgeServices

/// Follows the lock, the screen saver, the session activity and the display sleep (§5.6).
/// It does not set `panelOnEdge`: the touch injector sets that from the screen of the panel.
@MainActor final class SessionConditionsMonitor {
    private(set) var conditions = SessionConditions()
    private var observers: [any NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        readSession()

        let distributed = DistributedNotificationCenter.default()
        observe(distributed, "com.apple.screenIsLocked", \.screenLocked, true)
        observe(distributed, "com.apple.screenIsUnlocked", \.screenLocked, false)
        observe(distributed, "com.apple.screensaver.didstart", \.screenSaver, true)
        observe(distributed, "com.apple.screensaver.didstop", \.screenSaver, false)

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification.rawValue, \.sessionInactive, true)
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification.rawValue, \.sessionInactive, false)
        observe(workspace, NSWorkspace.screensDidSleepNotification.rawValue, \.displaysAsleep, true)
        observe(workspace, NSWorkspace.screensDidWakeNotification.rawValue, \.displaysAsleep, false)
    }

    /// The notifications report only changes, so an app that starts on a locked screen reads the state once.
    private func readSession() {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return }
        conditions.screenLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        conditions.sessionInactive = !(session[kCGSessionOnConsoleKey] as? Bool ?? true)
        EdgeLog.touch.info(
            "session locked=\(self.conditions.screenLocked, privacy: .public) inactive=\(self.conditions.sessionInactive, privacy: .public)")
    }

    private func observe(
        _ center: NotificationCenter, _ name: String, _ field: WritableKeyPath<SessionConditions, Bool> & Sendable, _ value: Bool
    ) {
        let observer = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.conditions[keyPath: field] = value
                EdgeLog.touch.info("session \(name, privacy: .public)")
            }
        }
        observers.append(observer)
    }
}
