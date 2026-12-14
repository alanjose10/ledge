import CoreGraphics
import Foundation

public struct PointerDecision: Sendable, Equatable {
    /// False: the window drops the event.
    public var forward: Bool
    /// True: send a mouse-up far outside each widget before anything else.
    public var cancelPress: Bool
    public var page: PageTarget?

    public init(forward: Bool, cancelPress: Bool = false, page: PageTarget? = nil) {
        self.forward = forward
        self.cancelPress = cancelPress
        self.page = page
    }

    public static let pass = PointerDecision(forward: true)
    public static let drop = PointerDecision(forward: false)
}

public enum TouchEventNumbers {
    /// Event numbers at or above this value come from `PanelTouchSink`.
    public static let base = 1 << 30

    public static func isTouch(_ eventNumber: Int) -> Bool {
        eventNumber >= base
    }
}

public enum ScrollGesturePhase: Sendable, Equatable { case none, began, changed, ended }

public struct ScrollSample: Sendable, Equatable {
    public var dx: CGFloat
    public var dy: CGFloat
    /// `NSEvent.hasPreciseScrollingDeltas`.
    public var precise: Bool
    /// `NSEvent.phase`. `.none` when the phase is empty.
    public var phase: ScrollGesturePhase
    /// True when `NSEvent.momentumPhase` is not empty.
    public var momentum: Bool
    /// `NSEvent.timestamp`.
    public var time: TimeInterval
    /// True when the pointer is over a side-scroll target. The pager reads it only at the start of a gesture.
    public var overSideScroll: Bool

    public init(
        dx: CGFloat, dy: CGFloat, precise: Bool, phase: ScrollGesturePhase, momentum: Bool, time: TimeInterval,
        overSideScroll: Bool = false
    ) {
        self.dx = dx
        self.dy = dy
        self.precise = precise
        self.phase = phase
        self.momentum = momentum
        self.time = time
        self.overSideScroll = overSideScroll
    }
}

/// Turns a mouse drag or a horizontal scroll into a page change. A drag uses the swipe rule of `TouchInterpreter`.
public struct PointerPager {
    private enum State {
        case idle
        /// A slider drag or a vertical drag. The widgets get each event.
        case passing
        case pending(start: CGPoint, downTime: TimeInterval)
        case swiping(start: CGPoint)
    }

    private var state: State = .idle
    private var unit: CGFloat = 1
    // A scroll never changes the drag state, and a drag never changes the scroll state.
    private var scrollOpen = false
    private var scrollSum: CGFloat = 0
    private var scrollPaged = false
    /// Set at the start of a scroll gesture over a side-scroll target. It stays up to the next start, so that the
    /// momentum of the gesture also passes.
    private var scrollPasses = false
    private var lastWheelTime: TimeInterval?

    public init() {}

    /// `point` has a top-left origin in the window content. A drag that starts on a drag target or on a side-scroll
    /// target passes in full.
    public mutating func mouseDown(
        at point: CGPoint, unit: CGFloat, onDragTarget: Bool, onSideScrollTarget: Bool = false, time: TimeInterval
    ) -> PointerDecision {
        self.unit = unit
        state = onDragTarget || onSideScrollTarget ? .passing : .pending(start: point, downTime: time)
        return .pass
    }

    public mutating func mouseDragged(to point: CGPoint, time: TimeInterval) -> PointerDecision {
        switch state {
        case .idle, .passing:
            return .pass
        case .pending(let start, let downTime):
            // A hold runs the button action in `PressTracker`, so a drag after it must not change the page.
            if time - downTime >= TouchTuning.holdSeconds {
                state = .passing
                return .pass
            }
            // WebKit starts a text selection or an image drag inside the slop, so the window drops these events.
            guard hypot(point.x - start.x, point.y - start.y) > TouchTuning.slop * unit else { return .drop }
            if isHorizontal(start: start, end: point) {
                state = .swiping(start: start)
                return PointerDecision(forward: false, cancelPress: true)
            }
            state = .passing
            return .pass
        case .swiping:
            return .drop
        }
    }

    public mutating func mouseUp(at point: CGPoint) -> PointerDecision {
        defer { state = .idle }
        switch state {
        case .idle, .passing:
            return .pass
        case .pending(let start, _):
            // A fast flick can end past the slop with no drag sample in between.
            guard hypot(point.x - start.x, point.y - start.y) > TouchTuning.slop * unit else { return .pass }
            guard isHorizontal(start: start, end: point) else { return .pass }
            return PointerDecision(forward: false, cancelPress: true, page: page(start: start, end: point))
        case .swiping(let start):
            return PointerDecision(forward: false, page: page(start: start, end: point))
        }
    }

    private func isHorizontal(start: CGPoint, end: CGPoint) -> Bool {
        abs(end.x - start.x) >= TouchTuning.axisRatio * abs(end.y - start.y)
    }

    private func page(start: CGPoint, end: CGPoint) -> PageTarget? {
        let dx = end.x - start.x
        let swipe = TouchTuning.swipeDistance * unit
        if dx <= -swipe { return .next }
        if dx >= swipe { return .previous }
        return nil
    }
}

extension PointerPager {
    /// A pause longer than this starts a new gesture for a wheel with no phases.
    public static let wheelGap: TimeInterval = 0.3
    public static let preciseLimit: CGFloat = 60

    public mutating func scroll(_ sample: ScrollSample) -> PointerDecision {
        if sample.momentum {
            return scrollPasses || !isHorizontal(sample) ? .pass : .drop
        }
        switch sample.phase {
        case .began:
            openScroll(sample)
            return .pass
        case .ended:
            scrollOpen = false
            return .pass
        case .changed:
            if !scrollOpen { openScroll(sample) }
        case .none:
            if let last = lastWheelTime, sample.time - last <= Self.wheelGap {
                if !scrollOpen { openScroll(sample) }
            } else {
                openScroll(sample)
            }
            lastWheelTime = sample.time
        }
        guard !scrollPasses, isHorizontal(sample) else { return .pass }
        scrollSum += sample.dx
        // A slow wheel gives fractional line deltas, so any non-zero line delta pages.
        let reached = sample.precise ? abs(scrollSum) >= Self.preciseLimit : abs(scrollSum) > 0
        guard !scrollPaged, reached else { return .drop }
        scrollPaged = true
        return PointerDecision(forward: false, page: scrollSum < 0 ? .next : .previous)
    }

    private mutating func openScroll(_ sample: ScrollSample) {
        scrollOpen = true
        scrollSum = 0
        scrollPaged = false
        scrollPasses = sample.overSideScroll
    }

    private func isHorizontal(_ sample: ScrollSample) -> Bool {
        sample.dx != 0 && abs(sample.dx) >= TouchTuning.axisRatio * abs(sample.dy)
    }
}
