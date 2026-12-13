import Foundation
import Testing
@testable import LedgeCore

@Suite struct ReloadLimiterTests {
    /// Feeds crashes of (view, time) to one limiter, and gives the answer for each crash.
    private func reloads(_ crashes: [(Int, TimeInterval)]) -> [Bool] {
        var limiter = ReloadLimiter<Int>()
        return crashes.map { limiter.allowsReload(of: $0.0, at: $0.1) }
    }

    // Checks that the first crash of a view reloads it.
    @Test func firstCrashReloads() {
        #expect(reloads([(1, 50)]) == [true])
    }

    // Checks that a second crash less than 10 s after the last reload stays on the crashed page.
    @Test func crashWithinLimitDoesNotReload() {
        #expect(reloads([(1, 50), (1, 59.9)]) == [true, false])
    }

    // Checks that a crash exactly 10 s after the last reload reloads again.
    @Test func crashAfterLimitReloads() {
        #expect(reloads([(1, 50), (1, 60)]) == [true, true])
    }

    // Checks that a refused crash does not move the limit: a crash loop reloads once in each 10 s, not never.
    @Test func refusedCrashDoesNotExtendLimit() {
        #expect(reloads([(1, 50), (1, 55), (1, 59), (1, 60)]) == [true, false, false, true])
    }

    // Checks that each view has its own limit, so a crashed pop-up does not block a reload of the main page.
    @Test func viewsHaveSeparateLimits() {
        #expect(reloads([(1, 50), (2, 51), (1, 52)]) == [true, true, false])
    }

    // Checks that a clock that goes back does not allow a reload loop.
    @Test func clockBeforeLastReloadDoesNotReload() {
        #expect(reloads([(1, 50), (1, 40)]) == [true, false])
    }
}
