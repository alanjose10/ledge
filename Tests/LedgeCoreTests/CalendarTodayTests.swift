import Foundation
import Testing
@testable import LedgeCore

private let london = TimeZone(identifier: "Europe/London")!
private var cal: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = london
    return c
}

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

private func item(
    _ title: String, _ start: Date, _ end: Date, allDay: Bool = false,
    declined: Bool = false, cancelled: Bool = false
) -> CalendarItem {
    CalendarItem(
        title: title, calendar: "Work", colorHex: "#0A84FF", start: start, end: end,
        isAllDay: allDay, declined: declined, cancelled: cancelled)
}

@Suite struct CalendarTodayTests {
    // Checks the first and last events of the seven local dates.
    @Test func selectsSevenDays() {
        let now = date(2026, 12, 11, 10)
        let items = [
            item("past", date(2026, 12, 11, 9), date(2026, 12, 11, 9, 30)),
            item("running", date(2026, 12, 11, 9, 30), date(2026, 12, 11, 10, 30)),
            item("crosses", date(2026, 12, 11, 23, 30), date(2026, 12, 12, 0, 30)),
            item("last", date(2026, 12, 17, 23), date(2026, 12, 18, 1)),
            item("outside", date(2026, 12, 18), date(2026, 12, 18, 1)),
            item("tomorrow", date(2026, 12, 12, 8), date(2026, 12, 12, 9)),
        ]
        let titles = CalendarToday.select(items, now: now, calendar: cal).events.map(\.title)
        #expect(titles == ["running", "crosses", "tomorrow", "last"])
    }

    // Checks that all-day events keep date order across the week.
    @Test func allDaySeparate() {
        let now = date(2026, 12, 11, 10)
        let items = [
            item("today", date(2026, 12, 11), date(2026, 12, 12), allDay: true),
            item("Afternoon off", date(2026, 12, 12), date(2026, 12, 13), allDay: true),
        ]
        let selection = CalendarToday.select(items, now: now, calendar: cal)
        #expect(selection.allDay.map(\.title) == ["today", "Afternoon off"])
        #expect(selection.events.isEmpty)
    }

    @Test func declinedAndCancelledOut() {
        let now = date(2026, 12, 11, 10)
        let start = date(2026, 12, 11, 11)
        let end = date(2026, 12, 11, 12)
        let items = [
            item("declined", start, end, declined: true),
            item("cancelled", start, end, cancelled: true),
            item("ok", start, end),
        ]
        #expect(CalendarToday.select(items, now: now, calendar: cal).events.map(\.title) == ["ok"])
    }

