import CoreGraphics
import Foundation
import Testing
@testable import LedgeCore

@Suite struct TouchInterpreterTests {
    private struct Feeder {
        var interpreter: TouchInterpreter
        var time: TimeInterval = 0

        init(unit: CGFloat = 1) { interpreter = TouchInterpreter(unit: unit) }

        @discardableResult
        mutating func feed(
            _ x: CGFloat, _ y: CGFloat, down: Bool = true, target: Bool = false, side: Bool = false
        ) -> [TouchOutput] {
            defer { time += 0.008 }
            return interpreter.handle(
                down: down, point: CGPoint(x: x, y: y), time: time, onDragTarget: target, onSideScrollTarget: side)
        }

        mutating func wait(_ seconds: TimeInterval, _ x: CGFloat, _ y: CGFloat) -> [TouchOutput] {
            var out: [TouchOutput] = []
            let end = time + seconds
            while time < end { out += feed(x, y) }
            return out
        }
    }

    // Checks that a still touch gives a press and then a release at the start point.
    @Test func tap() {
        var f = Feeder()
        #expect(f.feed(100, 100) == [.press(CGPoint(x: 100, y: 100))])
        for i in 0..<5 { #expect(f.feed(100 + CGFloat(i % 3), 100) == []) }
        #expect(f.feed(101, 100, down: false) == [.release(CGPoint(x: 100, y: 100))])
    }

    // Checks that a drag after the hold time gives only a cancelPress at release, with no page or scroll.
    @Test func holdLocksAgainstDrag() {
        var f = Feeder()
        f.feed(500, 300)
        var out = f.wait(0.6, 500, 300)
        out += f.feed(300, 300)
        out += f.feed(300, 300, down: false)
        #expect(!out.contains(.page(.next)))
        #expect(out == [.cancelPress])
    }

    // Checks that a left swipe of 150 points gives next, with one cancelPress.
    @Test func swipeLeftGivesNext() {
        var f = Feeder()
        f.feed(1000, 300)
        var out: [TouchOutput] = []
        for i in 1...10 { out += f.feed(1000 - CGFloat(i) * 15, 300 + CGFloat(i) / 2) }
        #expect(out == [.cancelPress])
        #expect(f.feed(850, 305, down: false) == [.page(.next)])
    }

    // Checks that a right swipe of 150 points gives previous.
    @Test func swipeRightGivesPrevious() {
        var f = Feeder()
        f.feed(1000, 300)
        var out: [TouchOutput] = []
        for i in 1...10 { out += f.feed(1000 + CGFloat(i) * 15, 300) }
        #expect(out == [.cancelPress])
        #expect(f.feed(1150, 300, down: false) == [.page(.previous)])
    }

    // Checks that a swipe of 60 points cancels the press and gives no page.
    @Test func shortSwipeGivesNothing() {
        var f = Feeder()
        f.feed(1000, 300)
        var out: [TouchOutput] = []
        for i in 1...6 { out += f.feed(1000 - CGFloat(i) * 10, 300) }
        #expect(out == [.cancelPress])
        #expect(f.feed(940, 300, down: false) == [])
    }

    // Checks the scroll phases and the dy values of a vertical drag.
    @Test func verticalScroll() {
        var f = Feeder()
        f.feed(500, 200)
        #expect(f.feed(500, 205) == [])
        #expect(f.feed(500, 210) == [])
        #expect(f.feed(500, 215) == [.cancelPress, .scroll(dy: 15, phase: .began)])
        for y in stride(from: 220, through: 260, by: 5) {
            #expect(f.feed(500, CGFloat(y)) == [.scroll(dy: 5, phase: .changed)])
        }
        // The drag of 625 points/s is above the fling minimum, so the lift gives momentum too.
        let lift = f.feed(500, 260, down: false)
        #expect(lift.first == .scroll(dy: 0, phase: .ended))
        #expect(lift.count == 2)
    }

    // Checks that jitter within 9 points stays a tap.
    @Test func jitterStaysTap() {
        var f = Feeder()
        var out = f.feed(100, 100)
        for i in 0..<37 {
            let s: CGFloat = i % 2 == 0 ? 8 : -8
            out += f.feed(100 + s, 100 - s / 2)
        }
        out += f.feed(100, 100, down: false)
        #expect(out == [.press(CGPoint(x: 100, y: 100)), .release(CGPoint(x: 100, y: 100))])
    }

    // Checks that a diagonal move gives no scroll until the axis is clear.
    @Test func diagonalWaitsForAxis() {
        var f = Feeder()
        f.feed(300, 300)
        #expect(f.feed(320, 320) == [.cancelPress])
        #expect(f.feed(320, 380) == [.scroll(dy: 80, phase: .began)])
    }

    // Checks that two quick taps give two press and release pairs.
    @Test func twoFastTaps() {
        var f = Feeder()
        let p = CGPoint(x: 50, y: 60)
        var out = f.feed(50, 60)
        out += f.feed(50, 60, down: false)
        f.time += 0.1
        out += f.feed(50, 60)
        out += f.feed(50, 60, down: false)
        #expect(out == [.press(p), .release(p), .press(p), .release(p)])
    }

    // Checks that reset gives the right cancel output for each state.
    @Test func resetCancels() {
        var f = Feeder()
        #expect(f.interpreter.reset() == [])
        f.feed(100, 100)
        #expect(f.interpreter.reset() == [.cancelPress])
        #expect(f.interpreter.reset() == [])
        f.feed(100, 100)
        f.feed(100, 130)
        #expect(f.interpreter.reset() == [.scroll(dy: 0, phase: .ended)])
    }

    // Checks that a unit of 0.5 halves the slop.
    @Test func unitScalesSlop() {
        var f = Feeder(unit: 0.5)
        f.feed(100, 100)
        #expect(f.feed(106, 100) == [.cancelPress])
    }

    // Checks that a gap of 0.09 s is not a lost release and 0.11 s is.
    @Test func lostReleaseGap() {
        #expect(!TouchTuning.isLostRelease(gap: 0.09))
        #expect(TouchTuning.isLostRelease(gap: 0.11))
    }

    // Checks that a release past the slop and past the swipe distance gives cancelPress and a page.
    @Test func fastFlickReleaseGivesPage() {
        var f = Feeder()
        f.feed(1000, 300)
        #expect(f.feed(850, 302, down: false) == [.cancelPress, .page(.next)])
    }

    // Checks that a release past the slop but short of a swipe gives only cancelPress.
    @Test func shortFlickReleaseOnlyCancels() {
        var f = Feeder()
        f.feed(1000, 300)
        #expect(f.feed(960, 300, down: false) == [.cancelPress])
    }

    // Checks that a vertical release past the slop gives only cancelPress.
    @Test func verticalFlickReleaseOnlyCancels() {
        var f = Feeder()
        f.feed(1000, 300)
        #expect(f.feed(1000, 500, down: false) == [.cancelPress])
    }

    // Checks that reset after the hold time gives cancelPress and leaves the interpreter idle.
    @Test func resetFromLockedCancelsPress() {
        var f = Feeder()
        f.feed(500, 300)
        _ = f.wait(0.6, 500, 300)
        #expect(f.interpreter.reset() == [.cancelPress])
        #expect(f.interpreter.reset() == [])
    }

    // Checks that a swipe of exactly 120 points is a swipe.
    @Test func swipeOfExactDistanceIsSwipe() {
        var f = Feeder()
        f.feed(1000, 300)
        _ = f.feed(900, 300)
        #expect(f.feed(880, 300, down: false) == [.page(.next)])
    }

    // Checks that a swipe of exactly 120 points times the unit is a swipe.
    @Test func swipeOfExactDistanceScalesWithUnit() {
        var f = Feeder(unit: 2)
        f.feed(1000, 300)
        _ = f.feed(800, 300)
        #expect(f.feed(760, 300, down: false) == [.page(.next)])
    }

    // Checks that a scroll sample with no vertical change gives no output.
    @Test func scrollSampleWithZeroDyGivesNothing() {
        var f = Feeder()
        f.feed(500, 300)
        _ = f.feed(500, 330)
        #expect(f.feed(500, 330) == [])
    }

    // Checks that a still release after the hold time gives cancelPress and not a release.
    @Test func holdThenStillReleaseCancels() {
        var f = Feeder()
        f.feed(500, 300)
        _ = f.wait(0.6, 500, 300)
        #expect(f.feed(500, 300, down: false) == [.cancelPress])
    }

    // MARK: Momentum

    /// A flick: down, then y + 12 per sample (1500 points/s) for 11 samples, then the lift.
    private func flick(_ f: inout Feeder, samples: Int = 11, step: CGFloat = 12) -> (lift: TimeInterval, out: [TouchOutput]) {
        f.feed(500, 100)
        var y: CGFloat = 100
        for _ in 0..<samples {
            y += step
            f.feed(500, y)
        }
        let lift = f.time
        return (lift, f.feed(500, y, down: false))
    }

    private func momentumDy(_ outputs: [TouchOutput]) -> [(CGFloat, MomentumPhase)] {
        outputs.compactMap { if case .momentum(_, let dy, let phase) = $0 { return (dy, phase) } else { return nil } }
    }

    /// Ticks at `rate` Hz until the momentum ends. `skip` lists tick numbers to leave out.
    private func coast(_ f: inout Feeder, lift: TimeInterval, rate: Double, skip: Set<Int> = []) -> [(CGFloat, MomentumPhase)] {
        var all: [(CGFloat, MomentumPhase)] = []
        var k = 0
        while f.interpreter.needsFrames && k < 2000 {
            k += 1
            if skip.contains(k) { continue }
            all += momentumDy(f.interpreter.tick(time: lift + Double(k) / rate))
        }
        return all
    }

    // Checks that a flick gives a begin step, continue steps and exactly one end.
    @Test func flickGivesMomentum() {
        var f = Feeder()
        let (lift, out) = flick(&f)
        #expect(out.count == 2)
        #expect(out.first == .scroll(dy: 0, phase: .ended))
        let begin = momentumDy(out)
        #expect(begin.count == 1)
        #expect(begin[0].1 == .begin)
        #expect(abs(begin[0].0 - 24.588) < 0.01)
        #expect(f.interpreter.needsFrames)
        let steps = coast(&f, lift: lift, rate: 60)
        #expect(steps.dropLast().allSatisfy { $0.1 == .continue })
        #expect(steps.filter { $0.1 == .end }.count == 1)
        #expect(steps.last?.1 == .end)
        #expect(!f.interpreter.needsFrames)
        #expect(f.interpreter.tick(time: lift + 10) == [])
    }

    // Checks that the sum of the momentum is the same at 30 Hz, at 60 Hz and with a missed tick.
    @Test func totalSameAtAnyRate() {
        let expected = MomentumCurve(velocity: 1500, unit: 1)!
        let total = expected.distance(at: expected.duration)
        #expect(abs(total - 739.26) < 0.1)
        for (rate, skip) in [(30.0, Set<Int>()), (60.0, Set<Int>()), (60.0, Set([10]))] {
            var f = Feeder()
            let (lift, out) = flick(&f)
            let steps = momentumDy(out) + coast(&f, lift: lift, rate: rate, skip: skip)
            let sum = steps.reduce(0) { $0 + $1.0 }
            #expect(abs(sum - total) < 0.001, "rate \(rate) skip \(skip)")
        }
    }

    // Checks that a slow scroll of 125 points/s gives no momentum.
    @Test func slowLiftNoMomentum() {
        var g = Feeder()
        g.feed(500, 100)
        g.feed(500, 130)
        var y: CGFloat = 130
        for _ in 0..<10 { y += 1; g.feed(500, y) }
        #expect(g.feed(500, y, down: false) == [.scroll(dy: 0, phase: .ended)])
        #expect(!g.interpreter.needsFrames)
    }

    // Checks that a pause of 120 ms before the lift gives no momentum.
    @Test func pauseBeforeLiftNoMomentum() {
        var f = Feeder()
        f.feed(500, 100)
        var y: CGFloat = 100
        for _ in 0..<11 { y += 12; f.feed(500, y) }
        for _ in 0..<15 { f.feed(500, y) }
        #expect(f.feed(500, y, down: false) == [.scroll(dy: 0, phase: .ended)])
        #expect(!f.interpreter.needsFrames)
    }

    // Checks that stopMomentum ends the coast, and that it does nothing in idle.
    @Test func stopMomentumInCoasting() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        let result = f.interpreter.stopMomentum()
        #expect(result.outputs == [.momentum(dy: 0, phase: .end)])
        #expect(result.stopped)
        #expect(!f.interpreter.needsFrames)
        #expect(f.interpreter.tick(time: lift + 0.5) == [])
        var g = Feeder()
        let idle = g.interpreter.stopMomentum()
        #expect(idle.outputs == [])
        #expect(!idle.stopped)
    }

