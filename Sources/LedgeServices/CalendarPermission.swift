import EventKit
import Foundation

public enum CalendarPermission {
    public enum Status: Sendable, Equatable {
        case fullAccess, denied, notDetermined
    }

    /// Write-only access cannot read events, so it counts as denied.
    public static var status: Status {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .fullAccess
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// Shows the system prompt if access is not decided. A store made before the grant reads no events, so the
    /// service makes a new one when it sees full access.
    public static func request() async -> Bool {
        do {
            return try await EKEventStore().requestFullAccessToEvents()
        } catch {
            LedgeLog.calendar.error("The Calendar access request failed: \((error as NSError).code, privacy: .public)")
            return false
        }
    }

    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
}
