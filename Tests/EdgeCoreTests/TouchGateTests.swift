import Testing
@testable import EdgeCore

@Suite struct TouchGateTests {
    private func gate(_ change: (inout SessionConditions) -> Void = { _ in }) -> TouchGate {
        var gate = TouchGate()
        gate.conditions.panelOnEdge = true
        change(&gate.conditions)
        return gate
    }

    // Checks that a touch with no condition set is delivered, up to the release.
    @Test func deliversWhenClear() {
        var gate = gate()
        #expect(gate.decide(down: true) == .deliver)
        #expect(gate.decide(down: true) == .deliver)
        #expect(gate.decide(down: false) == .deliver)
    }

    // Checks that each of the four conditions, and a panel that is not on the Edge, drops the touch.
    @Test func dropsForEachCondition() {
        var locked = gate { $0.screenLocked = true }
        #expect(locked.decide(down: true) == .drop)
        var saver = gate { $0.screenSaver = true }
        #expect(saver.decide(down: true) == .drop)
        var inactive = gate { $0.sessionInactive = true }
        #expect(inactive.decide(down: true) == .drop)
        var elsewhere = gate { $0.panelOnEdge = false }
        #expect(elsewhere.decide(down: true) == .drop)
        var all = gate { $0.screenLocked = true; $0.screenSaver = true; $0.sessionInactive = true }
        #expect(all.decide(down: true) == .drop)
    }

    // Checks that sleeping displays give one wake at the first sample, and a drop for the rest, also for the next touch while asleep.
    @Test func asleepWakesOnce() {
        var gate = gate { $0.displaysAsleep = true }
        #expect(gate.decide(down: true) == .wakeAndDrop)
        #expect(gate.decide(down: true) == .drop)
        #expect(gate.decide(down: false) == .drop)
        #expect(gate.decide(down: true) == .wakeAndDrop)
    }

    // Checks that sleep wins over the other conditions.
    @Test func asleepComesFirst() {
        var gate = gate { $0.displaysAsleep = true; $0.screenLocked = true; $0.panelOnEdge = false }
        #expect(gate.decide(down: true) == .wakeAndDrop)
    }

    // Checks that the first sample decides for the whole touch, and the next touch sees the new condition.
    @Test func latchesUntilRelease() {
        var gate = gate()
        #expect(gate.decide(down: true) == .deliver)
        gate.conditions.screenLocked = true
        #expect(gate.decide(down: true) == .deliver)
        #expect(gate.decide(down: false) == .deliver)
        #expect(gate.decide(down: true) == .drop)
    }

    // Checks that a dropped touch stays dropped when the conditions clear during the touch.
    @Test func droppedTouchStaysDropped() {
        var gate = gate { $0.screenLocked = true }
        #expect(gate.decide(down: true) == .drop)
        gate.conditions.screenLocked = false
        #expect(gate.decide(down: true) == .drop)
        #expect(gate.decide(down: false) == .drop)
        #expect(gate.decide(down: true) == .deliver)
    }

    // Checks that a release while idle uses the current conditions and does not start a touch.
    @Test func idleReleaseDoesNotLatch() {
        var gate = gate { $0.screenLocked = true }
        #expect(gate.decide(down: false) == .drop)
        gate.conditions.screenLocked = false
        #expect(gate.decide(down: true) == .deliver)
    }

    // Checks that an unlocked Edge drops a touch while it shows a Space without the panel.
    @Test func unlockedDropsOnOtherSpace() {
        var gate = gate { $0.edgeUnlocked = true; $0.panelSpaceVisible = false }
        #expect(gate.decide(down: true) == .drop)
        #expect(gate.decide(down: false) == .drop)
    }

    // Checks that an unlocked Edge delivers a touch while it shows the panel Space.
    @Test func unlockedDeliversOnPanelSpace() {
        var gate = gate { $0.edgeUnlocked = true; $0.panelSpaceVisible = true }
        #expect(gate.decide(down: true) == .deliver)
    }

    // Checks that a locked Edge ignores the Space input, so the locked state keeps the old behaviour.
    @Test func lockedIgnoresSpace() {
        var gate = gate { $0.edgeUnlocked = false; $0.panelSpaceVisible = false }
        #expect(gate.decide(down: true) == .deliver)
    }

    // Checks that sleep wins over a hidden panel Space: the first touch wakes the displays.
    @Test func asleepWinsOverOtherSpace() {
        var gate = gate { $0.edgeUnlocked = true; $0.panelSpaceVisible = false; $0.displaysAsleep = true }
        #expect(gate.decide(down: true) == .wakeAndDrop)
    }

    // Checks that a Space switch in a touch keeps the decision of its first sample, both ways.
    @Test func spaceSwitchInTouchKeepsDecision() {
        var gate = gate { $0.edgeUnlocked = true }
        #expect(gate.decide(down: true) == .deliver)
        gate.conditions.panelSpaceVisible = false
        #expect(gate.decide(down: true) == .deliver)
        #expect(gate.decide(down: false) == .deliver)
        #expect(gate.decide(down: true) == .drop)
        gate.conditions.panelSpaceVisible = true
        #expect(gate.decide(down: true) == .drop)
        #expect(gate.decide(down: false) == .drop)
        #expect(gate.decide(down: true) == .deliver)
    }
}
