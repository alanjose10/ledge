import AppKit
import LedgeCore
import Testing

/// The AppKit contract that the panel scroll events need. `PanelTouchSink` makes each scroll event as below.
@Suite @MainActor struct ScrollEventContractTests {
    // Checks that a windowless scroll event with these values gives AppKit the window point and the uptime.
    // WebKit routes the event to the inner scroller under `locationInWindow`, and it snaps a momentum rubber band back
    // only when the momentum events have timestamps.
    @Test func windowlessEventGivesWindowPointAndTime() throws {
        let edge = CGRect(x: 1272, y: -720, width: 2560, height: 720)
        let windowPoint = TouchMapping.windowPoint(CGPoint(x: 2000, y: 300), height: edge.height)
        let event = try #require(
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0))
        // AppKit flips the point with the height of the primary display of this Mac, as `PanelTouchSink` does.
        // A fixed height makes the test fail on a Mac with a different display, for example a CI runner.
        let primary = try #require(NSScreen.screens.first)
        event.location = ScrollEventValues.windowlessLocation(windowPoint: windowPoint, primaryHeight: primary.frame.height)
        event.timestamp = ScrollEventValues.timestamp(uptime: 93630.5)

        let scroll = try #require(NSEvent(cgEvent: event))
        #expect(scroll.window == nil)
        #expect(scroll.locationInWindow == CGPoint(x: 2000, y: 420))
        #expect(abs(scroll.timestamp - 93630.5) < 1e-6)
    }

    // Checks that the second wheel of a two-wheel pixel event gives AppKit a horizontal delta with the same sign,
    // and that the scroll phase stays. A finger that moves right thus moves the content right.
    @Test func secondWheelGivesHorizontalDelta() throws {
        let event = try #require(
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 7, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: ScrollEventValues.scrollPhase(.began))
        let scroll = try #require(NSEvent(cgEvent: event))
        #expect(scroll.scrollingDeltaX == 7)
        #expect(scroll.scrollingDeltaY == 0)
        #expect(scroll.hasPreciseScrollingDeltas)
        #expect(scroll.phase == .began)
    }
}
