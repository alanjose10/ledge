import LedgeCore
import SwiftUI

/// Seven local dates from the private `calendar.today` topic. A tap does nothing.
public enum CalendarWidget: BuiltInWidget {
    public static let type = "core.calendar"
    public static let displayName = "Calendar"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 4))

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
        var interval: DateInterval?
    }

    enum Content: Equatable {
        case noAccess
        case day(allDay: [AllDay], events: [Event])
    }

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
            for element in elements.prefix(CalendarToday.maxTopicItems) {
                guard let (title, calendar) = names(element), keeps(calendar) else { continue }
                var interval: DateInterval?
                if element["start"] != nil || element["end"] != nil {
                    guard let start = date(element["start"]), let end = date(element["end"]),
                        start < end, end > now else { continue }
                    interval = DateInterval(start: start, end: end)
                }
                allDay.append(AllDay(
                    title: title, calendar: calendar, colorHex: element["color"]?.stringValue, interval: interval))
                if allDay.count == CalendarToday.maxAllDay { break }
            }
        }
        var events: [Event] = []
        if case .array(let elements)? = fields["events"] {
            for element in elements.prefix(CalendarToday.maxTopicItems) {
                guard let (title, calendar) = names(element), keeps(calendar),
                    let start = date(element["start"]), let end = date(element["end"]),
                    end > start, end > now
                else { continue }
                events.append(Event(
                    title: title, calendar: calendar, colorHex: element["color"]?.stringValue, start: start, end: end))
                if events.count == CalendarToday.maxEvents { break }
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

    struct AgendaRow {
        var dayLabel: String?
        var event: Event?
        var allDay: String?
    }

    static func agenda(
        allDay: [AllDay], events: [Event], now: Date, calendar: Calendar = .current
    ) -> [AgendaRow] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE d"
        var result: [AgendaRow] = []
        var start = calendar.startOfDay(for: now)
        for offset in 0..<CalendarToday.agendaDays {
            let end = CalendarToday.nextMidnight(after: start, calendar: calendar)
            let first = result.count
            let days = allDay.filter { item in
                guard let interval = item.interval else { return offset == 0 }
                return interval.start < end && interval.end > start
            }
            if let line = allDayLine(days) {
                result.append(AgendaRow(allDay: line))
            }
            for event in events where event.start < end && (offset == 0 || event.start >= start) {
                result.append(AgendaRow(event: event))
            }
            if result.count > first {
                result[first].dayLabel = switch offset {
                case 0: "Today"
                case 1: "Tomorrow"
                default: formatter.string(from: start)
                }
            }
            start = end
        }
        return result
    }

    struct Rows {
        let compact: Bool
        let height: CGFloat
        let spacing: CGFloat
        let capacity: Int

        init(total: Int, available: CGFloat, unit: CGFloat) {
            let normalHeight = 44 * unit
            let normalSpacing = 6 * unit
            compact = CGFloat(total) * (normalHeight + normalSpacing) > available + normalSpacing
            height = compact ? 28 * unit : normalHeight
            spacing = compact ? 4 * unit : normalSpacing
            capacity = max(Int((available + spacing) / (height + spacing)), 0)
        }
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

    static func timeRange(_ event: Event, now: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: max(now, event.start))
        let end = calendar.startOfDay(for: event.end)
        let days = calendar.dateComponents([.day], from: start, to: end).day ?? 0
        let prefix = event.start < start ? "Until " : formatter.string(from: event.start) + "–"
        return prefix + formatter.string(from: event.end) + (days > 0 ? " +\(days)d" : "")
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        CalendarTile(calendars: config.calendars, unit: context.metrics.unit, state: context.state)
    }
}

private struct CalendarTile: View {
    let calendars: [String]?
    let unit: CGFloat

    @State private var observer: TopicObserver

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
                let agenda = CalendarWidget.agenda(allDay: allDay, events: events, now: timeline.date)
                if agenda.isEmpty {
                    PlaceholderText(text: "No events in the next 7 days", unit: unit)
                } else {
                    list(agenda, now: timeline.date)
                }
            }
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func list(_ agenda: [CalendarWidget.AgendaRow], now: Date) -> some View {
        GeometryReader { proxy in
            let rows = CalendarWidget.Rows(total: agenda.count, available: proxy.size.height, unit: unit)
            let split = CalendarWidget.overflow(total: agenda.count, fitting: rows.capacity)
            let narrow = proxy.size.width < 360 * unit
            let dateWidth = (narrow ? 68 : 92) * unit
            let count = CGFloat(max(1, min(agenda.count, rows.capacity)))
            let height = min(rows.height + 10 * unit, (proxy.size.height + rows.spacing) / count - rows.spacing)
            VStack(alignment: .leading, spacing: rows.spacing) {
                ForEach(Array(agenda.prefix(split.shown).enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8 * unit) {
                        Text(verbatim: item.dayLabel ?? "")
                            .font(.system(size: (narrow ? 15 : 18) * unit, weight: .semibold))
                            .foregroundStyle(item.dayLabel == "Today" ? WidgetTheme.highlight : WidgetTheme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(width: dateWidth, alignment: .leading)
                        details(item, now: now, rows: rows, narrow: narrow)
                    }
                    .frame(height: height)
                    .overlay(alignment: .top) {
                        if index > 0, item.dayLabel != nil {
                            Rectangle()
                                .fill(WidgetTheme.separator)
                                .frame(height: unit)
                                .offset(y: -rows.spacing / 2)
                        }
                    }
                }
                if split.more > 0 {
                    Text(verbatim: "+\(split.more) more")
                        .font(.system(size: 16 * unit, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary)
                        .padding(.leading, dateWidth + 8 * unit)
                        .frame(height: height)
                }
            }
        }
    }

    private func details(
        _ item: CalendarWidget.AgendaRow, now: Date, rows: CalendarWidget.Rows, narrow: Bool
    ) -> some View {
        let compact = rows.compact
        let live = item.event.map { CalendarWidget.isInProgress($0, now: now) } ?? false
        let layout = compact
            ? AnyLayout(HStackLayout(spacing: 6 * unit))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: unit))
        let title = item.event?.title ?? item.allDay ?? ""
        let time = item.event.map { CalendarWidget.timeRange($0, now: now) } ?? "All day"
        return HStack(spacing: 7 * unit) {
            Capsule()
                .fill(WidgetTheme.color(hex: item.event?.colorHex) ?? WidgetTheme.gray)
                .frame(width: 3 * unit, height: (compact ? 18 : 34) * unit)
            layout {
                Text(verbatim: title)
                    .font(.system(size: (compact ? (narrow ? 16 : 18) : 20) * unit, weight: .semibold))
                    .foregroundStyle(WidgetTheme.primary)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: time)
                    .font(.system(size: (compact && narrow ? 13 : 16) * unit, weight: .medium).monospacedDigit())
                    .foregroundStyle(live ? WidgetTheme.highlight : WidgetTheme.secondary)
                    .layoutPriority(1)
            }
            .lineLimit(1)
        }
        .padding(.trailing, 5 * unit)
        .frame(height: rows.height)
        .background {
            if live {
                WidgetTheme.innerShape(unit: unit).fill(WidgetTheme.highlight.opacity(0.12))
            }
        }
    }
}
