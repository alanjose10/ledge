import CoreGraphics
import Foundation

/// Rounds the scroll steps of one gesture to whole pixels. It keeps the rest for the next step.
public struct ScrollRounder: Sendable, Equatable {
    private var rest: CGFloat = 0

    public init() {}

    /// `starts` clears the rest before the add. `ends` clears the rest after the round.
    public mutating func whole(_ dy: CGFloat, starts: Bool, ends: Bool) -> Int32 {
        if starts { rest = 0 }
        let total = dy + rest
        guard !total.isNaN else {
            rest = 0
            return 0
        }
        let delta = total.rounded()
        rest = ends || !total.isFinite ? 0 : total - delta
        return Int32(min(max(delta, CGFloat(Int32.min)), CGFloat(Int32.max)))
    }
}

/// The values of the fields of a scroll `CGEvent`.
public enum ScrollEventValues {
    public static func scrollPhase(_ phase: ScrollPhase) -> Int64 {
        switch phase {
        case .began: 1
        case .changed: 2
        case .ended: 4
        }
    }

    public static func momentumPhase(_ phase: MomentumPhase) -> Int64 {
        switch phase {
        case .begin: 1
        case .continue: 2
        case .end: 3
        }
    }

    /// The `CGEvent.timestamp` in nanoseconds for `uptime`, the seconds since the system start. AppKit reads it as
    /// `NSEvent.timestamp`. A new `CGEvent` has 0. With 0 on its momentum events, WebKit never snaps a rubber band
    /// back. A positive uptime thus never gives 0. A bad uptime gives 0.
    public static func timestamp(uptime: TimeInterval) -> UInt64 {
        guard uptime > 0 else { return 0 }
        let nanoseconds = (uptime * 1e9).rounded()
        guard nanoseconds < Double(UInt64.max) else { return UInt64.max }
        return max(UInt64(nanoseconds), 1)
    }

    /// The Quartz location for a scroll event that has no window, so that its `locationInWindow` is `windowPoint`.
    /// AppKit gives the global AppKit point of such an event as `locationInWindow`. WebKit reads that value as a point
    /// in the window, and sends the event to the inner scroller under it.
    public static func windowlessLocation(windowPoint: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: windowPoint.x, y: primaryHeight - windowPoint.y)
    }
}

/// Keeps the target of one scroll gesture, from its `began` up to the end of its momentum.
/// A scroll `ended` does not clear the target, because momentum can follow. The next `began` picks again.
/// A `began` with no target drops the whole gesture.
public struct GestureTarget<Target> {
    public private(set) var current: Target?

    public init() {}

    /// Returns the target for this scroll event, or nil to drop it. `pick` runs only at `began`.
    public mutating func scroll(_ phase: ScrollPhase, pick: () -> Target?) -> Target? {
        if phase == .began { current = pick() }
        return current
    }

    /// Returns the target for this momentum event, or nil to drop it. The target is clear after an `end`.
    public mutating func momentum(_ phase: MomentumPhase) -> Target? {
        let target = current
        if phase == .end { current = nil }
        return target
    }
}

extension GestureTarget: Sendable where Target: Sendable {}
extension GestureTarget: Equatable where Target: Equatable {}