    // Checks that a still touch after a stop gives no press and no release.
    @Test func stopTouchGivesNoTap() {
        var f = Feeder()
        _ = flick(&f)
        _ = f.interpreter.stopMomentum()
        #expect(f.feed(300, 300) == [])
        #expect(f.feed(300, 300, down: false) == [])
    }

    // Checks that a vertical drag after a stop scrolls with no cancelPress and no release.
    @Test func stopTouchCanScroll() {
        var f = Feeder()
        _ = flick(&f)
        _ = f.interpreter.stopMomentum()
        f.feed(500, 300)
        let began = f.feed(500, 330)
        #expect(began == [.scroll(dy: 30, phase: .began)])
        #expect(f.feed(500, 330, down: false) == [.scroll(dy: 0, phase: .ended)])
    }

    // Checks that a left drag of 150 points after a stop gives a page and no cancelPress.
    @Test func stopTouchCanSwipe() {
        var f = Feeder()
        _ = flick(&f)
        _ = f.interpreter.stopMomentum()
        f.feed(1000, 300)
        var out: [TouchOutput] = []
        for i in 1...10 { out += f.feed(1000 - CGFloat(i) * 15, 300) }
        out += f.feed(850, 300, down: false)
        #expect(out == [.page(.next)])
    }

    // Checks that a still touch of 0.6 s after a stop gives nothing at its lift.
    @Test func stopTouchHoldGivesNothing() {
        var f = Feeder()
        _ = flick(&f)
        _ = f.interpreter.stopMomentum()
        f.feed(300, 300)
        #expect(f.wait(0.6, 300, 300) == [])
        #expect(f.feed(300, 300, down: false) == [])
    }

