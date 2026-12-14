import CoreGraphics
import Foundation
import Testing
@testable import LedgeCore

@Suite struct TouchFlowTests {
    private static let clear = SessionConditions(panelOnEdge: true)
    private static let locked = SessionConditions(screenLocked: true, panelOnEdge: true)
    private static let asleep = SessionConditions(displaysAsleep: true, panelOnEdge: true)
    /// The dashboard is off and touch for other apps is on, so the gate gives `otherApp`.
    private static let otherApp = SessionConditions(panelOnEdge: true, touchOtherApps: true, dashboardOn: false)

    /// Feeds samples 8 ms apart, as the Edge sends them. The first down sample after a lift is a new touch.
    private struct Feeder {
        var flow = TouchFlow(unit: 1)
        var time: TimeInterval = 0
        var conditions = TouchFlowTests.clear
        private var fingerDown = false

        @discardableResult
        mutating func feed(
            _ x: CGFloat, _ y: CGFloat, down: Bool = true, target: Bool = false, side: Bool = false
        ) -> TouchStep {
            defer {
                time += 0.008
                fingerDown = down
            }
            return flow.sample(
                conditions, down: down, isNewTouch: down && !fingerDown, time: time, point: CGPoint(x: x, y: y),
                onDragTarget: target, onSideScrollTarget: side)
        }

        /// The display frame `k` after the lift, at 60 Hz.
        mutating func frame(after lift: TimeInterval, _ k: Int) -> TouchStep {
            flow.frame(conditions, time: lift + Double(k) / 60)
        }
    }

    /// A flick of 1500 points/s: down, 11 samples of y + 12, then the lift.
    private func flick(_ f: inout Feeder) -> (lift: TimeInterval, step: TouchStep) {
        f.feed(500, 100)
        var y: CGFloat = 100
        for _ in 0..<11 {
            y += 12
            f.feed(500, y)
        }
        let lift = f.time
        return (lift, f.feed(500, y, down: false))
    }

    private func outputs(_ step: TouchStep) -> [TouchOutput] {
        step.outputs.map(\.output)
    }

    private func momentumPhases(_ step: TouchStep) -> [MomentumPhase] {
        outputs(step).compactMap { if case .momentum(_, _, let phase) = $0 { phase } else { nil } }
    }

    // Checks that a flick lift sends the scroll end and the momentum begin to the panel, with the fling speed.
    @Test func flickStartsFrames() throws {
        var f = Feeder()
        let (_, step) = flick(&f)
        #expect(step.decision == .deliver)
        #expect(step.outputs.map(\.sink) == [.panel, .panel])
        #expect(outputs(step).first == .scroll(dy: 0, phase: .ended))
        #expect(momentumPhases(step) == [.begin])
        #expect(step.needsFrames)
        let speed = try #require(step.flingSpeed)
        #expect(abs(speed - 1500) < 1)
    }

    // Checks that a slow drag with a pause before the lift gives no fling speed and needs no frames.
    @Test func slowLiftNeedsNoFrames() {
        var f = Feeder()
        f.feed(500, 100)
        var y: CGFloat = 100
        for _ in 0..<11 {
            y += 12
            f.feed(500, y)
        }
        for _ in 0..<15 { f.feed(500, y) }
        let step = f.feed(500, y, down: false)
        #expect(outputs(step) == [.scroll(dy: 0, phase: .ended)])
        #expect(step.flingSpeed == nil)
        #expect(!step.needsFrames)
    }

    // Checks that a touch during a fling ends the momentum on the panel, reports the stop, and gives no tap.
    @Test func touchStopsFlingWithNoTap() {
        var f = Feeder()
        _ = flick(&f)
        f.time += 0.2
        let stop = f.feed(300, 300)
        #expect(stop.momentumStopped)
        #expect(stop.outputs == [RoutedOutput(sink: .panel, output: .momentum(dy: 0, phase: .end))])
        #expect(!stop.needsFrames)
        let lift = f.feed(300, 300, down: false)
        #expect(lift.outputs.isEmpty)
        #expect(!lift.momentumStopped)
    }

