import CoreGraphics
import Foundation
import Testing
@testable import EdgeCore

@Suite struct TouchInterpreterTests {
    private struct Feeder {
        var interpreter: TouchInterpreter
        var time: TimeInterval = 0

        init(unit: CGFloat = 1) { interpreter = TouchInterpreter(unit: unit) }

        @discardableResult
        mutating func feed(_ x: CGFloat, _ y: CGFloat, down: Bool = true) -> [TouchOutput] {
            defer { time += 0.008 }
            return interpreter.handle(down: down, point: CGPoint(x: x, y: y), time: time)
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

    // Checks that a drag after the hold time stays a locked press.
    @Test func holdLocksAgainstDrag() {
        var f = Feeder()
        f.feed(500, 300)
        var out = f.wait(0.6, 500, 300)
        out += f.feed(300, 300)
        out += f.feed(300, 300, down: false)
        #expect(!out.contains(.cancelPress))
        #expect(!out.contains(.page(.next)))
        #expect(out == [.release(CGPoint(x: 500, y: 300))])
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
        #expect(f.feed(500, 260, down: false) == [.scroll(dy: 0, phase: .ended)])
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
}
