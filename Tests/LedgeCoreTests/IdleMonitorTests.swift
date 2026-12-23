import Testing
@testable import LedgeCore

@Suite struct IdleMonitorTests {
    private func activity(_ monitor: inout IdleMonitor) -> DashboardActivity {
        monitor.update(hasTarget: true, simulatorShown: false, webWindowOpen: false, now: 0)
    }

    // An app that starts while the displays sleep gets no notification, so the first read must start the idle time.
    @Test func startWithSleepingDisplaysPauses() {
        var monitor = IdleMonitor()
        #expect(activity(&monitor) == .active)
        monitor.displaysRead(asleep: true)
        #expect(activity(&monitor) == .paused)
    }

    // A read of awake displays ends the idle time, so a missed wake notification cannot keep the dashboard black.
    @Test func wakeWithoutNotificationEndsIdle() {
        var monitor = IdleMonitor()
        monitor.displaysChanged(asleep: true)
        #expect(activity(&monitor) == .paused)
        monitor.displaysRead(asleep: false)
        #expect(activity(&monitor) == .active)
    }

    // A read that fails keeps the state of the last notification.
    @Test func unknownReadKeepsTheState() {
        var monitor = IdleMonitor()
        monitor.displaysChanged(asleep: true)
        monitor.displaysRead(asleep: nil)
        #expect(activity(&monitor) == .paused)
        monitor.displaysChanged(asleep: false)
        monitor.displaysRead(asleep: nil)
        #expect(activity(&monitor) == .active)
    }

    // The touch gate gets the corrected state too. Else the tiles come back after a missed wake, but no touch works.
    @Test func readCorrectsTheTouchGate() {
        var monitor = IdleMonitor()
        monitor.displaysChanged(asleep: true)
        monitor.displaysRead(asleep: false)
        var awake = TouchGate()
        awake.conditions = SessionConditions(displaysAsleep: monitor.displaysAsleep, panelOnEdge: true)
        #expect(awake.decide(down: true) == .deliver)

        var started = IdleMonitor()
        started.displaysRead(asleep: true)
        var asleep = TouchGate()
        asleep.conditions = SessionConditions(displaysAsleep: started.displaysAsleep, panelOnEdge: true)
        #expect(asleep.decide(down: true) == .wakeAndDrop)
    }
}
