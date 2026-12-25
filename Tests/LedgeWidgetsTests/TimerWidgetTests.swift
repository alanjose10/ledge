import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor @Suite struct TimerWidgetTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    // The accessible hint tells the user what the next tap does, even when two tiles show the same time.
    @Test func tapActionNames() {
        let states: [(TimerState, String)] = [
            (.idle, "Starts the timer."),
            (.running(duration: 120, endsAt: now.addingTimeInterval(60)), "Pauses the timer."),
            (.paused(duration: 120, left: 60), "Resumes the timer."),
            (.finished(duration: 120, endedAt: now), "Resets the timer."),
        ]
        for (state, hint) in states {
            let display = TimerWidget.display(state: state, minutes: 1, now: now)
            #expect(TileSpeech.timerHint(phase: display.phase) == hint)
        }
    }

    // VoiceOver speaks the same time as the tile shows, also in the middle of a second and after the end.
    @Test func speechAgreesWithTheTile() {
        let running = TimerState.running(duration: 1500, endsAt: now.addingTimeInterval(269.2))
        let display = TimerWidget.display(state: running, minutes: 25, now: now)
        #expect(TimerWidget.timeText(display.left) == "4:30")
        #expect(TileSpeech.timerValue(phase: display.phase, left: display.left) == "Running, 4 minutes 30 seconds left")
        let late = TimerWidget.display(state: running, minutes: 25, now: now.addingTimeInterval(400))
        #expect(TimerWidget.timeText(late.left) == "0:00")
        #expect(TileSpeech.timerValue(phase: late.phase, left: late.left) == "Running, 0 seconds left")
        let idle = TimerWidget.display(state: nil, minutes: 25, now: now)
        #expect(TileSpeech.timerValue(phase: idle.phase, left: idle.left) == "Ready, 25 minutes")
    }

    // The tile shows the chosen time with no progress before the first tap.
    @Test func choiceShowsFullDuration() throws {
        let choice = try #require(TimerState(value: .object([
            "state": .string("ready"), "duration": .number(120), "defaultMinutes": .number(25),
        ])))
        let display = TimerWidget.display(state: choice, minutes: 25, now: now)
        #expect(display == .init(phase: .idle, left: 120, progress: 0))
        #expect(TimerWidget.timeText(display.left) == "2:00")
    }

    // Checks the phase, the time left and the progress of each state, with a config of 25 minutes.
    @Test func displayStates() {
        #expect(TimerWidget.display(state: nil, minutes: 25, now: now) == .init(phase: .idle, left: 1500, progress: 0))
        #expect(TimerWidget.display(state: .idle, minutes: 25, now: now) == .init(phase: .idle, left: 1500, progress: 0))
        let running = TimerState.running(duration: 1500, endsAt: now.addingTimeInterval(840))
        #expect(TimerWidget.display(state: running, minutes: 25, now: now) == .init(phase: .running, left: 840, progress: 0.44))
        let paused = TimerState.paused(duration: 1500, left: 300)
        #expect(TimerWidget.display(state: paused, minutes: 25, now: now) == .init(phase: .paused, left: 300, progress: 0.8))
        let finished = TimerState.finished(duration: 1500, endedAt: now.addingTimeInterval(-5))
        #expect(TimerWidget.display(state: finished, minutes: 25, now: now) == .init(phase: .finished, left: 0, progress: 1))
    }

    // Checks that a running timer past its end shows no negative time, and that a paused timer ignores the clock.
    @Test func displayBounds() {
        let late = TimerState.running(duration: 1500, endsAt: now.addingTimeInterval(-3))
        #expect(TimerWidget.display(state: late, minutes: 25, now: now) == .init(phase: .running, left: 0, progress: 1))
        // A clock that stepped back gives more time left than the duration; the progress stays at 0.
        let early = TimerState.running(duration: 1500, endsAt: now.addingTimeInterval(2000))
        #expect(TimerWidget.display(state: early, minutes: 25, now: now).progress == 0)
        let paused = TimerState.paused(duration: 1500, left: 300)
        #expect(TimerWidget.display(state: paused, minutes: 25, now: now.addingTimeInterval(9999)).left == 300)
    }

    // Checks the rounding up and the two text formats.
    @Test func timeTextFormats() {
        #expect(TimerWidget.timeText(1500) == "25:00")
        #expect(TimerWidget.timeText(59.2) == "1:00")
        #expect(TimerWidget.timeText(0) == "0:00")
        #expect(TimerWidget.timeText(86_400) == "24:00:00")
        #expect(TimerWidget.timeText(3599.5) == "1:00:00")
        #expect(TimerWidget.timeText(-4) == "0:00")
    }

    // Checks that only a 2×2 tile drops the detail.
    @Test func detailBySize() {
        #expect(!TimerWidget.showsDetail(GridSize(columns: 2, rows: 2)))
        #expect(TimerWidget.showsDetail(GridSize(columns: 3, rows: 2)))
        #expect(TimerWidget.showsDetail(GridSize(columns: 2, rows: 3)))
        #expect(TimerWidget.showsDetail(GridSize(columns: 4, rows: 2)))
        #expect(TimerWidget.showsDetail(GridSize(columns: 2, rows: 4)))
    }

    // The ring must fit each digit, also when the last fraction of a second rounds up to an hour.
    @Test func compactTimeFitsHours() {
        let small = GridSize(columns: 2, rows: 2)
        let cases: [(TimeInterval, CGFloat)] = [(3599, 36), (3599.2, 25), (3600, 25), (35999, 25), (35999.1, 21), (86400, 21)]
        for (seconds, font) in cases {
            #expect(TimerWidget.timeSize(for: small, seconds: seconds) == font)
        }
    }

    // Narrow tiles need a smaller font than wide tiles.
    @Test func timeSizeBySize() {
        #expect(TimerWidget.timeSize(for: GridSize(columns: 2, rows: 2)) == 36)
        #expect(TimerWidget.timeSize(for: GridSize(columns: 2, rows: 3)) == 44)
        #expect(TimerWidget.timeSize(for: GridSize(columns: 2, rows: 9)) == 44)
        #expect(TimerWidget.timeSize(for: GridSize(columns: 3, rows: 2)) == 64)
        #expect(TimerWidget.timeSize(for: GridSize(columns: 8, rows: 2)) == 64)
        #expect(TimerWidget.timeSize(for: GridSize(columns: 3, rows: 3)) == 90)
        #expect(TimerWidget.timeSize(for: GridSize(columns: 4, rows: 4)) == 90)
    }

    // Checks that an id that is not a topic segment gives an error tile, and that a valid id gives none.
    @Test func badIDIsErrorTile() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        func placed(_ id: String) -> PlacedWidget {
            PlacedWidget(
                spec: WidgetSpec(id: id, type: "core.timer", frame: GridFrame(x: 0, y: 0, w: 2, h: 1), config: .emptyObject),
                problem: nil)
        }
        guard case .badConfig? = registry.problem(for: placed("Focus")) else {
            Issue.record("Expected badConfig for the id Focus")
            return
        }
        #expect(registry.problem(for: placed("focus")) == nil)
    }
}

@Suite("TimerWidget ticks")
struct TimerWidgetTickTests {
    // Checks that the tick start lies a whole number of seconds before endsAt.
    @Test func tickStartAlignsToEnd() {
        let end = Date(timeIntervalSinceReferenceDate: 1000.4)
        let start = TimerWidget.tickStart(duration: 1500, endsAt: end)
        #expect(end.timeIntervalSince(start) == 1500)
        let fractional = TimerWidget.tickStart(duration: 12.5, endsAt: end)
        #expect(end.timeIntervalSince(fractional) == 12.5)
    }
}
