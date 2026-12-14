import CoreGraphics
import Foundation

/// The recent positions of one touch along the scroll axis. It gives the speed of the finger at the release.
public struct VelocityWindow: Sendable, Equatable {
    private var samples: [(y: CGFloat, time: TimeInterval)] = []

    public init() {}

    public mutating func add(position y: CGFloat, time: TimeInterval) {
        if let newest = samples.last, time < newest.time {
            // The clock went back. Old samples no longer describe this touch.
            samples.removeAll()
        }
        samples.append((y, time))
        samples.removeAll { time - $0.time > TouchTuning.velocityWindowSeconds }
        if samples.count > TouchTuning.velocitySampleLimit {
            samples.removeFirst(samples.count - TouchTuning.velocitySampleLimit)
        }
    }

    /// Points per second, signed. The result stays within the fling speed limit.
    public func velocity(unit: CGFloat) -> CGFloat {
        guard let oldest = samples.first, let newest = samples.last, samples.count >= 2 else { return 0 }
        let span = newest.time - oldest.time
        guard span > 0 else { return 0 }
        let limit = TouchTuning.maxFlingSpeed * unit
        return min(max((newest.y - oldest.y) / CGFloat(span), -limit), limit)
    }

    public static func == (lhs: VelocityWindow, rhs: VelocityWindow) -> Bool {
        lhs.samples.count == rhs.samples.count
            && zip(lhs.samples, rhs.samples).allSatisfy { $0.y == $1.y && $0.time == $1.time }
    }
}

/// The exponential slowdown of a fling: v(t) = v0 × r^(t × 1000).
public struct MomentumCurve: Sendable, Equatable {
    public let velocity: CGFloat
    public let duration: TimeInterval

    /// Returns nil when the fling is too slow. The caller limits the speed.
    public init?(velocity: CGFloat, unit: CGFloat) {
        let speed = abs(velocity)
        guard speed >= TouchTuning.minFlingSpeed * unit else { return nil }
        self.velocity = velocity
        let stop = TouchTuning.momentumStopSpeed * unit
        let seconds = log(stop / speed) / log(TouchTuning.momentumDecayPerMs) / 1000
        duration = min(max(seconds, 0), TouchTuning.momentumMaxSeconds)
    }

    /// The signed distance in points. `t` stays within 0 to `duration`.
    public func distance(at t: TimeInterval) -> CGFloat {
        let clamped = min(max(t, 0), duration)
        let r = TouchTuning.momentumDecayPerMs
        return velocity * (pow(r, CGFloat(clamped * 1000)) - 1) / (1000 * log(r))
    }
}
