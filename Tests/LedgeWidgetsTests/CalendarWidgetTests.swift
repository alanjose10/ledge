import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@Suite struct CalendarWidgetTests {
    private let now = Date(timeIntervalSince1970: 1_796_983_000)

    private func event(
        _ title: String, calendar: String = "Work", start: Double = 1_796_983_200, end: Double = 1_796_984_100
    ) -> JSONValue {
        .object([
            "title": .string(title), "calendar": .string(calendar), "color": .string("#0A84FF"),
            "start": .number(start), "end": .number(end),
        ])
    }

    private func allDay(_ title: String, calendar: String = "Home") -> JSONValue {
        .object(["title": .string(title), "calendar": .string(calendar), "color": .string("#FF9F0A")])
    }

    private func day(
        _ content: CalendarWidget.Content
    ) -> (allDay: [CalendarWidget.AllDay], events: [CalendarWidget.Event])? {
        if case .day(let allDay, let events) = content { return (allDay, events) }
        return nil
    }

    private func value(allDay: [JSONValue] = [], events: [JSONValue] = []) -> JSONValue {
        .object(["allDay": .array(allDay), "events": .array(events)])
    }

    // Checks that the value of the spec gives one all-day item and one event.
    @Test func parsesSpecValue() throws {
        let content = CalendarWidget.content(
            from: value(allDay: [allDay("Holiday")], events: [event("Standup")]), calendars: nil, now: now)
        let parsed = try #require(day(content))
        #expect(parsed.allDay == [.init(title: "Holiday", calendar: "Home", colorHex: "#FF9F0A")])
        #expect(parsed.events == [
            .init(
                title: "Standup", calendar: "Work", colorHex: "#0A84FF",
                start: Date(timeIntervalSince1970: 1_796_983_200), end: Date(timeIntervalSince1970: 1_796_984_100))
        ])
    }

    // Checks that no value and the denied value both give the no-access content.
    @Test func noAccess() {
        #expect(CalendarWidget.content(from: nil, calendars: nil, now: now) == .noAccess)
        #expect(CalendarWidget.content(from: CalendarToday.deniedValue, calendars: nil, now: now) == .noAccess)
    }

    // Checks that the `calendars` filter keeps both timed and all-day items, and matches each calendar with a title.
    @Test func calendarsConfig() throws {
        let source = value(
            allDay: [allDay("Holiday", calendar: "Home"), allDay("Offsite", calendar: "Work")],
            events: [event("A", calendar: "Work"), event("B", calendar: "Home"), event("C", calendar: "Work")])
        let work = try #require(day(CalendarWidget.content(from: source, calendars: ["Work"], now: now)))
        #expect(work.events.map(\.title) == ["A", "C"])
        #expect(work.allDay.map(\.title) == ["Offsite"])
        let all = try #require(day(CalendarWidget.content(from: source, calendars: nil, now: now)))
        #expect(all.events.count == 3)
    }

    // Checks that a calendar title over the display cut still matches its full title in `calendars`.
    @Test func longCalendarTitleMatches() throws {
        let long = String(repeating: "c", count: 64) + "-work"
        let other = String(repeating: "d", count: 80)
        let source = value(
            allDay: [allDay("Offsite", calendar: long)], events: [event("A", calendar: long), event("B", calendar: other)])
        let parsed = try #require(day(CalendarWidget.content(from: source, calendars: [long], now: now)))
        #expect(parsed.events.map(\.title) == ["A"])
        #expect(parsed.allDay.map(\.title) == ["Offsite"])
        #expect(try #require(parsed.events.first).calendar.count == 64)
    }

    // Checks that an event that ends at `now` is dropped, and one that ends later stays.
    @Test func endedEventDropped() throws {
        let t = now.timeIntervalSince1970
        let source = value(events: [event("Over", start: t - 600, end: t), event("Live", start: t - 600, end: t + 1)])
        let parsed = try #require(day(CalendarWidget.content(from: source, calendars: nil, now: now)))
        #expect(parsed.events.map(\.title) == ["Live"])
    }

    // Checks the count, text and date bounds of the untrusted value.
    @Test func valueBounds() throws {
        let t = now.timeIntervalSince1970
        var events = (0..<150).map { event("E\($0)", start: t + 60, end: t + 120) }
        events.append(event(String(repeating: "x", count: 500)))
        let many = try #require(day(CalendarWidget.content(from: value(events: events), calendars: nil, now: now)))
        #expect(many.events.count == 100)

        let long = try #require(day(CalendarWidget.content(
            from: value(events: [event(String(repeating: "x", count: 500), calendar: String(repeating: "c", count: 200))]),
            calendars: nil, now: now)))
        #expect(long.events[0].title.count == 120)
        #expect(long.events[0].calendar.count == 64)

        let bad: [JSONValue] = [
            event("Backwards", start: t + 500, end: t + 400),
            event("Empty", start: t + 500, end: t + 500),
            .object(["title": .string("Text"), "calendar": .string("Work"), "start": .string("x"), "end": .number(t + 9)]),
            event("Infinite", start: t, end: .infinity),
            event("Kept", start: t, end: t + 60),
        ]
        let parsed = try #require(day(CalendarWidget.content(from: value(events: bad), calendars: nil, now: now)))
        #expect(parsed.events.map(\.title) == ["Kept"])

        let items = (0..<30).map { allDay("D\($0)") }
        let capped = try #require(day(CalendarWidget.content(from: value(allDay: items), calendars: nil, now: now)))
        #expect(capped.allDay.count == 20)
    }

    // Checks that the all-day titles join with a middle dot, and none gives nil.
    @Test func allDayLineJoins() {
        let items = [
            CalendarWidget.AllDay(title: "Holiday", calendar: "Home", colorHex: nil),
            CalendarWidget.AllDay(title: "Sam's birthday", calendar: "Home", colorHex: nil),
        ]
        #expect(CalendarWidget.allDayLine(items) == "Holiday · Sam's birthday")
        #expect(CalendarWidget.allDayLine([]) == nil)
    }

    // Checks the overflow rule: one row holds "+N more" when the rows do not all fit.
    @Test func overflowCounts() {
        func check(_ total: Int, _ fitting: Int, _ shown: Int, _ more: Int) {
            let result = CalendarWidget.overflow(total: total, fitting: fitting)
            #expect(result.shown == shown && result.more == more)
        }
        check(0, 3, 0, 0)
        check(1, 3, 1, 0)
        check(3, 3, 3, 0)
        check(4, 3, 2, 2)
        check(10, 3, 2, 8)
        check(2, 0, 0, 2)
    }

    // Checks that an event is in progress from its start until, but not at, its end.
    @Test func inProgress() {
        let t = now.timeIntervalSince1970
        func make(_ start: Double, _ end: Double) -> CalendarWidget.Event {
            .init(title: "e", calendar: "c", colorHex: nil, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        }
        #expect(CalendarWidget.isInProgress(make(t - 10, t + 10), now: now))
        #expect(CalendarWidget.isInProgress(make(t, t + 10), now: now))
        #expect(!CalendarWidget.isInProgress(make(t + 1, t + 10), now: now))
        #expect(!CalendarWidget.isInProgress(make(t - 10, t), now: now))
    }

    // Checks that a missing `calendars` key gives nil and an empty list fails.
    @Test func configDecode() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(CalendarWidget.Config.self, from: Data("{}".utf8)).calendars == nil)
        #expect(try decoder.decode(CalendarWidget.Config.self, from: Data(#"{"calendars":["Work"]}"#.utf8)).calendars == ["Work"])
        #expect(throws: (any Error).self) {
            try decoder.decode(CalendarWidget.Config.self, from: Data(#"{"calendars":[]}"#.utf8))
        }
    }
}
