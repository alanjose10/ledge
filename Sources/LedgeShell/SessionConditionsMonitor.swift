import AppKit
import LedgeCore
import LedgeServices

/// Follows the lock, the screen saver, the session activity and the display sleep (§5.6).
/// It does not set `panelOnEdge`: the touch injector sets that from the screen of the panel.
@MainActor final class SessionConditionsMonitor: NSObject {
    private(set) var conditions = SessionConditions()
    /// Called with true when the displays go to sleep, and with false when they wake.
    var onDisplaysAsleep: ((Bool) -> Void)?
    /// A direct read corrected the state of the displays. This does not call `onDisplaysAsleep`.
    func correctDisplaysAsleep(_ asleep: Bool) {
        conditions.displaysAsleep = asleep
    }

    private var observers: [any NSObjectProtocol] = []
    private var started = false

    private static let screenLocked = "com.apple.screenIsLocked"
    private static let screenUnlocked = "com.apple.screenIsUnlocked"
    private static let screenSaverStarted = "com.apple.screensaver.didstart"
    private static let screenSaverStopped = "com.apple.screensaver.didstop"

    func start() {
        guard !started else { return }
        started = true
        readSession()

        // The app never becomes active, and AppKit holds distributed notifications for an inactive app.
        // Only the selector API takes a suspension behaviour.
        let distributed = DistributedNotificationCenter.default()
        for name in [Self.screenLocked, Self.screenUnlocked, Self.screenSaverStarted, Self.screenSaverStopped] {
            distributed.addObserver(
                self, selector: #selector(distributedNotification(_:)), name: Notification.Name(name), object: nil,
                suspensionBehavior: .deliverImmediately)
        }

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
        LedgeLog.touch.info(
            "session locked=\(self.conditions.screenLocked, privacy: .public) inactive=\(self.conditions.sessionInactive, privacy: .public)")
    }

    @objc private func distributedNotification(_ notification: Notification) {
        let name = notification.name.rawValue
        switch name {
        case Self.screenLocked: conditions.screenLocked = true
        case Self.screenUnlocked: conditions.screenLocked = false
        case Self.screenSaverStarted: conditions.screenSaver = true
        case Self.screenSaverStopped: conditions.screenSaver = false
        default: return
        }
        LedgeLog.touch.info("session \(name, privacy: .public)")
    }

    private func observe(
        _ center: NotificationCenter, _ name: String, _ field: WritableKeyPath<SessionConditions, Bool> & Sendable, _ value: Bool
    ) {
        let observer = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.conditions[keyPath: field] = value
                LedgeLog.touch.info("session \(name, privacy: .public)")
                if field == \.displaysAsleep { self?.onDisplaysAsleep?(value) }
            }
        }
        observers.append(observer)
    }
}