    // Checks that the stop mark holds for one touch only.
    @Test func markLastsOneTouch() {
        var f = Feeder()
        _ = flick(&f)
        _ = f.interpreter.stopMomentum()
        f.feed(300, 300)
        f.feed(300, 300, down: false)
        let p = CGPoint(x: 300, y: 300)
        #expect(f.feed(300, 300) == [.press(p)])
        #expect(f.feed(300, 300, down: false) == [.release(p)])
    }

    // Checks that reset in coasting ends the momentum and clears the stop mark.
    @Test func resetInCoasting() {
        var f = Feeder()
        _ = flick(&f)
        #expect(f.interpreter.reset() == [.momentum(dy: 0, phase: .end)])
        #expect(!f.interpreter.needsFrames)
        var g = Feeder()
        _ = flick(&g)
        _ = g.interpreter.stopMomentum()
        #expect(g.interpreter.reset() == [])
        let p = CGPoint(x: 300, y: 300)
        #expect(g.feed(300, 300) == [.press(p)])
        #expect(g.feed(300, 300, down: false) == [.release(p)])
    }

    // Checks that a down sample in coasting stops the momentum and gives no press.
    @Test func downInCoastingStops() {
        var f = Feeder()
        _ = flick(&f)
        #expect(f.feed(300, 300) == [.momentum(dy: 0, phase: .end)])
        #expect(!f.interpreter.needsFrames)
        #expect(f.feed(300, 300, down: false) == [])
    }

