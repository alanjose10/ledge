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
    /// A gesture moves along one axis only, so one of `dx` and `dy` is 0.
    case scroll(dx: CGFloat = 0, dy: CGFloat, phase: ScrollPhase)
    case page(PageTarget)
    case momentum(dx: CGFloat = 0, dy: CGFloat, phase: MomentumPhase)
    case dragChanged(CGPoint)
    case dragEnded(CGPoint)
}

/// Turns touch samples into press, scroll and page outputs. Points have a top-left origin.
public struct TouchInterpreter {
    private enum Axis {
        case vertical, horizontal

        func position(of point: CGPoint) -> CGFloat {
            self == .vertical ? point.y : point.x
        }

        func scroll(_ delta: CGFloat, _ phase: ScrollPhase) -> TouchOutput {
            self == .vertical ? .scroll(dy: delta, phase: phase) : .scroll(dx: delta, dy: 0, phase: phase)
        }

        func momentum(_ delta: CGFloat, _ phase: MomentumPhase) -> TouchOutput {
            self == .vertical ? .momentum(dy: delta, phase: phase) : .momentum(dx: delta, dy: 0, phase: phase)
        }
    }

    private enum State {
        case idle
        /// `sideScroll`: the touch started on a side-scroll target, so a horizontal move scrolls and gives no page.
        case pressing(start: CGPoint, time: TimeInterval, pressed: Bool, sideScroll: Bool)
        case locked(start: CGPoint, pressed: Bool)
        case undecided(start: CGPoint, sideScroll: Bool)
        case swiping(start: CGPoint)
        case scrolling(axis: Axis, last: CGFloat, window: VelocityWindow)
        case targetPressing(start: CGPoint, time: TimeInterval, held: Bool)
        case dragging(last: CGPoint)
        /// A stop touch on a drag target. It gives no output up to its lift.
        case inert
        case coasting(axis: Axis, curve: MomentumCurve, liftTime: TimeInterval, sentUntil: TimeInterval)
    }

    private var state: State = .idle
    /// Set when a touch stopped the momentum. That touch gives no press.
    private var stopMark = false
    private let unit: CGFloat

    public init(unit: CGFloat) {
        self.unit = unit
    }

    /// The caller reads `onDragTarget` and `onSideScrollTarget` at the first sample of a touch. A drag target wins.
    public mutating func handle(
        down: Bool, point: CGPoint, time: TimeInterval, onDragTarget: Bool = false, onSideScrollTarget: Bool = false
    ) -> [TouchOutput] {
        switch state {
        case .idle:
            guard down else { return [] }
            let side = onSideScrollTarget && !onDragTarget
            if stopMark {
                stopMark = false
                state = onDragTarget ? .inert : .pressing(start: point, time: time, pressed: false, sideScroll: side)
                return []
            }
            if onDragTarget {
                state = .targetPressing(start: point, time: time, held: false)
                return [.press(point)]
            }
            state = .pressing(start: point, time: time, pressed: true, sideScroll: side)
            return [.press(point)]

        case .pressing(let start, let startTime, let pressed, let side):
            guard down else {
                state = .idle
                // A fast flick can end past the slop with no sample in between.
                if distance(from: start, to: point) > TouchTuning.slop * unit {
                    let horizontal = abs(point.x - start.x) >= TouchTuning.axisRatio * abs(point.y - start.y)
                    return cancel(pressed) + (horizontal && !side ? swipeOutput(start: start, end: point) : [])
                }
                return pressed ? [.release(start)] : []
            }
            if distance(from: start, to: point) > TouchTuning.slop * unit {
                state = .undecided(start: start, sideScroll: side)
                return cancel(pressed) + decideAxis(start: start, point: point, time: time, sideScroll: side)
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

        case .undecided(let start, let side):
            guard down else {
                state = .idle
                return []
            }
            return decideAxis(start: start, point: point, time: time, sideScroll: side)

        case .swiping(let start):
            guard down else {
                state = .idle
                return swipeOutput(start: start, end: point)
            }
            return []

        case .scrolling(let axis, let last, var window):
            guard down else {
                let ended = axis.scroll(0, .ended)
                guard let curve = MomentumCurve(velocity: window.velocity(unit: unit), unit: unit) else {
                    state = .idle
                    return [ended]
                }
                let first = TouchTuning.momentumFirstStep
                state = .coasting(axis: axis, curve: curve, liftTime: time, sentUntil: first)
                return [ended, axis.momentum(curve.distance(at: first), .begin)]
            }
            let position = axis.position(of: point)
            window.add(position: position, time: time)
            state = .scrolling(axis: axis, last: position, window: window)
            let delta = position - last
            return delta == 0 ? [] : [axis.scroll(delta, .changed)]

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
            return stopped + handle(
                down: true, point: point, time: time, onDragTarget: onDragTarget, onSideScrollTarget: onSideScrollTarget)
        }
    }

    /// True while the caller must send `tick(time:)` at each frame.
    public var needsFrames: Bool {
        if case .coasting = state { return true }
        return false
    }

    /// The signed start speed of the coast in points per second. Nil when no momentum runs.
    public var flingVelocity: CGFloat? {
        if case .coasting(_, let curve, _, _) = state { return curve.velocity }
        return nil
    }

    /// Gives the momentum steps up to `time`. The sum of the steps does not depend on the tick rate.
    public mutating func tick(time: TimeInterval) -> [TouchOutput] {
        guard case .coasting(let axis, let curve, let liftTime, let sentUntil) = state else { return [] }
        let elapsed = min(time - liftTime, curve.duration)
        guard elapsed > sentUntil else { return [] }
        let delta = curve.distance(at: elapsed) - curve.distance(at: sentUntil)
        if elapsed >= curve.duration {
            state = .idle
            return [axis.momentum(delta, .end)]
        }
        state = .coasting(axis: axis, curve: curve, liftTime: liftTime, sentUntil: elapsed)
        return [axis.momentum(delta, .continue)]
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
        case .pressing(_, _, let pressed, _), .locked(_, let pressed): return cancel(pressed)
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

    private mutating func decideAxis(
        start: CGPoint, point: CGPoint, time: TimeInterval, sideScroll: Bool
    ) -> [TouchOutput] {
        let dx = abs(point.x - start.x)
        let dy = abs(point.y - start.y)
        if dy >= TouchTuning.axisRatio * dx {
            return beginScroll(.vertical, start: start, point: point, time: time)
        }
        if dx >= TouchTuning.axisRatio * dy {
            if sideScroll { return beginScroll(.horizontal, start: start, point: point, time: time) }
            state = .swiping(start: start)
        }
        return []
    }

    private mutating func beginScroll(_ axis: Axis, start: CGPoint, point: CGPoint, time: TimeInterval) -> [TouchOutput] {
        let position = axis.position(of: point)
        var window = VelocityWindow()
        window.add(position: position, time: time)
        state = .scrolling(axis: axis, last: position, window: window)
        return [axis.scroll(position - axis.position(of: start), .began)]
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
