import Foundation
import UserNotifications

/// The end notification of a timer. Tests give a fake, so no automatic test uses UserNotifications.
public protocol TimerNotifying: Sendable {
    /// Asks for the permission only when the user did not decide yet. It does not wait for the answer.
    func prepare() async
    func notify(label: String) async
}

/// Shows a banner with a sound for each end. The app is the delegate of the center, so the banner also shows
/// while the app is in front.
public final class UserNotificationTimerNotifier: NSObject, TimerNotifying, UNUserNotificationCenterDelegate {
    // The center stops the process when the process has no app bundle, as `swift run` gives.
    private let hasBundle = Bundle.main.bundleURL.pathExtension == "app"

    public override init() {
        super.init()
        if hasBundle { UNUserNotificationCenter.current().delegate = self }
    }

    public func prepare() async {
        guard hasBundle else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        LedgeLog.timer.info("Notification permission: \(Self.name(of: status), privacy: .public).")
        guard status == .notDetermined else { return }
        // The answer can take a long time, and the timer must not wait for it.
        Task {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            LedgeLog.timer.info("Notification permission: \(granted ? "granted" : "denied", privacy: .public).")
        }
    }

    public func notify(label: String) async {
        guard hasBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = label
        content.body = "Time is up."
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            LedgeLog.timer.error("Cannot send the timer notification: \(RunFailure.cause(of: error), privacy: .public)")
        }
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    private static func name(of status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "not determined"
        case .denied: "denied"
        case .authorized: "authorized"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown"
        }
    }
}
