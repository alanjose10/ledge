import CoreGraphics
import Testing
@testable import EdgeCore

@Suite struct ScrollEventsTests {
    // Checks that the rounder keeps the rest between calls, and that starts and ends clear it.
    @Test func rounderKeepsRest() {
        var rounder = ScrollRounder()
        var sum: Int32 = 0
        for _ in 0..<10 { sum += rounder.whole(0.3, starts: false, ends: false) }
        #expect(sum == 3)

        var started = ScrollRounder()
        #expect(started.whole(0.4, starts: false, ends: false) == 0)
        #expect(started.whole(0.2, starts: true, ends: false) == 0)

        var ended = ScrollRounder()
        #expect(ended.whole(0.3, starts: false, ends: false) == 0)
        #expect(ended.whole(0.3, starts: false, ends: true) == 1)
        #expect(ended.whole(0.6, starts: false, ends: false) == 1)
    }

    // Checks that a huge step clamps to the Int32 range and a NaN step gives 0 and leaves no rest.
    @Test func rounderClamps() {
        var rounder = ScrollRounder()
        #expect(rounder.whole(1e12, starts: true, ends: false) == Int32.max)
        #expect(rounder.whole(-1e12, starts: true, ends: false) == Int32.min)
        #expect(rounder.whole(.infinity, starts: true, ends: false) == Int32.max)
        #expect(rounder.whole(.nan, starts: false, ends: false) == 0)
        #expect(rounder.whole(0.6, starts: false, ends: false) == 1)
    }

    // Checks the six phase values of the scroll events.
    @Test func phaseValues() {
        #expect(ScrollEventValues.scrollPhase(.began) == 1)
        #expect(ScrollEventValues.scrollPhase(.changed) == 2)
        #expect(ScrollEventValues.scrollPhase(.ended) == 4)
        #expect(ScrollEventValues.momentumPhase(.begin) == 1)
        #expect(ScrollEventValues.momentumPhase(.continue) == 2)
        #expect(ScrollEventValues.momentumPhase(.end) == 3)
    }

    // Checks that an uptime from the Mac of the owner gives the same instant in nanoseconds, never 0.
    @Test func timestampInNanoseconds() {
        #expect(ScrollEventValues.timestamp(uptime: 93630.544856541) == 93_630_544_856_541)
        #expect(ScrollEventValues.timestamp(uptime: 0.000_000_000_4) == 1)
    }

    // Checks that a bad uptime gives 0 and does not crash, and that a huge uptime clamps.
    @Test func timestampBadValues() {
        #expect(ScrollEventValues.timestamp(uptime: -1) == 0)
        #expect(ScrollEventValues.timestamp(uptime: .nan) == 0)
        #expect(ScrollEventValues.timestamp(uptime: -.infinity) == 0)
        #expect(ScrollEventValues.timestamp(uptime: .infinity) == UInt64.max)
        #expect(ScrollEventValues.timestamp(uptime: 1e30) == UInt64.max)
    }

    // Checks the location for a touch on the owner's Edge (1272, -720, 2560 x 720) below a primary display 1440 high.
    // A windowless event reads its location as a global AppKit point, so that point must be the window point.
    @Test func windowlessLocationOnEdge() {
        let edge = CGRect(x: 1272, y: -720, width: 2560, height: 720)
        let windowPoint = TouchMapping.windowPoint(CGPoint(x: 2000, y: 300), height: edge.height)
        let location = ScrollEventValues.windowlessLocation(windowPoint: windowPoint, primaryHeight: 1440)
        #expect(location == CGPoint(x: 2000, y: 1020))
        // The global Quartz point of the touch is not the right location: as a window point, it is outside the panel.
        let global = TouchMapping.quartzPoint(CGPoint(x: 2000, y: 300), screenFrame: edge, primaryHeight: 1440)
        #expect(global != location)
    }

    // Checks that the target of a began stays through the gesture and its momentum, and that a momentum end clears it.
    @Test func gestureKeepsTarget() {
        var gesture = GestureTarget<String>()
        var picks = 0
        let pick: () -> String? = { picks += 1; return "A" }
        #expect(gesture.scroll(.began, pick: pick) == "A")
        #expect(gesture.scroll(.changed, pick: pick) == "A")
        #expect(gesture.scroll(.ended, pick: pick) == "A")
        #expect(gesture.momentum(.begin) == "A")
        #expect(gesture.momentum(.continue) == "A")
        #expect(gesture.momentum(.end) == "A")
        #expect(picks == 1)
        #expect(gesture.momentum(.continue) == nil)
        #expect(gesture.scroll(.changed, pick: pick) == nil)
        #expect(picks == 1)
    }

    // Checks that an ended with no momentum keeps the target, and the next began picks again.
    @Test func endedKeepsUntilNextBegan() {
        var gesture = GestureTarget<String>()
        #expect(gesture.scroll(.began) { "A" } == "A")
        #expect(gesture.scroll(.ended) { "X" } == "A")
        #expect(gesture.momentum(.begin) == "A")
        #expect(gesture.scroll(.began) { "B" } == "B")
        #expect(gesture.scroll(.changed) { "X" } == "B")
    }

    // Checks that a began with no target drops the whole gesture, also after a kept target of an earlier gesture.
    @Test func dropHoldsForGesture() {
        var gesture = GestureTarget<String>()
        #expect(gesture.scroll(.began) { "A" } == "A")
        #expect(gesture.scroll(.ended) { "X" } == "A")
        #expect(gesture.scroll(.began) { nil } == nil)
        #expect(gesture.scroll(.changed) { "X" } == nil)
        #expect(gesture.scroll(.ended) { "X" } == nil)
        #expect(gesture.momentum(.begin) == nil)
        #expect(gesture.momentum(.end) == nil)
    }
}
