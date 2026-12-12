import CoreGraphics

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

/// The values of the scroll phase fields of a `CGEvent`.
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
