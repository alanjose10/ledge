import LedgeCore
import SwiftUI

/// The rest of today from the private `calendar.today` topic (spec 5.4). A tap does nothing.
public enum CalendarWidget: BuiltInWidget {
    public static let type = "core.calendar"
    public static let displayName = "Calendar"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 2, rows: 2))

    public struct Config: Decodable, Sendable, Equatable {
        public var calendars: [String]?

        private enum CodingKeys: String, CodingKey { case calendars }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let list = try container.decodeIfPresent([String].self, forKey: .calendars)
            if let list, list.isEmpty {
                throw DecodingError.dataCorruptedError(
                    forKey: .calendars, in: container, debugDescription: "The list of calendars is empty.")
            }
            calendars = list
        }
    }

    struct Event: Equatable {
        var title: String
        var calendar: String
        var colorHex: String?
        var start: Date
        var end: Date
    }

    struct AllDay: Equatable {
        var title: String
        var calendar: String
        var colorHex: String?
    }

    enum Content: Equatable {
        case noAccess
        case day(allDay: [AllDay], events: [Event])
    }

    static let maxEvents = 100
    static let maxAllDay = 20
    static let maxTitle = 120
    static let maxCalendarName = 64

    /// The value is untrusted, so each count, text and date has a bound. The order is the order of the topic.
    static func content(from value: JSONValue?, calendars: [String]?, now: Date) -> Content {
        guard case .object(let fields)? = value, fields["permission"]?.stringValue != "denied" else {
            return .noAccess
        }
        // Both sides get the same cut, so a title over the cut still matches. The service cuts at a longer length.
        let wanted = calendars.map { Set($0.map { BoundedText.cut($0, max: maxCalendarName) }) }
        func keeps(_ calendar: String) -> Bool { wanted?.contains(calendar) ?? true }

        var allDay: [AllDay] = []
        if case .array(let elements)? = fields["allDay"] {
            allDay = elements.prefix(maxAllDay).compactMap { element in
                guard let (title, calendar) = names(element), keeps(calendar) else { return nil }
                return AllDay(title: title, calendar: calendar, colorHex: element["color"]?.stringValue)
            }
        }
        var events: [Event] = []
        if case .array(let elements)? = fields["events"] {
            events = elements.prefix(maxEvents).compactMap { element in
                guard let (title, calendar) = names(element), keeps(calendar),
                    let start = date(element["start"]), let end = date(element["end"]),
                    end > start, end > now
                else { return nil }
                return Event(
                    title: title, calendar: calendar, colorHex: element["color"]?.stringValue, start: start, end: end)
            }
        }
        return .day(allDay: allDay, events: events)
    }

    private static func names(_ element: JSONValue) -> (String, String)? {
        guard let title = element["title"]?.stringValue, let calendar = element["calendar"]?.stringValue else { return nil }
        return (BoundedText.cut(title, max: maxTitle), BoundedText.cut(calendar, max: maxCalendarName))
    }

    private static func date(_ value: JSONValue?) -> Date? {
        guard let seconds = value?.numberValue, seconds.isFinite, seconds > 0, seconds < 1e11 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func allDayLine(_ items: [AllDay]) -> String? {
        items.isEmpty ? nil : items.map(\.title).joined(separator: " · ")
    }

    /// When rows do not all fit, one row holds "+N more".
    static func overflow(total: Int, fitting: Int) -> (shown: Int, more: Int) {
        if total <= fitting { return (total, 0) }
        let shown = max(fitting - 1, 0)
        return (shown, total - shown)
    }

    static func isInProgress(_ event: Event, now: Date) -> Bool {
        event.start <= now && now < event.end
    }

    static func timeRange(_ event: Event, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: event.start) + "–" + formatter.string(from: event.end)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        CalendarTile(calendars: config.calendars, unit: context.metrics.unit, state: context.state)
    }
}

private struct CalendarTile: View {
    let calendars: [String]?
    let unit: CGFloat

    @State private var observer: TopicObserver

    private var rowHeight: CGFloat { 44 * unit }
    private var rowSpacing: CGFloat { 6 * unit }

    init(calendars: [String]?, unit: CGFloat, state: StateStore) {
        self.calendars = calendars
        self.unit = unit
        _observer = State(initialValue: TopicObserver(store: state, topic: CalendarToday.topic))
    }

    var body: some View {
        // The tile drops an event at its end, so it checks the clock each minute.
        TimelineView(.everyMinute) { timeline in
            switch CalendarWidget.content(from: observer.entry?.value, calendars: calendars, now: timeline.date) {
            case .noAccess:
                PlaceholderText(text: "No calendar access", unit: unit)
            case .day(let allDay, let events):
                day(allDay: allDay, events: events, now: timeline.date)
            }
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func day(allDay: [CalendarWidget.AllDay], events: [CalendarWidget.Event], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10 * unit) {
            if let line = CalendarWidget.allDayLine(allDay) {
                Text(verbatim: line)
                    .font(.system(size: 19 * unit, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary)
                    .lineLimit(1)
            }
            if events.isEmpty {
                PlaceholderText(text: "Nothing left today", unit: unit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let fitting = max(Int((proxy.size.height + rowSpacing) / (rowHeight + rowSpacing)), 0)
                    let split = CalendarWidget.overflow(total: events.count, fitting: fitting)
                    VStack(alignment: .leading, spacing: rowSpacing) {
                        ForEach(Array(events.prefix(split.shown).enumerated()), id: \.offset) { _, event in
                            row(event, now: now)
                        }
                        if split.more > 0 {
                            Text(verbatim: "+\(split.more) more")
                                .font(.system(size: 19 * unit, weight: .medium))
                                .foregroundStyle(WidgetTheme.tertiary)
                                .frame(height: rowHeight, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ event: CalendarWidget.Event, now: Date) -> some View {
        let live = CalendarWidget.isInProgress(event, now: now)
        return HStack(spacing: 10 * unit) {
            if live {
                Capsule().fill(WidgetTheme.highlight).frame(width: 4 * unit)
            }
            Capsule()
                .fill(WidgetTheme.color(hex: event.colorHex) ?? WidgetTheme.gray)
                .frame(width: 5 * unit)
            VStack(alignment: .leading, spacing: 1 * unit) {
                Text(verbatim: CalendarWidget.timeRange(event))
                    .font(.system(size: 17 * unit, weight: .medium).monospacedDigit())
                    .foregroundStyle(WidgetTheme.secondary)
                Text(verbatim: event.title)
                    .font(.system(size: 22 * unit, weight: .semibold))
                    .foregroundStyle(WidgetTheme.primary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2 * unit)
        .frame(height: rowHeight)
        .background {
            if live { WidgetTheme.innerShape(unit: unit).fill(WidgetTheme.highlight.opacity(0.14)) }
        }
    }
}