    // Checks that a lift sample in coasting gives nothing.
    @Test func upInCoastingGivesNothing() {
        var f = Feeder()
        _ = flick(&f)
        #expect(f.feed(300, 300, down: false) == [])
        #expect(f.interpreter.needsFrames)
    }

    // Checks that a repeated tick time, a tick before the lift and a tick in idle give nothing.
    @Test func tickClockOddities() {
        var f = Feeder()
        let (lift, _) = flick(&f)
        #expect(!f.interpreter.tick(time: lift + 0.1).isEmpty)
        #expect(f.interpreter.tick(time: lift + 0.1) == [])
        #expect(f.interpreter.tick(time: lift - 1) == [])
        #expect(f.interpreter.needsFrames)
        var g = Feeder()
        #expect(g.interpreter.tick(time: 5) == [])
    }

    // Checks that a still touch on a drag target gives a press and then a release at the start point.
    @Test func targetTap() {
        var f = Feeder()
        #expect(f.feed(500, 300, target: true) == [.press(CGPoint(x: 500, y: 300))])
        #expect(f.feed(501, 300, target: true) == [])
        #expect(f.feed(502, 301, target: true) == [])
        #expect(f.feed(503, 300, target: true) == [])
        #expect(f.feed(503, 300, down: false) == [.release(CGPoint(x: 500, y: 300))])
    }

