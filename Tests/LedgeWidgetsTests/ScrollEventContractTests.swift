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
        event.location = ScrollEventValues.windowlessLocation(windowPoint: windowPoint, primaryHeight: 1440)
        event.timestamp = ScrollEventValues.timestamp(uptime: 93630.5)

        let scroll = try #require(NSEvent(cgEvent: event))
        #expect(scroll.window == nil)
        #expect(scroll.locationInWindow == CGPoint(x: 2000, y: 420))
        #expect(abs(scroll.timestamp - 93630.5) < 1e-6)
    }
}
