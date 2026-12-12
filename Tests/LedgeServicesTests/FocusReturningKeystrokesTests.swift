import LedgeCore
import Testing
@testable import LedgeServices

@Suite struct FocusReturningKeystrokesTests {
    // Checks that the focus return finishes before the key posts, also when the return waits.
    @Test func returnsFocusBeforeKey() async throws {
        let log = CallLog()
        let inner = FakeKeys(log: log)
        let keys = FocusReturningKeystrokes(inner: inner) {
            log.record("focus start")
            for _ in 0..<5 { await Task.yield() }
            log.record("focus end")
        }
        let chord = KeyChord(modifiers: [.cmd], key: .character("k"))
        try await keys.post(chord)
        #expect(log.labels == ["focus start", "focus end", "keys"])
        #expect(inner.posted == [chord])
    }

    // Checks that an error of the inner poster reaches the caller after the focus return.
    @Test func passesInnerError() async {
        let log = CallLog()
        let keys = FocusReturningKeystrokes(inner: FakeKeys(log: log, error: FakeFailure())) { log.record("focus") }
        await #expect(throws: FakeFailure.self) {
            try await keys.post(KeyChord(modifiers: [], key: .named(.return)))
        }
        #expect(log.labels == ["focus", "keys"])
    }

    // Checks that the key never posts when the focus return fails, and that the action gets a fixed cause.
    @Test func failedReturnPostsNoKey() async {
        let inner = FakeKeys()
        let keys = FocusReturningKeystrokes(inner: inner) { throw DashboardHasKeyboard() }
        do {
            try await keys.post(KeyChord(modifiers: [], key: .character("x")))
            Issue.record("The post did not throw")
        } catch {
            #expect((error as? any FixedCauseError)?.cause == "dashboard has the keyboard")
        }
        #expect(inner.posted.isEmpty)
    }
}
