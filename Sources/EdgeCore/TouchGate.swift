/// What the app knows about the session. A later task fills it from system notifications.
public struct SessionConditions: Sendable, Equatable {
    public var screenLocked = false
    public var screenSaver = false
    public var sessionInactive = false
    public var displaysAsleep = false
    public var panelOnEdge = false

    public init(
        screenLocked: Bool = false, screenSaver: Bool = false, sessionInactive: Bool = false,
        displaysAsleep: Bool = false, panelOnEdge: Bool = false
    ) {
        self.screenLocked = screenLocked
        self.screenSaver = screenSaver
        self.sessionInactive = sessionInactive
        self.displaysAsleep = displaysAsleep
        self.panelOnEdge = panelOnEdge
    }
}

public enum TouchDecision: Sendable, Equatable {
    case deliver
    case drop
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
            decision = current
            // The wake happens once, at the first sample.
            if down { latched = decision == .wakeAndDrop ? .drop : decision }
        }
        if !down { latched = nil }
        return decision
    }

    private var current: TouchDecision {
        if conditions.displaysAsleep { return .wakeAndDrop }
        if conditions.screenLocked || conditions.screenSaver || conditions.sessionInactive || !conditions.panelOnEdge {
            return .drop
        }
        return .deliver
    }
}