    // Checks that a drag on a target gives dragChanged at each sample and dragEnded at the last down point.
    @Test func targetDrag() {
        var f = Feeder()
        f.feed(500, 300, target: true)
        #expect(f.feed(505, 300, target: true) == [.dragChanged(CGPoint(x: 505, y: 300))])
        #expect(f.feed(515, 300, target: true) == [.dragChanged(CGPoint(x: 515, y: 300))])
        #expect(f.feed(520, 300, down: false) == [.dragEnded(CGPoint(x: 515, y: 300))])
        #expect(!f.interpreter.needsFrames)
    }

    // Checks that a drag on a target gives no page, no scroll, no momentum and no cancelPress.
    @Test func targetNoPageNoScroll() {
        var f = Feeder()
        var out = f.feed(800, 300, target: true)
        for i in 1...30 { out += f.feed(800 - CGFloat(i) * 10, 300, target: true) }
        out += f.feed(500, 300, down: false)
        #expect(!out.contains(.page(.next)))
        #expect(!out.contains(.cancelPress))
        var g = Feeder()
        var vertical = g.feed(500, 100, target: true)
        for i in 1...10 { vertical += g.feed(500, 100 + CGFloat(i) * 20, target: true) }
        vertical += g.feed(500, 300, down: false)
        let scrolled = vertical.contains { if case .scroll = $0 { true } else if case .momentum = $0 { true } else { false } }
        #expect(!scrolled)
        #expect(!g.interpreter.needsFrames)
    }

    // Checks that a still hold on a target gives cancelPress at the lift.
    @Test func targetHoldThenRelease() {
        var f = Feeder()
        f.feed(500, 300, target: true)
        #expect(f.wait(0.6, 500, 300) == [])
        #expect(f.feed(500, 300, down: false) == [.cancelPress])
    }

    // Checks that a move after the hold time still starts a drag on a target.
    @Test func targetHoldThenMove() {
        var f = Feeder()
        f.feed(500, 300, target: true)
        _ = f.wait(0.6, 500, 300)
        #expect(f.feed(520, 300, target: true) == [.dragChanged(CGPoint(x: 520, y: 300))])
        #expect(f.feed(520, 300, down: false) == [.dragEnded(CGPoint(x: 520, y: 300))])
    }

    // Checks that the drag dead zone scales with the unit: 8 points at unit 2.
    @Test func deadZoneUsesUnit() {
        var f = Feeder(unit: 2)
        f.feed(500, 300, target: true)
        #expect(f.feed(506, 300, target: true) == [])
        #expect(f.feed(509, 300, target: true) == [.dragChanged(CGPoint(x: 509, y: 300))])
    }

