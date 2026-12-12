import CoreGraphics
import Foundation

public enum TouchTuning {
    public static let slop: CGFloat = 10
    public static let holdSeconds: TimeInterval = 0.5
    public static let swipeDistance: CGFloat = 120
    public static let axisRatio: CGFloat = 1.5
    /// The device sends a report about every 8 ms while the finger is down, also when it is still.
    public static let releaseGapSeconds: TimeInterval = 0.1

    // The values below are in points at scale 1. Multiply each by `unit`.
    public static let velocityWindowSeconds: TimeInterval = 0.1
    public static let velocitySampleLimit = 32
    public static let maxFlingSpeed: CGFloat = 6000
    public static let minFlingSpeed: CGFloat = 150
    public static let momentumStopSpeed: CGFloat = 20
    public static let momentumMaxSeconds: TimeInterval = 4
    public static let momentumDecayPerMs: CGFloat = 0.998
    public static let momentumFirstStep: TimeInterval = 1.0 / 60
    public static let dragDeadZone: CGFloat = 4

    /// A longer gap between two samples of a touch means that the release was lost.
    public static func isLostRelease(gap: TimeInterval) -> Bool {
        gap > releaseGapSeconds
    }
}

public enum ScrollPhase: Sendable, Equatable {
    case began, changed, ended
}

public enum MomentumPhase: Sendable, Equatable {
    case begin, `continue`, end
}

public enum TouchOutput: Sendable, Equatable {
    case press(CGPoint)
    case release(CGPoint)
    case cancelPress
    case scroll(dy: CGFloat, phase: ScrollPhase)
    case page(PageTarget)
    case momentum(dy: CGFloat, phase: MomentumPhase)
    case dragChanged(CGPoint)
    case dragEnded(CGPoint)
}

/// Turns touch samples into press, scroll and page outputs. Points have a top-left origin.
public struct TouchInterpreter {
    private enum State {
        case idle
        case pressing(start: CGPoint, time: TimeInterval, pressed: Bool)
        case locked(start: CGPoint, pressed: Bool)
        case undecided(start: CGPoint)
        case swiping(start: CGPoint)
        case scrolling(lastY: CGFloat, window: VelocityWindow)
        case targetPressing(start: CGPoint, time: TimeInterval, held: Bool)
        case dragging(last: CGPoint)
        /// A stop touch on a drag target. It gives no output up to its lift.
        case inert
        case coasting(curve: MomentumCurve, liftTime: TimeInterval, sentUntil: TimeInterval)
    }

    private var state: State = .idle
    /// Set when a touch stopped the momentum. That touch gives no press.
    private var stopMark = false
    private let unit: CGFloat

    public init(unit: CGFloat) {
        self.unit = unit
    }

    public mutating func handle(
        down: Bool, point: CGPoint, time: TimeInterval, onDragTarget: Bool = false
    ) -> [TouchOutput] {
        switch state {
        case .idle:
            guard down else { return [] }
            if stopMark {
                stopMark = false
                state = onDragTarget ? .inert : .pressing(start: point, time: time, pressed: false)
                return []
            }
            if onDragTarget {
                state = .targetPressing(start: point, time: time, held: false)
                return [.press(point)]
            }
            state = .pressing(start: point, time: time, pressed: true)
            return [.press(point)]

        case .pressing(let start, let startTime, let pressed):
            guard down else {
                state = .idle
                // A fast flick can end past the slop with no sample in between.
                if distance(from: start, to: point) > TouchTuning.slop * unit {
                    let horizontal = abs(point.x - start.x) >= TouchTuning.axisRatio * abs(point.y - start.y)
                    return cancel(pressed) + (horizontal ? swipeOutput(start: start, end: point) : [])
                }
                return pressed ? [.release(start)] : []
            }
            if distance(from: start, to: point) > TouchTuning.slop * unit {
                state = .undecided(start: start)
                return cancel(pressed) + decideAxis(start: start, point: point, time: time)
            }
            if time - startTime >= TouchTuning.holdSeconds {
                state = .locked(start: start, pressed: pressed)
            }
            return []

        case .locked(_, let pressed):
            guard down else {
                state = .idle
                return cancel(pressed)
            }
            return []

        case .undecided(let start):
            guard down else {
                state = .idle
                return []
            }
            return decideAxis(start: start, point: point, time: time)

        case .swiping(let start):
            guard down else {
                state = .idle
                return swipeOutput(start: start, end: point)
            }
            return []

        case .scrolling(let lastY, var window):
            guard down else {
                let ended = TouchOutput.scroll(dy: 0, phase: .ended)
                guard let curve = MomentumCurve(velocity: window.velocity(unit: unit), unit: unit) else {
                    state = .idle
                    return [ended]
                }
                let first = TouchTuning.momentumFirstStep
                state = .coasting(curve: curve, liftTime: time, sentUntil: first)
                return [ended, .momentum(dy: curve.distance(at: first), phase: .begin)]
            }
            window.add(y: point.y, time: time)
            state = .scrolling(lastY: point.y, window: window)
            let dy = point.y - lastY
            return dy == 0 ? [] : [.scroll(dy: dy, phase: .changed)]

        case .targetPressing(let start, let startTime, let held):
            guard down else {
                state = .idle
                return held ? [.cancelPress] : [.release(start)]
            }
            if distance(from: start, to: point) > TouchTuning.dragDeadZone * unit {
                state = .dragging(last: point)
                return [.dragChanged(point)]
            }
            if !held, time - startTime >= TouchTuning.holdSeconds {
                state = .targetPressing(start: start, time: startTime, held: true)
            }
            return []

        case .dragging(let last):
            guard down else {
                state = .idle
                return [.dragEnded(last)]
            }
            state = .dragging(last: point)
            return [.dragChanged(point)]

        case .inert:
            if !down { state = .idle }
            return []

        case .coasting:
            guard down else { return [] }
            // A caller that skips stopMomentum() still gets a stop touch.
            let stopped = stopMomentum().outputs
            return stopped + handle(down: true, point: point, time: time, onDragTarget: onDragTarget)
        }
    }

