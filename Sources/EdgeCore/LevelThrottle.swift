import Foundation

/// Gaps between two writes, for the callers of `LevelThrottle`.
public enum LevelGaps {
    /// The Edge drops a DDC write that follows the last one by less than this.
    public static let edgeBrightnessGap: TimeInterval = 0.05
    public static let frameGap: TimeInterval = 1.0 / 60
}

public struct ThrottledValue<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var final: Bool

    public init(value: Value, final: Bool) {
        self.value = value
        self.final = final
    }
}

/// Keeps the newest offered value and releases it at most once for each gap.
/// The caller supplies the time, so a test needs no clock.
public struct LevelThrottle<Value: Sendable & Equatable>: Sendable, Equatable {
    private let gap: TimeInterval
    private var waiting: ThrottledValue<Value>?
    private var lastSent: TimeInterval?

    public init(gap: TimeInterval) {
        self.gap = gap
    }

    public mutating func offer(_ value: Value, final: Bool) {
        waiting = ThrottledValue(value: value, final: final)
    }

    public mutating func take(now: TimeInterval) -> ThrottledValue<Value>? {
        guard let waiting, nextTime().map({ now >= $0 }) == true else { return nil }
        self.waiting = nil
        lastSent = now
        return waiting
    }

    /// The time at which `take` can return the waiting value. `nil` when no value waits.
    public func nextTime() -> TimeInterval? {
        guard waiting != nil else { return nil }
        return lastSent.map { $0 + gap } ?? -.infinity
    }
}
