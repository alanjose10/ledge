/// What the app knows about the session. A later task fills it from system notifications.
public struct SessionConditions: Sendable, Equatable {
    public var screenLocked = false
    public var screenSaver = false
    public var sessionInactive = false
    public var displaysAsleep = false
    public var panelOnEdge = false
    /// The panel is on one Space of the Edge only (the "Unlock Edge" item).
    public var edgeUnlocked = false
    /// The Edge shows the Space of the panel now. Only an unlocked Edge reads it.
    public var panelSpaceVisible = true
    /// Touches may reach other apps when the panel is not the target.
    public var touchOtherApps = false
    /// The dashboard shows. Off means the panel is hidden by the "Dashboard Off" item.
    public var dashboardOn = true

    public init(
        screenLocked: Bool = false, screenSaver: Bool = false, sessionInactive: Bool = false,
        displaysAsleep: Bool = false, panelOnEdge: Bool = false, edgeUnlocked: Bool = false,
        panelSpaceVisible: Bool = true, touchOtherApps: Bool = false, dashboardOn: Bool = true
    ) {
        self.screenLocked = screenLocked
        self.screenSaver = screenSaver
        self.sessionInactive = sessionInactive
        self.displaysAsleep = displaysAsleep
        self.panelOnEdge = panelOnEdge
        self.edgeUnlocked = edgeUnlocked
        self.panelSpaceVisible = panelSpaceVisible
        self.touchOtherApps = touchOtherApps
        self.dashboardOn = dashboardOn
    }
}

public enum TouchDecision: Sendable, Equatable {
    case deliver
    case drop
    /// Send the touch to the app under the finger, not to the dashboard.
    case otherApp
    /// Wake the displays, and drop the touch.
    case wakeAndDrop
}

/// Decides for each touch sample whether it reaches the dashboard. The first `down` sample of a touch decides
/// for the whole touch, so a lock that starts mid-touch cannot leave a touch half delivered.
public struct TouchGate {
    public var conditions = SessionConditions()
    /// The answer for the samples that follow the first one. `nil` while no touch is active.
    private var latched: TouchDecision?

    public init() {}

    public mutating func decide(down: Bool) -> TouchDecision {
        let decision: TouchDecision
        if let latched {
            decision = latched
        } else {
            decision = currentDecision
            // The wake happens once, at the first sample.
            if down { latched = decision == .wakeAndDrop ? .drop : decision }
        }
        if !down { latched = nil }
        return decision
    }

    /// The result of the rules now, with no latch.
    public var currentDecision: TouchDecision {
        if conditions.displaysAsleep { return .wakeAndDrop }
        if conditions.screenLocked || conditions.screenSaver || conditions.sessionInactive || !conditions.panelOnEdge {
            return .drop
        }
        let other: TouchDecision = conditions.touchOtherApps ? .otherApp : .drop
        if !conditions.dashboardOn { return other }
        // The panel can still take events on a hidden Space, so a touch there would run an action that nobody sees.
        if conditions.edgeUnlocked && !conditions.panelSpaceVisible { return other }
        return .deliver
    }
}