    /// True while the caller must send `tick(time:)` at each frame.
    public var needsFrames: Bool {
        if case .coasting = state { return true }
        return false
    }

    /// The signed start speed of the coast in points per second. Nil when no momentum runs.
    public var flingVelocity: CGFloat? {
        if case .coasting(let curve, _, _) = state { return curve.velocity }
        return nil
    }

    /// Gives the momentum steps up to `time`. The sum of the steps does not depend on the tick rate.
    public mutating func tick(time: TimeInterval) -> [TouchOutput] {
        guard case .coasting(let curve, let liftTime, let sentUntil) = state else { return [] }
        let elapsed = min(time - liftTime, curve.duration)
        guard elapsed > sentUntil else { return [] }
        let dy = curve.distance(at: elapsed) - curve.distance(at: sentUntil)
        if elapsed >= curve.duration {
            state = .idle
            return [.momentum(dy: dy, phase: .end)]
        }
        state = .coasting(curve: curve, liftTime: liftTime, sentUntil: elapsed)
        return [.momentum(dy: dy, phase: .continue)]
    }

    /// Ends a coast. The next touch then gives no press.
    public mutating func stopMomentum() -> (outputs: [TouchOutput], stopped: Bool) {
        guard case .coasting = state else { return ([], false) }
        state = .idle
        stopMark = true
        return ([.momentum(dy: 0, phase: .end)], true)
    }

    public mutating func reset() -> [TouchOutput] {
        defer {
            state = .idle
            stopMark = false
        }
        switch state {
        case .pressing(_, _, let pressed), .locked(_, let pressed): return cancel(pressed)
        case .scrolling: return [.scroll(dy: 0, phase: .ended)]
        case .coasting: return [.momentum(dy: 0, phase: .end)]
        case .targetPressing: return [.cancelPress]
        case .dragging(let last): return [.dragEnded(last)]
        case .idle, .undecided, .swiping, .inert: return []
        }
    }

    private func cancel(_ pressed: Bool) -> [TouchOutput] {
        pressed ? [.cancelPress] : []
    }

    private mutating func decideAxis(start: CGPoint, point: CGPoint, time: TimeInterval) -> [TouchOutput] {
        let dx = abs(point.x - start.x)
        let dy = abs(point.y - start.y)
        if dy >= TouchTuning.axisRatio * dx {
            var window = VelocityWindow()
            window.add(y: point.y, time: time)
            state = .scrolling(lastY: point.y, window: window)
            return [.scroll(dy: point.y - start.y, phase: .began)]
        }
        if dx >= TouchTuning.axisRatio * dy {
            state = .swiping(start: start)
        }
        return []
    }

    private func swipeOutput(start: CGPoint, end: CGPoint) -> [TouchOutput] {
        let dx = end.x - start.x
        let swipe = TouchTuning.swipeDistance * unit
        if dx <= -swipe { return [.page(.next)] }
        if dx >= swipe { return [.page(.previous)] }
        return []
    }

    private func distance(from a: CGPoint, to b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }
}
