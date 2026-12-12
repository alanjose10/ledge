import CoreGraphics
import Foundation

/// The receiver of the outputs of one gesture.
public enum TouchSink: Sendable, Equatable {
    case panel
}

public struct RoutedOutput: Sendable, Equatable {
    public var sink: TouchSink
    public var output: TouchOutput

    public init(sink: TouchSink, output: TouchOutput) {
        self.sink = sink
        self.output = output
    }
}

/// The result of one touch sample, one display frame or one reset.
public struct TouchStep: Sendable, Equatable {
    /// The gate decision for a sample. Nil for a frame and a reset.
    public var decision: TouchDecision?
    /// The outputs in the order to send.
    public var outputs: [RoutedOutput]
    /// True when this new touch stopped a fling.
    public var momentumStopped: Bool
    /// The start speed in points per second of a fling that began in this step.
    public var flingSpeed: CGFloat?
    /// True while the caller must call `frame(_:time:)` at each display frame.
    public var needsFrames: Bool

    public init(
        decision: TouchDecision? = nil, outputs: [RoutedOutput] = [], momentumStopped: Bool = false,
        flingSpeed: CGFloat? = nil, needsFrames: Bool = false
    ) {
        self.decision = decision
        self.outputs = outputs
        self.momentumStopped = momentumStopped
        self.flingSpeed = flingSpeed
        self.needsFrames = needsFrames
    }
}

/// Joins the touch gate and the interpreter (spec 6.3, 6.4 and 7.2). It decides which touch reaches the dashboard,
/// stops a fling at each new touch, and ends a fling when the gate no longer gives the decision of its gesture.
public struct TouchFlow {
    private var gate = TouchGate()
    private var interpreter: TouchInterpreter
    /// The decision at the first sample of the last touch. Momentum frames continue only while the gate gives it.
    private var gesture: TouchDecision?

    public init(unit: CGFloat) {
        interpreter = TouchInterpreter(unit: unit)
    }

    /// `point` is nil when the panel has no screen. `onDragTarget` is read at the first sample of a delivered touch.
    public mutating func sample(
        _ conditions: SessionConditions, down: Bool, isNewTouch: Bool, time: TimeInterval, point: CGPoint?,
        onDragTarget: Bool
    ) -> TouchStep {
        var step = TouchStep()
        if isNewTouch {
            // Before the gate, so that a touch that the gate drops also stops the fling (spec 6.4).
            let stop = interpreter.stopMomentum()
            step.momentumStopped = stop.stopped
            step.outputs += route(stop.outputs)
        }
        gate.conditions = conditions
        var decision = gate.decide(down: down)
        // A stray release does not wake the displays.
        if decision == .wakeAndDrop, !down { decision = .drop }
        step.decision = decision
        if isNewTouch { gesture = decision }

        switch decision {
        case .deliver:
            guard let point else { break }
            let outputs = interpreter.handle(down: down, point: point, time: time, onDragTarget: onDragTarget)
            step.outputs += route(outputs)
            if outputs.contains(where: Self.isMomentumBegin) {
                step.flingSpeed = interpreter.flingVelocity.map(abs)
            }
        case .drop, .wakeAndDrop, .otherApp:
            // The reset clears the stop mark, so the next delivered touch can tap.
            if isNewTouch { step.outputs += route(interpreter.reset()) }
        }
        step.needsFrames = interpreter.needsFrames
        return step
    }

    /// Call it at each display frame while `needsFrames` is true.
    public mutating func frame(_ conditions: SessionConditions, time: TimeInterval) -> TouchStep {
        var step = TouchStep()
        guard interpreter.needsFrames else { return step }
        gate.conditions = conditions
        let outputs = gate.currentDecision == gesture ? interpreter.tick(time: time) : interpreter.reset()
        step.outputs = route(outputs)
        step.needsFrames = interpreter.needsFrames
        return step
    }

    /// Ends the gesture and clears the gate latch. The caller must ignore the rest of a touch that is down.
    public mutating func reset() -> TouchStep {
        let outputs = route(interpreter.reset())
        let conditions = gate.conditions
        gate = TouchGate()
        gate.conditions = conditions
        gesture = nil
        return TouchStep(outputs: outputs)
    }

    private func route(_ outputs: [TouchOutput]) -> [RoutedOutput] {
        outputs.map { RoutedOutput(sink: .panel, output: $0) }
    }

    private static func isMomentumBegin(_ output: TouchOutput) -> Bool {
        if case .momentum(_, .begin) = output { return true }
        return false
    }
}
