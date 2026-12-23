import Foundation

/// What the dashboard shows and does. Nobody can see it while it is not `active`.
public enum DashboardActivity: Sendable, Equatable {
    case active
    /// The feeds and the tiles stop. The web pages stay loaded, so a short idle time costs no reload.
    case paused
    /// The web pages are gone too.
    case unloaded
}

/// Decides the activity from the state of the displays. The caller gives the time as system uptime.
public struct IdleTracker: Sendable {
    public static let unloadAfter: TimeInterval = 600

    public struct Inputs: Sendable, Equatable {
        public var displaysAsleep: Bool
        /// A display is the target of the panel. A sleeping Edge is still a target, so this alone cannot decide.
        public var hasTarget: Bool
        public var simulatorShown: Bool
        /// A web tile is in an "Open Web Tile" window, where a login can be in progress.
        public var webWindowOpen: Bool

        public init(
            displaysAsleep: Bool = false, hasTarget: Bool = false, simulatorShown: Bool = false,
            webWindowOpen: Bool = false
        ) {
            self.displaysAsleep = displaysAsleep
            self.hasTarget = hasTarget
            self.simulatorShown = simulatorShown
            self.webWindowOpen = webWindowOpen
        }
    }

    public private(set) var activity: DashboardActivity = .active
    private var idleSince: TimeInterval?

    public init() {}

    public mutating func update(_ inputs: Inputs, now: TimeInterval) -> DashboardActivity {
        guard inputs.displaysAsleep || !(inputs.hasTarget || inputs.simulatorShown) else {
            idleSince = nil
            activity = .active
            return activity
        }
        let since = idleSince ?? now
        idleSince = since
        if activity != .unloaded {
            activity = now - since >= Self.unloadAfter && !inputs.webWindowOpen ? .unloaded : .paused
        }
        return activity
    }
}