    @Test func sortedByStart() {
        let now = date(2026, 12, 11, 8)
        let items = [
            item("c", date(2026, 12, 11, 15), date(2026, 12, 11, 16)),
            item("a", date(2026, 12, 11, 9), date(2026, 12, 11, 10)),
            item("b", date(2026, 12, 11, 12), date(2026, 12, 11, 13)),
            item("a2", date(2026, 12, 11, 9), date(2026, 12, 11, 10)),
        ]
        #expect(
            CalendarToday.select(items, now: now, calendar: cal).events.map(\.title)
                == ["a", "a2", "b", "c"])
    }

    @Test func nextMidnightOnClockChange() {
        let now = date(2026, 3, 29, 12)
        let midnight = CalendarToday.nextMidnight(after: now, calendar: cal)
        #expect(midnight == date(2026, 3, 30))
        let startOfDay = date(2026, 3, 29)
        #expect(midnight.timeIntervalSince(startOfDay) == 23 * 3600)
    }

    // Checks both local clock changes at the end of the agenda.
    @Test func clockChangeDaysEndAtLocalMidnight() {
        // 2026-03-29 has 23 hours, 2026-10-25 has 25 hours in London.
        for (m, d) in [(3, 29), (10, 25)] {
            let now = date(2026, m, d - 6, 12)
            let items = [
                item("late", date(2026, m, d, 23, 30), date(2026, m, d + 1, 0, 15)),
                item("next", date(2026, m, d + 1, 0, 30), date(2026, m, d + 1, 1, 30)),
            ]
            let titles = CalendarToday.select(items, now: now, calendar: cal).events.map(\.title)
            #expect(titles == ["late"])
        }
        let longDay = CalendarToday.nextMidnight(after: date(2026, 10, 25, 12), calendar: cal)
        #expect(longDay.timeIntervalSince(date(2026, 10, 25)) == 25 * 3600)
    }

    @Test func newDayAfterMidnight() {
        let now = date(2026, 12, 12, 0, 1)
        let items = [
            item("meeting", date(2026, 12, 12, 9), date(2026, 12, 12, 10)),
            item("yesterday", date(2026, 12, 11), date(2026, 12, 12), allDay: true),
        ]
        let selection = CalendarToday.select(items, now: now, calendar: cal)
        #expect(selection.events.map(\.title) == ["meeting"])
        #expect(selection.allDay.isEmpty)
    }

    // Checks the private topic size when each event has a different calendar.
    @Test func topicLimitAcrossCalendars() {
        let start = date(2026, 12, 11, 9)
        let items = (0...1000).map { index in
            var event = item("Visit", start, start.addingTimeInterval(600))
            event.calendar = "Calendar \(index)"
            return event
        }
        let value = CalendarToday.value(CalendarSelection(allDay: [], events: items))
        guard case .array(let events)? = value["events"] else {
            Issue.record("No events array")
            return
        }
        #expect(events.count == 1000)
        #expect(events.last?["calendar"] == .string("Calendar 999"))
    }

    // Checks that a full day with long titles fits the store and retains both event types.
    @Test func largeCalendarFitsStore() async throws {
        let start = date(2026, 12, 11, 9)
        let title = String(repeating: "🌍", count: 200)
        let events = (0..<1000).map { index in
            var event = item(title, start, start.addingTimeInterval(600))
            event.calendar = "\(index)" + String(repeating: "🌍", count: 100)
            return event
        }
        let days = events.map { event in
            var day = event
            day.isAllDay = true
            return day
        }
        let value = CalendarToday.value(CalendarSelection(allDay: days, events: events))
        let store = StateStore(now: { start })
        try await store.publish(CalendarToday.topic, value)
        guard case .array(let timed)? = value["events"], case .array(let allDay)? = value["allDay"] else {
            Issue.record("No calendar arrays")
            return
        }
        #expect(timed.count >= 100)
        #expect(allDay.count >= 20)
    }

    @Test func valueShapeAndCaps() {
        let now = date(2026, 12, 11, 8)
        var events: [CalendarItem] = []
        for i in 0..<150 {
            events.append(
                item(
                    i == 0 ? String(repeating: "x", count: 300) : "e\(i)",
                    date(2026, 12, 11, 9).addingTimeInterval(Double(i)),
                    date(2026, 12, 11, 11)))
        }
        let allDay = (0..<25).map {
            item("d\($0)", date(2026, 12, 11), date(2026, 12, 12), allDay: true)
        }
        let selection = CalendarToday.select(events + allDay, now: now, calendar: cal)
        guard case .object(let root) = CalendarToday.value(selection),
            case .array(let list)? = root["events"], case .array(let days)? = root["allDay"],
            case .object(let first) = list[0]
        else {
            Issue.record("wrong shape")
            return
        }
        #expect(list.count == 100)
        #expect(days.count == 20)
        #expect(first["title"] == .string(String(repeating: "x", count: 200)))
        #expect(first["calendar"] == .string("Work"))
        #expect(first["color"] == .string("#0A84FF"))
        #expect(first["start"] == .number(date(2026, 12, 11, 9).timeIntervalSince1970))
        #expect(first["end"] == .number(date(2026, 12, 11, 11).timeIntervalSince1970))
        guard case .object(let day) = days[0] else { return }
        #expect(day["start"] == .number(date(2026, 12, 11).timeIntervalSince1970))
        #expect(day["end"] == .number(date(2026, 12, 12).timeIntervalSince1970))
    }

    @Test func deniedValue() {
        #expect(CalendarToday.deniedValue == .object(["permission": .string("denied")]))
        #expect(CalendarToday.topic.name == "calendar.today")
    }
}

@Suite struct CalendarNeedTests {
    private func placed(_ id: String, _ type: String, problem: WidgetProblem? = nil) -> PlacedWidget {
        PlacedWidget(spec: WidgetSpec(id: id, type: type, frame: GridFrame(x: 0, y: 0, w: 4, h: 4)), problem: problem)
    }

    private func layout(_ pages: [[PlacedWidget]]) -> ValidatedLayout {
        ValidatedLayout(
            grid: GridSize.required,
            pages: pages.enumerated().map { ValidatedPage(name: "p\($0.offset)", widgets: $0.element) })
    }

    // Checks that a calendar tile on any page needs the calendar, and a tile with a problem does not.
    @Test func isWantedByLayout() {
        #expect(CalendarToday.isWanted(by: layout([[placed("t", "core.timer")], [placed("c", "core.calendar")]])))
        #expect(!CalendarToday.isWanted(by: layout([[placed("t", "core.timer")]])))
        #expect(!CalendarToday.isWanted(by: layout([[placed("c", "core.calendar", problem: .outOfBounds)]])))
        #expect(!CalendarToday.isWanted(by: nil))
    }
}
