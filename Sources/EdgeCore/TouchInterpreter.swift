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

public enum TouchOutput: Sendable, Equatable {
    case press(CGPoint)
    case release(CGPoint)
    case cancelPress
    case scroll(dy: CGFloat, phase: ScrollPhase)
    case page(PageTarget)
}

/// Turns touch samples into press, scroll and page outputs. Points have a top-left origin.
public struct TouchInterpreter {
    private enum State {
        case idle
        case pressing(start: CGPoint, time: TimeInterval)
        case locked(start: CGPoint)
        case undecided(start: CGPoint)
        case swiping(start: CGPoint)
        case scrolling(lastY: CGFloat)
    }

    private var state: State = .idle
    private let unit: CGFloat

    public init(unit: CGFloat) {
        self.unit = unit
    }

    public mutating func handle(down: Bool, point: CGPoint, time: TimeInterval) -> [TouchOutput] {
        switch state {
        case .idle:
            guard down else { return [] }
            state = .pressing(start: point, time: time)
            return [.press(point)]

        case .pressing(let start, let startTime):
            guard down else {
                state = .idle
                // A fast flick can end past the slop with no sample in between.
                if distance(from: start, to: point) > TouchTuning.slop * unit {
                    let horizontal = abs(point.x - start.x) >= TouchTuning.axisRatio * abs(point.y - start.y)
                    return [.cancelPress] + (horizontal ? swipeOutput(start: start, end: point) : [])
                }
                return [.release(start)]
            }
            if distance(from: start, to: point) > TouchTuning.slop * unit {
                state = .undecided(start: start)
                return [.cancelPress] + decideAxis(start: start, point: point)
            }
            if time - startTime >= TouchTuning.holdSeconds {
                state = .locked(start: start)
            }
            return []

        case .locked:
            guard down else {
                state = .idle
                return [.cancelPress]
            }
            return []

        case .undecided(let start):
            guard down else {
                state = .idle
                return []
            }
            return decideAxis(start: start, point: point)

        case .swiping(let start):
            guard down else {
                state = .idle
                return swipeOutput(start: start, end: point)
            }
            return []

        case .scrolling(let lastY):
            guard down else {
                state = .idle
                return [.scroll(dy: 0, phase: .ended)]
            }
            state = .scrolling(lastY: point.y)
            let dy = point.y - lastY
            return dy == 0 ? [] : [.scroll(dy: dy, phase: .changed)]
        }
    }

    public mutating func reset() -> [TouchOutput] {
        defer { state = .idle }
        switch state {
        case .pressing, .locked: return [.cancelPress]
        case .scrolling: return [.scroll(dy: 0, phase: .ended)]
        case .idle, .undecided, .swiping: return []
        }
    }

    private mutating func decideAxis(start: CGPoint, point: CGPoint) -> [TouchOutput] {
        let dx = abs(point.x - start.x)
        let dy = abs(point.y - start.y)
        if dy >= TouchTuning.axisRatio * dx {
            state = .scrolling(lastY: point.y)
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
