import Testing
@testable import LedgeCore

@Suite struct IdleTrackerTests {
    private let edge = IdleTracker.Inputs(hasTarget: true)
    private let asleep = IdleTracker.Inputs(displaysAsleep: true, hasTarget: true)

    // A visible Edge is active. Sleeping displays pause it, also with an open simulator.
    @Test func displaySleepPauses() {
        var tracker = IdleTracker()
        #expect(tracker.update(edge, now: 0) == .active)
        #expect(tracker.update(asleep, now: 1) == .paused)
        var simulator = IdleTracker()
        #expect(simulator.update(.init(displaysAsleep: true, simulatorShown: true), now: 0) == .paused)
    }

    // With no target display, only an open simulator keeps the dashboard active.
    @Test func missingEdgePausesUnlessSimulatorShows() {
        var tracker = IdleTracker()
        #expect(tracker.update(.init(), now: 0) == .paused)
        #expect(tracker.update(.init(simulatorShown: true), now: 1) == .active)
    }

    // The unload comes at 600 s of idle, not before, and a change of the idle reason does not restart the time.
    @Test func unloadsAfterTenMinutes() {
        var tracker = IdleTracker()
        _ = tracker.update(asleep, now: 100)
        #expect(tracker.update(.init(), now: 699.9) == .paused)
        #expect(tracker.update(asleep, now: 700) == .unloaded)
    }

    // A wake makes the dashboard active at once, and the next idle time starts from zero.
    @Test func wakeEndsIdleAndResetsTheTime() {
        var tracker = IdleTracker()
        _ = tracker.update(asleep, now: 0)
        #expect(tracker.update(asleep, now: 600) == .unloaded)
        #expect(tracker.update(edge, now: 601) == .active)
        #expect(tracker.update(asleep, now: 602) == .paused)
    }

    // An open web tile window prevents the unload. After it closes, the unload comes at the next update.
    @Test func openWebWindowPreventsUnload() {
        var tracker = IdleTracker()
        var inputs = asleep
        inputs.webWindowOpen = true
        _ = tracker.update(inputs, now: 0)
        #expect(tracker.update(inputs, now: 5000) == .paused)
        #expect(tracker.update(asleep, now: 5030) == .unloaded)
    }
}
