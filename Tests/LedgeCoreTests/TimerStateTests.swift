import Foundation
import Testing
@testable import LedgeCore

private let t = Date(timeIntervalSince1970: 1_797_000_000)

private func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite struct TimerStateTests {
    // A time choice waits for a tap and keeps the original default until reset.
    @Test func presetWaitsForTap() throws {
        let saved = json(#"{"state":"ready","duration":120,"defaultMinutes":25}"#)
        let ready = try #require(TimerState(value: saved))
        #expect(ready.value == saved)
        #expect(ready.advanced(now: t.addingTimeInterval(3600)) == ready)
        #expect(ready.adjusted(toMinutes: 25) == ready)
        #expect(ready.adjusted(toMinutes: 2) == .idle)
        let started = ready.toggled(now: t, duration: 1500)
        #expect(started.value?["endsAt"] == .number(t.timeIntervalSince1970 + 120))
        let paused = started.toggled(now: t.addingTimeInterval(30), duration: 1500)
        #expect(paused.value?["left"] == .number(90))
        let resumed = paused.toggled(now: t.addingTimeInterval(60), duration: 1500)
        let end = t.addingTimeInterval(150)
        let finished = resumed.advanced(now: end)
        #expect(finished.value?["state"] == .string("finished"))
        #expect(finished.toggled(now: end, duration: 1500) == .idle)
        for state in [ready, started, paused, resumed, finished] {
            let value = try #require(state.value)
            #expect(TimerState(value: value) == state)
            #expect(value["duration"] == .number(120))
            #expect(value["defaultMinutes"] == .number(25))
            #expect(state.adjusted(toMinutes: 25) == state)
            #expect(state.adjusted(toMinutes: nil) == state)
            #expect(state.adjusted(toMinutes: 30) == .idle)
            #expect(state.reset().value == nil)
        }
    }

    // A saved choice must have a valid default and a duration from the menu.
    @Test func invalidPresetData() {
        for invalid in ["0", "1441", "1.25", "1e40", "null", "true", #""25""#] {
            let value = json(#"{"state":"running","duration":120,"endsAt":1797000120,"defaultMinutes":\#(invalid)}"#)
            #expect(TimerState(value: value) == nil)
        }
        #expect(TimerState(value: json(#"{"state":"ready","duration":120}"#)) == nil)
        for seconds in [60.5, 180, 86_400] {
            let value = json(#"{"state":"ready","duration":\#(seconds),"defaultMinutes":25}"#)
            #expect(TimerState(value: value) == nil)
        }
    }

    // Checks the 12 cells of the state table: toggle, reset and end time for each of the four states.
    @Test func tableRows() {
        let idle = TimerState.idle
        let running = TimerState.running(duration: 1500, endsAt: t.addingTimeInterval(1000))
        let paused = TimerState.paused(duration: 1500, left: 840)
        let finished = TimerState.finished(duration: 1500, endedAt: t)

        #expect(idle.toggled(now: t, duration: 1500) == .running(duration: 1500, endsAt: t.addingTimeInterval(1500)))
        #expect(idle.reset() == .idle)
        #expect(idle.advanced(now: t) == .idle)

        #expect(running.toggled(now: t, duration: 1500) == .paused(duration: 1500, left: 1000))
        #expect(running.reset() == .idle)
        #expect(running.advanced(now: t.addingTimeInterval(1000)) == .finished(duration: 1500, endedAt: t.addingTimeInterval(1000)))

        #expect(paused.toggled(now: t, duration: 1500) == .running(duration: 1500, endsAt: t.addingTimeInterval(840)))
        #expect(paused.reset() == .idle)
        #expect(paused.advanced(now: t.addingTimeInterval(99_999)) == paused)

        #expect(finished.toggled(now: t, duration: 1500) == .idle)
        #expect(finished.reset() == .idle)
        #expect(finished.advanced(now: t.addingTimeInterval(99_999)) == finished)
    }

    // Checks that a pause keeps the time left and a continue moves the end time.
    @Test func pauseAndContinueKeepLeft() {
        let started = TimerState.idle.toggled(now: t, duration: 1500)
        let paused = started.toggled(now: t.addingTimeInterval(600), duration: 1500)
        #expect(paused == .paused(duration: 1500, left: 900))
        let continued = paused.toggled(now: t.addingTimeInterval(1000), duration: 1500)
        #expect(continued == .running(duration: 1500, endsAt: t.addingTimeInterval(1900)))
    }

    // Checks that a toggle after the end time first finishes the timer, then clears it.
    @Test func toggleAfterEndTime() {
        let running = TimerState.running(duration: 60, endsAt: t)
        #expect(running.toggled(now: t.addingTimeInterval(5), duration: 60) == .idle)
    }

    // Checks that an end in sleep gives finished with the real end time, and a late end gives no notification.
    @Test func endInSleep() {
        let running = TimerState.running(duration: 1500, endsAt: t)
        #expect(running.advanced(now: t.addingTimeInterval(3600)) == .finished(duration: 1500, endedAt: t))
        #expect(!TimerState.notifies(endedAt: t, now: t.addingTimeInterval(3600)))
        #expect(TimerState.notifies(endedAt: t, now: t.addingTimeInterval(1)))
        #expect(TimerState.notifies(endedAt: t, now: t.addingTimeInterval(10)))
        #expect(!TimerState.notifies(endedAt: t, now: t.addingTimeInterval(10.5)))
    }

    // Checks that a saved running value with a past end time becomes finished after advance.
    @Test func restartAfterEnd() {
        let value = json(#"{"state":"running","duration":1500,"endsAt":1000000}"#)
        let state = TimerState(value: value)?.advanced(now: t)
        #expect(state == .finished(duration: 1500, endedAt: Date(timeIntervalSince1970: 1_000_000)))
    }

    // Checks that only a changed duration resets the timer.
    @Test func minutesChange() {
        let running = TimerState.running(duration: 1500, endsAt: t)
        #expect(running.adjusted(toMinutes: 25) == running)
        #expect(running.adjusted(toMinutes: 30) == .idle)
        #expect(running.adjusted(toMinutes: nil) == running)
        #expect(TimerState.idle.adjusted(toMinutes: 30) == .idle)
        #expect(TimerState.paused(duration: 1500, left: 3).adjusted(toMinutes: 5) == .idle)
    }

    // Checks that the three value shapes round-trip, idle has no value, and bad values give nil.
    @Test func valueRoundTrip() {
        let values = [
            #"{"state":"running","duration":1500,"endsAt":1797001500}"#,
            #"{"state":"paused","duration":1500,"left":840}"#,
            #"{"state":"finished","duration":1500,"endedAt":1797001500}"#,
        ]
        for text in values {
            let state = TimerState(value: json(text))
            #expect(state != nil)
            #expect(state?.value == json(text))
        }
        #expect(TimerState.idle.value == nil)
        let bad = [
            #"{"state":"running","duration":10,"endsAt":1797001500}"#,
            #"{"state":"running","duration":86401,"endsAt":1797001500}"#,
            #"{"state":"x","duration":1500}"#,
            #"{"state":"paused","duration":1500,"left":1501}"#,
            #"{"state":"paused","duration":1500,"left":0}"#,
            #"{"state":"running","duration":1500,"endsAt":-1}"#,
            #"{"state":"running","duration":1500,"endsAt":1e12}"#,
            #"{"state":"running","duration":"1500","endsAt":1797001500}"#,
            #"{"state":"running","duration":1500}"#,
            #"[1,2]"#,
            #"null"#,
        ]
        for text in bad { #expect(TimerState(value: json(text)) == nil, "\(text)") }
        #expect(TimerState(value: .object(["state": .string("running"), "duration": .number(1500), "endsAt": .number(.nan)])) == nil)
    }

    // Checks that a pause after a backward clock step stays loadable.
    @Test func pauseAfterClockStepBack() {
        let running = TimerState.running(duration: 1500, endsAt: t.addingTimeInterval(1500))
        let paused = running.toggled(now: t.addingTimeInterval(-3600), duration: 1500)
        #expect(paused == .paused(duration: 1500, left: 1500))
        #expect(paused.value.flatMap { TimerState(value: $0) } == paused)
    }

    // Checks that a toggle at the exact end time clears the timer.
    @Test func toggleAtEndTime() {
        #expect(TimerState.running(duration: 60, endsAt: t).toggled(now: t, duration: 60) == .idle)
    }

    // Checks the late limit: a notification fires before the end time and up to the limit after it.
    @Test func notifiesBeforeEnd() {
        #expect(TimerState.notifies(endedAt: t.addingTimeInterval(5), now: t))
        #expect(TimerState.notifies(endedAt: t, now: t.addingTimeInterval(10)))
        #expect(!TimerState.notifies(endedAt: t, now: t.addingTimeInterval(11)))
    }

    // Checks that a huge minutes value does not trap and resets a timer.
    @Test func hugeMinutesDoNotTrap() {
        let running = TimerState.running(duration: 1500, endsAt: t)
        #expect(running.adjusted(toMinutes: Int.max) == .idle)
        #expect(running.adjusted(toMinutes: Int.min) == .idle)
    }

    // Checks that a start with an invalid duration changes nothing.
    @Test func invalidDurationStartsNothing() {
        for d in [TimeInterval.nan, .infinity, 59, 86_401, -5] {
            #expect(TimerState.idle.toggled(now: t, duration: d) == .idle)
        }
        #expect(TimerState.idle.toggled(now: t, duration: 60) != .idle)
        #expect(TimerState.idle.toggled(now: t, duration: 86_400) != .idle)
    }
}
