import Foundation

/// Joins the sleep notifications with direct reads of the displays.
public struct IdleMonitor: Sendable {
    public static let pollInterval: Duration = .seconds(30)

    private var tracker = IdleTracker()
    /// The corrected state. The touch gate uses it too, so that the tiles and the touches always agree.
    public private(set) var displaysAsleep = false

    public init() {}

    /// A sleep or wake notification.
    public mutating func displaysChanged(asleep: Bool) {
        displaysAsleep = asleep
    }

    /// A direct read, at the start and at each poll: the notifications report only changes, and one can go missing.
    /// Nil means that no display could be read. The last known state then stays.
    public mutating func displaysRead(asleep: Bool?) {
        if let asleep { displaysAsleep = asleep }
    }

    public mutating func update(
        hasTarget: Bool, simulatorShown: Bool, webWindowOpen: Bool, now: TimeInterval
    ) -> DashboardActivity {
        tracker.update(
            .init(
                displaysAsleep: displaysAsleep, hasTarget: hasTarget, simulatorShown: simulatorShown,
                webWindowOpen: webWindowOpen),
            now: now)
    }
}
