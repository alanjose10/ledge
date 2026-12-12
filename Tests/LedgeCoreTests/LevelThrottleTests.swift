import Testing
@testable import LedgeCore

@Suite struct LevelThrottleTests {
    // Checks that a drag of 2 s at 120 offers a second sends at most 41 values and ends on the final one.
    @Test func dragOfTwoSeconds() {
        var throttle = LevelThrottle<Int>(gap: LevelGaps.edgeBrightnessGap)
        var sent: [ThrottledValue<Int>] = []
        for i in 0..<240 {
            let t = Double(i) / 120
            throttle.offer(i % 101, final: false)
            if let value = throttle.take(now: t) { sent.append(value) }
        }
        throttle.offer(42, final: true)
        var guardCount = 0
        while let next = throttle.nextTime(), guardCount < 100 {
            guardCount += 1
            if let value = throttle.take(now: max(next, 2.0)) { sent.append(value) }
        }
        #expect(sent.count <= 41)
        #expect(sent.last == ThrottledValue(value: 42, final: true))
        #expect(throttle.nextTime() == nil)
    }

    // Checks that each sent value keeps the gap to the one before it.
    @Test func keepsTheGap() {
        var throttle = LevelThrottle<Int>(gap: 0.05)
        var times: [Double] = []
        for i in 0..<100 {
            let t = Double(i) / 100
            throttle.offer(i, final: false)
            if throttle.take(now: t) != nil { times.append(t) }
        }
        #expect(times.count > 5)
        for (a, b) in zip(times, times.dropFirst()) { #expect(b - a >= 0.05 - 1e-9) }
    }

    // Checks that the first take returns the first offer at once.
    @Test func firstOfferAtOnce() {
        var throttle = LevelThrottle<Int>(gap: 0.05)
        #expect(throttle.nextTime() == nil)
        throttle.offer(7, final: false)
        #expect(throttle.take(now: 0) == ThrottledValue(value: 7, final: false))
    }

    // Checks that a take inside the gap returns nil and that nextTime names the end of the gap.
    @Test func holdsInsideGap() {
        var throttle = LevelThrottle<Int>(gap: 0.05)
        throttle.offer(1, final: false)
        _ = throttle.take(now: 1.0)
        throttle.offer(2, final: false)
        #expect(throttle.take(now: 1.04) == nil)
        #expect(throttle.nextTime() == 1.05)
        #expect(throttle.take(now: 1.05) == ThrottledValue(value: 2, final: false))
    }

    // Checks that the newest offer replaces the one that waits.
    @Test func newestWins() {
        var throttle = LevelThrottle<Int>(gap: 0.05)
        throttle.offer(1, final: false)
        _ = throttle.take(now: 0)
        throttle.offer(10, final: false)
        throttle.offer(20, final: false)
        #expect(throttle.take(now: 0.06) == ThrottledValue(value: 20, final: false))
        #expect(throttle.take(now: 1.0) == nil)
        #expect(throttle.nextTime() == nil)
    }

    // Checks that a final offer replaces a waiting value and keeps its final flag.
    @Test func finalReplacesWaiting() {
        var throttle = LevelThrottle<Int>(gap: 0.05)
        throttle.offer(1, final: false)
        _ = throttle.take(now: 0)
        throttle.offer(5, final: false)
        throttle.offer(6, final: true)
        #expect(throttle.take(now: 0.05) == ThrottledValue(value: 6, final: true))
    }
}
