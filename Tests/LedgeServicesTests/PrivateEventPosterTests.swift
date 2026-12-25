import CoreGraphics
import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

/// The values of the events for a window of another app. Each test reads the event and posts nothing.
@Suite struct PrivateEventPosterTests {
    private static let uptime: TimeInterval = 93630.5
    private static let stamp: UInt64 = 93_630_500_000_000
    private static let point = CGPoint(x: 3000, y: 1500)

    private func event(_ kind: OtherAppEvent.Kind) -> OtherAppEvent {
        OtherAppEvent(
            kind: kind, pid: 501, windowNumber: 77, globalPoint: Self.point, windowLocation: CGPoint(x: 200, y: 60))
    }

    private func made(_ kind: OtherAppEvent.Kind, uptime: TimeInterval = PrivateEventPosterTests.uptime) throws -> CGEvent {
        try #require(PrivateEventPoster.cgEvent(for: event(kind), uptime: uptime))
    }

    // Checks that a scroll event of a drag has the uptime as its timestamp, with its delta, phase and point.
    @Test func scrollHasTimestamp() throws {
        let scroll = try made(.scroll(dy: -12, scrollPhase: ScrollEventValues.scrollPhase(.changed), momentumPhase: 0))
        #expect(scroll.timestamp == Self.stamp)
        #expect(scroll.type == CGEventType.scrollWheel)
        #expect(scroll.location == Self.point)
        #expect(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -12)
        #expect(scroll.getIntegerValueField(.scrollWheelEventScrollPhase) == 2)
        #expect(scroll.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0)
    }

    // Checks that each momentum event of a fling has the uptime as its timestamp. WebKit needs it for the spring-back.
    @Test(arguments: [MomentumPhase.begin, .continue, .end])
    func momentumHasTimestamp(phase: MomentumPhase) throws {
        let value = ScrollEventValues.momentumPhase(phase)
        let scroll = try made(.scroll(dy: 4, scrollPhase: 0, momentumPhase: value))
        #expect(scroll.timestamp == Self.stamp)
        #expect(scroll.getIntegerValueField(.scrollWheelEventMomentumPhase) == value)
        #expect(scroll.getIntegerValueField(.scrollWheelEventScrollPhase) == 0)
    }

    // Checks that the down and the up of a tap have the uptime as their timestamp, with the click values.
    @Test func tapHasTimestamp() throws {
        let down = try made(.mouseDown)
        #expect(down.timestamp == Self.stamp)
        #expect(down.type == CGEventType.leftMouseDown)
        #expect(down.location == Self.point)
        #expect(down.getIntegerValueField(.mouseEventClickState) == 1)
        #expect(down.getDoubleValueField(.mouseEventPressure) == 1)

        let up = try made(.mouseUp)
        #expect(up.timestamp == Self.stamp)
        #expect(up.type == CGEventType.leftMouseUp)
        #expect(up.location == Self.point)
        #expect(up.getIntegerValueField(.mouseEventClickState) == 1)
    }

    // Checks that a later uptime gives a later timestamp, so the events of a fling stay in time order.
    @Test func laterUptimeGivesLaterTimestamp() throws {
        let kind = OtherAppEvent.Kind.scroll(dy: 4, scrollPhase: 0, momentumPhase: 2)
        let first = try made(kind, uptime: 93630.5)
        let second = try made(kind, uptime: 93630.516)
        #expect(second.timestamp - first.timestamp == 16_000_000)
    }

    // Checks that each event carries the window number in the field that AppKit reads as its window number.
    @Test(arguments: [OtherAppEvent.Kind.mouseDown, .mouseUp, .scroll(dy: 1, scrollPhase: 1, momentumPhase: 0)])
    func eventCarriesWindowNumber(kind: OtherAppEvent.Kind) throws {
        let field = try #require(CGEventField(rawValue: 51))
        #expect(try made(kind).getIntegerValueField(field) == 77)
    }

    // Checks that the down and the up of a tap also name the window under the pointer.
    @Test(arguments: [OtherAppEvent.Kind.mouseDown, .mouseUp])
    func tapNamesWindowUnderPointer(kind: OtherAppEvent.Kind) throws {
        let cgEvent = try made(kind)
        #expect(cgEvent.getIntegerValueField(.mouseEventWindowUnderMousePointer) == 77)
        #expect(cgEvent.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent) == 77)
    }
}
