import Foundation

/// One calendar event as plain values, so the filter needs no EventKit.
public struct CalendarItem: Sendable, Equatable {
    public var title: String
    public var calendar: String
    public var colorHex: String?
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var declined: Bool
    public var cancelled: Bool

    public init(
        title: String, calendar: String, colorHex: String?, start: Date, end: Date,
        isAllDay: Bool, declined: Bool, cancelled: Bool
    ) {
        self.title = title
        self.calendar = calendar
        self.colorHex = colorHex
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.declined = declined
        self.cancelled = cancelled
    }
}

public struct CalendarSelection: Sendable, Equatable {
    public var allDay: [CalendarItem]
    public var events: [CalendarItem]

    public init(allDay: [CalendarItem], events: [CalendarItem]) {
        self.allDay = allDay
        self.events = events
    }
}

public enum CalendarToday {
    public static let topic = Topic("calendar.today")!
    public static let deniedValue: JSONValue = .object(["permission": .string("denied")])

    package static let maxTopicItems = 1000
    package static let maxEvents = 100
    package static let maxAllDay = 20
    static let maxTitle = 200
    static let maxCalendarName = 100

    /// True when a `core.calendar` tile with no layout problem is on a page. A tile with a problem shows its error,
    /// not the calendar, so it is no reason to ask for access.
    public static func isWanted(by layout: ValidatedLayout?) -> Bool {
        layout?.widgets(ofType: "core.calendar").contains { $0.problem == nil } ?? false
    }

    /// The next local midnight comes from `Calendar`, because a clock-change day has 23 or 25 hours.
    public static func nextMidnight(after now: Date, calendar: Calendar) -> Date {
        let startOfToday = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(24 * 3600)
    }

    package static let agendaDays = 7

    package static func agendaEnd(now: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: agendaDays, to: start)
            ?? start.addingTimeInterval(Double(agendaDays) * 86_400)
    }

    public static func select(_ items: [CalendarItem], now: Date, calendar: Calendar)
        -> CalendarSelection
    {
        let end = agendaEnd(now: now, calendar: calendar)
        let kept = items.filter {
            !$0.declined && !$0.cancelled && $0.end > now && $0.start < end
        }
        let events = kept.filter { !$0.isAllDay }.sorted {
            $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title
        }
        let allDay = kept.filter(\.isAllDay).sorted {
            $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title
        }
        return CalendarSelection(allDay: allDay, events: events)
    }

    public static func value(_ selection: CalendarSelection) -> JSONValue {
        let encoder = LedgeJSON.encoder()
        var remaining = StateStore.maxValueBytes - #"{"allDay":[],"events":[]}"#.utf8.count
        func append(_ items: ArraySlice<JSONValue>, to list: inout [JSONValue]) {
            for item in items {
                guard let size = try? encoder.encode(item).count else { continue }
                let cost = size + (list.isEmpty ? 0 : 1)
                guard cost <= remaining else { break }
                list.append(item)
                remaining -= cost
            }
        }

        // Reserve the original all-day rows before timed events use the rest of the byte budget.
        let days = entries(selection.allDay, timed: false)
        var allDay: [JSONValue] = []
        var events: [JSONValue] = []
        append(days.prefix(maxAllDay), to: &allDay)
        append(entries(selection.events, timed: true)[...], to: &events)
        append(days.dropFirst(maxAllDay), to: &allDay)
        return .object(["allDay": .array(allDay), "events": .array(events)])
    }

    // Tiles can select different calendars. No tile needs more than its limit from any one calendar.
    private static func entries(_ items: [CalendarItem], timed: Bool) -> [JSONValue] {
        let limit = timed ? maxEvents : maxAllDay
        var counts: [String: Int] = [:]
        var result: [JSONValue] = []
        for item in items {
            let name = BoundedText.cut(item.calendar, max: maxCalendarName)
            guard counts[name, default: 0] < limit else { continue }
            counts[name, default: 0] += 1
            result.append(entry(item, calendar: name))
            if result.count == maxTopicItems { break }
        }
        return result
    }

    private static func entry(_ item: CalendarItem, calendar: String) -> JSONValue {
        var object: [String: JSONValue] = [
            "title": .string(BoundedText.cut(item.title, max: maxTitle)),
            "calendar": .string(calendar),
        ]
        if let color = item.colorHex { object["color"] = .string(color) }
        object["start"] = .number(item.start.timeIntervalSince1970)
        object["end"] = .number(item.end.timeIntervalSince1970)
        return .object(object)
    }
}
