import CoreGraphics
import Foundation

/// The receiver of the outputs of one gesture.
public enum TouchSink: Sendable, Equatable {
    case panel
    /// The window of another app under the finger (spec 9).
    case otherApp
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

/// Joins the touch gate and the interpreter (spec 6.3, 6.4, 7.2 and 9.3). It decides which touch reaches the
/// dashboard or another app, stops a fling at each new touch, and ends a fling when the gate no longer gives the
/// decision of its gesture. The outputs of a gesture go to the sink of that gesture.
public struct TouchFlow {
    private var gate = TouchGate()
    private var interpreter: TouchInterpreter
    /// The decision at the first sample of the last touch. Momentum frames continue only while the gate gives it.
    private var gesture: TouchDecision?

    public init(unit: CGFloat) {
        interpreter = TouchInterpreter(unit: unit)
    }

    /// `point` is nil when the panel has no screen. `onDragTarget` and `onSideScrollTarget` are read at the first
    /// sample of a delivered touch.
    public mutating func sample(
        _ conditions: SessionConditions, down: Bool, isNewTouch: Bool, time: TimeInterval, point: CGPoint?,
        onDragTarget: Bool, onSideScrollTarget: Bool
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

        switch decision {
        case .deliver, .otherApp:
            if isNewTouch { gesture = decision }
            guard let point else { break }
            // Another app has no drag targets and no side-scroll targets of the dashboard.
            let outputs = interpreter.handle(
                down: down, point: point, time: time, onDragTarget: decision == .deliver && onDragTarget,
                onSideScrollTarget: decision == .deliver && onSideScrollTarget)
            step.outputs += route(outputs)
            if outputs.contains(where: Self.isMomentumBegin) {
                step.flingSpeed = interpreter.flingVelocity.map(abs)
            }
        case .drop, .wakeAndDrop:
            // The reset clears the stop mark, so the next delivered touch can tap. The stop mark stays for a touch
            // in another app, so that a touch that stops a fling gives no click there (spec 6.3 rule 4).
            if isNewTouch {
                step.outputs += route(interpreter.reset())
                gesture = decision
            }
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

    /// Call it before `gesture` changes, so that the last outputs of a gesture go to the sink of that gesture.
    private func route(_ outputs: [TouchOutput]) -> [RoutedOutput] {
        let sink: TouchSink = gesture == .otherApp ? .otherApp : .panel
        return outputs.map { RoutedOutput(sink: sink, output: $0) }
    }

    private static func isMomentumBegin(_ output: TouchOutput) -> Bool {
        if case .momentum(_, _, .begin) = output { return true }
        return false
    }
}