    // Checks that a lock during a fling ends the momentum at the next frame, and the frames then stop.
    @Test func lockDuringCoastEndsAtNextFrame() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        let first = f.frame(after: lift, 2)
        #expect(momentumPhases(first) == [.continue])
        #expect(first.needsFrames)
        f.conditions = Self.locked
        let next = f.frame(after: lift, 3)
        #expect(next.outputs == [RoutedOutput(sink: .panel, output: .momentum(dy: 0, phase: .end))])
        #expect(!next.needsFrames)
        #expect(f.frame(after: lift, 4).outputs.isEmpty)
    }

    // Checks that a switch to another app during a panel fling ends the momentum on the panel at the next frame.
    @Test func otherAppDuringCoastEndsAtNextFrame() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        f.conditions = Self.otherApp
        #expect(f.frame(after: lift, 2).outputs == [RoutedOutput(sink: .panel, output: .momentum(dy: 0, phase: .end))])
    }

    // Checks that a tap with the dashboard off and touch for other apps off gives no output anywhere.
    @Test func dashboardOffDropsTap() {
        var f = Feeder()
        f.conditions = SessionConditions(panelOnEdge: true, dashboardOn: false)
        let down = f.feed(100, 100)
        #expect(down.decision == .drop)
        #expect(down.outputs.isEmpty)
        #expect(f.feed(100, 100, down: false).outputs.isEmpty)
    }

    // Checks that a tap with the dashboard off and touch for other apps on goes to the other app, not the panel.
    @Test func dashboardOffTapGoesToOtherApp() {
        var f = Feeder()
        f.conditions = Self.otherApp
        let p = CGPoint(x: 100, y: 100)
        let down = f.feed(100, 100)
        #expect(down.decision == .otherApp)
        #expect(down.outputs == [RoutedOutput(sink: .otherApp, output: .press(p))])
        #expect(f.feed(100, 100, down: false).outputs == [RoutedOutput(sink: .otherApp, output: .release(p))])
    }

    // Checks that a panel fling ends on the panel at the next frame after the dashboard turns off.
    @Test func dashboardOffDuringCoastEndsAtNextFrame() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        #expect(momentumPhases(f.frame(after: lift, 2)) == [.continue])
        f.conditions = SessionConditions(panelOnEdge: true, dashboardOn: false)
        let next = f.frame(after: lift, 3)
        #expect(next.outputs == [RoutedOutput(sink: .panel, output: .momentum(dy: 0, phase: .end))])
        #expect(!next.needsFrames)
    }

    // Checks that a touch on a locked screen ends a fling, and that the next touch after the unlock taps again.
    @Test func dropAtNewTouchClearsStopMark() {
        var f = Feeder()
        _ = flick(&f)
        f.conditions = Self.locked
        let dropped = f.feed(300, 300)
        #expect(dropped.decision == .drop)
        #expect(dropped.momentumStopped)
        #expect(outputs(dropped) == [.momentum(dy: 0, phase: .end)])
        #expect(f.feed(300, 300, down: false).outputs.isEmpty)
        f.conditions = Self.clear
        let p = CGPoint(x: 300, y: 300)
        #expect(outputs(f.feed(300, 300)) == [.press(p)])
        #expect(outputs(f.feed(300, 300, down: false)) == [.release(p)])
    }

    // Checks that the frames at 60 Hz end with one momentum end, and that a later frame gives nothing.
    @Test func framesStopAfterEnd() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        var phases: [MomentumPhase] = []
        var k = 1
        var step: TouchStep
        repeat {
            k += 1
            step = f.frame(after: lift, k)
            phases += momentumPhases(step)
        } while step.needsFrames && k < 1000
        #expect(k < 1000)
        #expect(phases.count > 10)
        #expect(phases.last == .end)
        #expect(phases.filter { $0 == .end }.count == 1)
        let later = f.frame(after: lift, k + 1)
        #expect(later.outputs.isEmpty)
        #expect(!later.needsFrames)
    }

    // Checks that a frame with no fling gives nothing and needs no frames.
    @Test func frameWhenIdle() {
        var f = Feeder()
        let step = f.frame(after: 0, 1)
        #expect(step.outputs.isEmpty)
        #expect(!step.needsFrames)
        #expect(step.decision == nil)
    }

    // Checks that a move of 5 points on a drag target drags, and that the same move elsewhere does nothing.
    @Test func deliverPassesDragTarget() {
        var f = Feeder()
        #expect(outputs(f.feed(100, 100, target: true)) == [.press(CGPoint(x: 100, y: 100))])
        #expect(outputs(f.feed(105, 100)) == [.dragChanged(CGPoint(x: 105, y: 100))])
        #expect(outputs(f.feed(105, 100, down: false)) == [.dragEnded(CGPoint(x: 105, y: 100))])
        f.feed(100, 100)
        #expect(outputs(f.feed(105, 100)).isEmpty)
    }

    // Checks that a touch for another app on a slider point taps that app and never drags.
    @Test func otherAppIgnoresDragTarget() {
        var f = Feeder()
        f.conditions = Self.otherApp
        let p = CGPoint(x: 100, y: 100)
        let down = f.feed(100, 100, target: true)
        #expect(down.decision == .otherApp)
        #expect(down.outputs == [RoutedOutput(sink: .otherApp, output: .press(p))])
        #expect(f.feed(105, 100).outputs.isEmpty)
        #expect(f.feed(105, 100, down: false).outputs == [RoutedOutput(sink: .otherApp, output: .release(p))])
    }

    // Checks that a sideways drag on a side-scroll target of the panel scrolls the panel on the x axis.
    @Test func sideScrollTargetScrollsPanel() {
        var f = Feeder()
        f.feed(800, 300, side: true)
        let move = f.feed(780, 300)
        #expect(move.outputs == [
            RoutedOutput(sink: .panel, output: .cancelPress),
            RoutedOutput(sink: .panel, output: .scroll(dx: -20, dy: 0, phase: .began)),
        ])
    }

    // Checks that a touch for another app ignores the side-scroll flag, so a long swipe there still gives a page.
    @Test func otherAppIgnoresSideScrollTarget() {
        var f = Feeder()
        f.conditions = Self.otherApp
        f.feed(800, 300, side: true)
        var routed: [RoutedOutput] = []
        for i in 1...20 { routed += f.feed(800 - CGFloat(i) * 10, 300).outputs }
        routed += f.feed(600, 300, down: false).outputs
        #expect(routed.last == RoutedOutput(sink: .otherApp, output: .page(.next)))
        #expect(!routed.contains { if case .scroll = $0.output { true } else { false } })
    }

    // Checks that a fling in another app coasts there, and that a new panel touch stops it there and scrolls the panel.
    @Test func otherAppFlickThenPanelTouch() {
        var f = Feeder()
        f.conditions = Self.otherApp
        let (lift, step) = flick(&f)
        #expect(step.decision == .otherApp)
        #expect(step.outputs.map(\.sink) == [.otherApp, .otherApp])
        #expect(momentumPhases(step) == [.begin])
        #expect(step.needsFrames)
        let coast = f.frame(after: lift, 2)
        #expect(coast.outputs.map(\.sink) == [.otherApp])
        #expect(momentumPhases(coast) == [.continue])
        f.conditions = Self.clear
        f.time = lift + 0.2
        let stop = f.feed(300, 300)
        #expect(stop.decision == .deliver)
        #expect(stop.momentumStopped)
        #expect(stop.outputs == [RoutedOutput(sink: .otherApp, output: .momentum(dy: 0, phase: .end))])
        #expect(f.feed(300, 340).outputs == [RoutedOutput(sink: .panel, output: .scroll(dy: 40, phase: .began))])
    }

    // Checks that a still touch that stops a fling in another app gives no click in that app.
    @Test func otherAppStopTouchGivesNoClick() {
        var f = Feeder()
        f.conditions = Self.otherApp
        _ = flick(&f)
        f.time += 0.2
        let stop = f.feed(300, 300)
        #expect(stop.decision == .otherApp)
        #expect(stop.momentumStopped)
        #expect(stop.outputs == [RoutedOutput(sink: .otherApp, output: .momentum(dy: 0, phase: .end))])
        #expect(f.feed(300, 300, down: false).outputs.isEmpty)
        let p = CGPoint(x: 300, y: 300)
        #expect(f.feed(300, 300).outputs == [RoutedOutput(sink: .otherApp, output: .press(p))])
        #expect(f.feed(300, 300, down: false).outputs == [RoutedOutput(sink: .otherApp, output: .release(p))])
    }

    // Checks that an other-app touch that stops a panel fling ends it on the panel and gives no click in the app.
    @Test func otherAppTouchStopsPanelFling() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        #expect(momentumPhases(f.frame(after: lift, 2)) == [.continue])
        f.conditions = Self.otherApp
        f.time = lift + 0.05
        let stop = f.feed(300, 300)
        #expect(stop.decision == .otherApp)
        #expect(stop.momentumStopped)
        #expect(stop.outputs == [RoutedOutput(sink: .panel, output: .momentum(dy: 0, phase: .end))])
        #expect(!stop.needsFrames)
        #expect(f.feed(300, 300, down: false).outputs.isEmpty)
    }

    // Checks that a lock during a fling in another app ends the momentum in that app at the next frame.
    @Test func lockDuringOtherAppCoastEndsThere() {
        var f = Feeder()
        f.conditions = Self.otherApp
        let (lift, _) = flick(&f)
        f.conditions = Self.locked
        let next = f.frame(after: lift, 2)
        #expect(next.outputs == [RoutedOutput(sink: .otherApp, output: .momentum(dy: 0, phase: .end))])
        #expect(!next.needsFrames)
    }

    // Checks that reset during a fling in another app ends the momentum in that app.
    @Test func resetEndsOtherAppCoast() {
        var f = Feeder()
        f.conditions = Self.otherApp
        _ = flick(&f)
        #expect(f.flow.reset().outputs == [RoutedOutput(sink: .otherApp, output: .momentum(dy: 0, phase: .end))])
    }

    // Checks that sleeping displays wake once at the first sample, and that a stray release does not wake them.
    @Test func wakeOnlyAtFirstDownSample() {
        var f = Feeder()
        f.conditions = Self.asleep
        #expect(f.feed(100, 100).decision == .wakeAndDrop)
        #expect(f.feed(100, 100).decision == .drop)
        #expect(f.feed(100, 100, down: false).decision == .drop)
        #expect(f.feed(100, 100, down: false).decision == .drop)
    }

    // Checks that reset ends a fling, stops the frames and gives the outputs to the panel.
    @Test func resetEndsCoast() {
        var f = Feeder()
        _ = flick(&f)
        let step = f.flow.reset()
        #expect(step.outputs == [RoutedOutput(sink: .panel, output: .momentum(dy: 0, phase: .end))])
        #expect(!step.needsFrames)
    }

    // Checks that reset during a delivered touch clears the gate latch, so a lock then drops the next sample.
    @Test func resetClearsGateLatch() {
        var f = Feeder()
        let p = CGPoint(x: 100, y: 100)
        #expect(outputs(f.feed(100, 100)) == [.press(p)])
        #expect(outputs(f.flow.reset()) == [.cancelPress])
        f.conditions = Self.locked
        #expect(f.feed(100, 100).decision == .drop)
    }
}