    // Checks that only the first sample of a touch reads onDragTarget.
    @Test func onDragTargetReadOnce() {
        var f = Feeder()
        f.feed(500, 100)
        var out: [TouchOutput] = []
        for i in 1...6 { out += f.feed(500, 100 + CGFloat(i) * 12, target: true) }
        #expect(out.contains(.cancelPress))
        #expect(out.contains(.scroll(dy: 12, phase: .changed)))
        let dragged = out.contains { if case .dragChanged = $0 { true } else { false } }
        #expect(!dragged)
    }

    // Checks that reset ends a drag with dragEnded and cancels a pending press on a target.
    @Test func resetOnTarget() {
        var f = Feeder()
        f.feed(500, 300, target: true)
        f.feed(520, 300, target: true)
        #expect(f.interpreter.reset() == [.dragEnded(CGPoint(x: 520, y: 300))])
        var g = Feeder()
        g.feed(500, 300, target: true)
        #expect(g.interpreter.reset() == [.cancelPress])
    }

    // Checks that a stop touch on a target gives nothing until its lift, and never starts a drag.
    @Test func stopTouchOnTarget() {
        var f = Feeder()
        _ = flick(&f)
        #expect(f.interpreter.stopMomentum().stopped)
        #expect(f.feed(500, 300, target: true) == [])
        for i in 1...10 { #expect(f.feed(500, 300 + CGFloat(i) * 10, target: true) == []) }
        #expect(f.feed(500, 400, down: false) == [])
        #expect(f.feed(500, 300, target: true) == [.press(CGPoint(x: 500, y: 300))])
    }

    // MARK: Side-scroll targets

    /// A flick along one axis: 11 samples of 12 points (1500 points/s), the lift, then ticks at 60 Hz to the end.
    private func axisFlick(horizontal: Bool, side: Bool) -> [TouchOutput] {
        var f = Feeder()
        let start = CGPoint(x: 800, y: 300)
        var out = f.feed(start.x, start.y, side: side)
        for i in 1...11 {
            let step = CGFloat(i) * -12
            out += horizontal ? f.feed(start.x + step, start.y) : f.feed(start.x, start.y + step)
        }
        let end = CGFloat(11 * -12)
        let lift = f.time
        out += horizontal ? f.feed(start.x + end, start.y, down: false) : f.feed(start.x, start.y + end, down: false)
        var k = 0
        while f.interpreter.needsFrames && k < 2000 {
            k += 1
            out += f.interpreter.tick(time: lift + Double(k) / 60)
        }
        return out
    }

    /// Swaps the axes of each scroll and momentum output, so a horizontal gesture can match a vertical one.
    private func swapAxes(_ outputs: [TouchOutput]) -> [TouchOutput] {
        outputs.map {
            switch $0 {
            case .scroll(let dx, let dy, let phase): .scroll(dx: dy, dy: dx, phase: phase)
            case .momentum(let dx, let dy, let phase): .momentum(dx: dy, dy: dx, phase: phase)
            default: $0
            }
        }
    }

    // Checks that a horizontal flick on a side-scroll target scrolls on the x axis with the vertical rules, and gives no page.
    @Test func sideScrollHorizontalFlickScrollsLikeVertical() throws {
        let horizontal = axisFlick(horizontal: true, side: true)
        let vertical = axisFlick(horizontal: false, side: false)
        #expect(Array(horizontal.prefix(3)) == [
            .press(CGPoint(x: 800, y: 300)), .cancelPress, .scroll(dx: -12, dy: 0, phase: .began),
        ])
        #expect(horizontal.contains(.scroll(dx: 0, dy: 0, phase: .ended)))
        let begin = try #require(horizontal.first { if case .momentum(_, _, .begin) = $0 { true } else { false } })
        guard case .momentum(let dx, let dy, _) = begin else { return }
        #expect(abs(dx + 24.588) < 0.01)
        #expect(dy == 0)
        #expect(!horizontal.contains { if case .page = $0 { true } else { false } })
        #expect(swapAxes(horizontal) == vertical)
    }

    // Checks that a slow horizontal drag on a side-scroll target gives began, changed and ended, with no momentum.
    @Test func sideScrollSlowDragPhases() {
        var f = Feeder()
        f.feed(800, 300, side: true)
        #expect(f.feed(789, 300) == [.cancelPress, .scroll(dx: -11, dy: 0, phase: .began)])
        #expect(f.feed(785, 301) == [.scroll(dx: -4, dy: 0, phase: .changed)])
        _ = f.wait(0.2, 785, 301)
        #expect(f.feed(785, 301, down: false) == [.scroll(dx: 0, dy: 0, phase: .ended)])
        #expect(!f.interpreter.needsFrames)
    }

    // Checks that a vertical flick gives the same outputs on a side-scroll target and off it.
    @Test func sideScrollVerticalUnchanged() {
        var on = Feeder()
        var off = Feeder()
        var outOn = on.feed(500, 100, side: true)
        var outOff = off.feed(500, 100)
        for i in 1...11 {
            outOn += on.feed(500, 100 + CGFloat(i) * 12)
            outOff += off.feed(500, 100 + CGFloat(i) * 12)
        }
        outOn += on.feed(500, 232, down: false)
        outOff += off.feed(500, 232, down: false)
        #expect(outOn == outOff)
        #expect(outOn.contains(.scroll(dy: 12, phase: .began)))
    }

    // Checks that the same long swipe pages off a side-scroll target and gives no page on it.
    @Test func swipeOffSideScrollTargetStillPages() {
        var off = Feeder()
        var on = Feeder()
        var outOff = off.feed(800, 300)
        var outOn = on.feed(800, 300, side: true)
        for i in 1...20 {
            outOff += off.feed(800 - CGFloat(i) * 10, 300)
            outOn += on.feed(800 - CGFloat(i) * 10, 300)
        }
        outOff += off.feed(600, 300, down: false)
        outOn += on.feed(600, 300, down: false)
        #expect(outOff.last == .page(.next))
        #expect(!outOn.contains(.page(.next)))
    }

    // Checks that a fast flick with no move sample on a side-scroll target gives only the cancel, and no page.
    @Test func sideScrollFastFlickGivesNoPage() {
        var f = Feeder()
        f.feed(800, 300, side: true)
        #expect(f.feed(600, 300, down: false) == [.cancelPress])
    }

    // Checks that a tap on a side-scroll target gives a press and a release, and a hold gives a cancel.
    @Test func sideScrollTapAndHoldUnchanged() {
        var tap = Feeder()
        #expect(tap.feed(800, 300, side: true) == [.press(CGPoint(x: 800, y: 300))])
        #expect(tap.feed(803, 300) == [])
        #expect(tap.feed(803, 300, down: false) == [.release(CGPoint(x: 800, y: 300))])
        var hold = Feeder()
        hold.feed(800, 300, side: true)
        _ = hold.wait(0.6, 800, 300)
        #expect(hold.feed(600, 300) == [])
        #expect(hold.feed(600, 300, down: false) == [.cancelPress])
    }

    // Checks that a touch that stops a sideways coast gives no press, and can scroll sideways again.
    @Test func sideScrollStopThenScrollAgain() {
        var f = Feeder()
        f.feed(800, 300, side: true)
        for i in 1...11 { f.feed(800 - CGFloat(i) * 12, 300) }
        f.feed(668, 300, down: false)
        #expect(f.interpreter.needsFrames)
        #expect(f.feed(500, 300, side: true) == [.momentum(dx: 0, dy: 0, phase: .end)])
        #expect(f.feed(480, 300) == [.scroll(dx: -20, dy: 0, phase: .began)])
    }

    // Checks that a drag target wins over a side-scroll target at the same point.
    @Test func dragTargetWinsOverSideScroll() {
        var f = Feeder()
        f.feed(800, 300, target: true, side: true)
        #expect(f.feed(780, 300) == [.dragChanged(CGPoint(x: 780, y: 300))])
    }
}
