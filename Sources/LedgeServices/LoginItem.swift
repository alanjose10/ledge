import Foundation
import ServiceManagement

public enum LoginItemState: Sendable, Equatable {
    case enabled, disabled, needsApproval, unavailable
}

public protocol LoginItemControlling: Sendable {
    /// The state that the system reports. Never `unavailable`: only the menu keeps that state.
    var state: LoginItemState { get }
    func setEnabled(_ enabled: Bool) throws
}

/// The login item of this app, through `SMAppService.mainApp`.
public struct SystemLoginItem: LoginItemControlling {
    public init() {}

    public var state: LoginItemState { Self.state(for: SMAppService.mainApp.status) }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // Some systems report `.notFound` before the first `register()`, so it counts as off.
    static func state(for status: SMAppService.Status) -> LoginItemState {
        switch status {
        case .enabled: .enabled
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .disabled
        @unknown default: .disabled
        }
    }
}

/// The logic of the menu item **Start at Login** (§6.5). The app keeps the result of `click` in memory until the
/// next start, and gives it back to `state(of:registerFailed:)` each time the menu opens.
public enum LoginItemMenu {
    public static func title(for state: LoginItemState) -> String {
        state == .needsApproval ? "Start at Login (Approve in System Settings)" : "Start at Login"
    }

    public static func isChecked(_ state: LoginItemState) -> Bool {
        state == .enabled || state == .needsApproval
    }

    public static func isAvailable(_ state: LoginItemState) -> Bool {
        state != .unavailable
    }

    /// The state that the menu shows: `unavailable` after a failed register call in this run, else the system state.
    public static func state(of item: any LoginItemControlling, registerFailed: Bool) -> LoginItemState {
        registerFailed ? .unavailable : item.state
    }

    /// Turns the item off when it shows as checked, else on. Returns true when a register call threw.
    /// An error never reaches the caller: the log gets a fixed cause, and the next menu shows the system state.
    public static func click(_ item: any LoginItemControlling, shown: LoginItemState) -> Bool {
        guard isAvailable(shown) else { return false }
        let enable = !isChecked(shown)
        do {
            try item.setEnabled(enable)
            return false
        } catch {
            let code = (error as NSError).code
            if enable {
                // From `build/` or another place that is not a stable app bundle, the register call can fail.
                LedgeLog.state.error("Cannot turn on Start at Login: error code \(code, privacy: .public)")
            } else {
                LedgeLog.state.error("Cannot turn off Start at Login: error code \(code, privacy: .public)")
            }
            return enable
        }
    }
}
