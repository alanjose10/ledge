import LedgeCore
import SwiftUI

/// The weather of one city, from the topic that the weather service fills (spec 5.2).
public enum WeatherWidget: BuiltInWidget {
    public static let type = "core.weather"
    public static let displayName = "Weather"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 2, rows: 2))

    public typealias Config = WeatherConfig

    static let maxCity = 64
    static let maxHours = 48
    static let shownHours = 6
    static let staleAfter: TimeInterval = 1200
    static let noDataAfter: TimeInterval = 3 * 3600
    /// The most time that `updatedAt` can be after `now`. This allows for a small clock skew. A later time is not valid.
    static let maxAheadOfNow: TimeInterval = 300

    struct Report: Equatable {
        var city: String
        var updatedAt: Date
        var temperature: Double
        var code: Int
        var isDay: Bool
        var high: Double?
        var low: Double?
        var rainChance: Int?
        var hours: [WeatherHour]
    }

    enum Content: Equatable {
        case report(Report)
        case notFound
        case noData
    }

    enum Detail: Equatable { case compact, medium, full }

    /// The value is untrusted, so each number has a bound. A value that fails a bound gives `.noData`.
    static func content(from value: JSONValue?, now: Date) -> Content {
        guard case .object(let fields)? = value else { return .noData }
        if fields["problem"]?.stringValue == "not-found" { return .notFound }
        guard let city = fields["city"]?.stringValue,
            let updated = fields["updatedAt"]?.numberValue, updated.isFinite, updated > 0, updated < 1e11,
            let current = fields["now"],
            let temperature = celsius(current["temperature"]),
            let code = code(current["code"])
        else { return .noData }
        let updatedAt = Date(timeIntervalSince1970: updated)
        let age = now.timeIntervalSince(updatedAt)
        guard age <= noDataAfter, age >= -maxAheadOfNow else { return .noData }
        let today = fields["today"]
        var hours: [WeatherHour] = []
        if case .array(let elements)? = fields["hours"] {
            hours = elements.prefix(maxHours).compactMap(hour)
        }
        return .report(
            Report(
                city: BoundedText.cut(city, max: maxCity), updatedAt: updatedAt, temperature: temperature, code: code,
                isDay: { if case .bool(let flag)? = current["isDay"] { return flag } else { return true } }(),
                high: celsius(today?["high"]), low: celsius(today?["low"]),
                rainChance: today?["rainChance"]?.numberValue.flatMap {
                    $0.isFinite ? Int(min(max($0, 0), 100).rounded()) : nil
                },
                hours: hours))
    }

    private static func celsius(_ value: JSONValue?) -> Double? {
        guard let number = value?.numberValue, number.isFinite, number >= -100, number <= 100 else { return nil }
        return number
    }

    private static func code(_ value: JSONValue?) -> Int? {
        guard let number = value?.numberValue, number.isFinite, number >= 0, number <= 99 else { return nil }
        return Int(number)
    }

    private static func hour(_ element: JSONValue) -> WeatherHour? {
        guard let at = element["at"]?.numberValue, at.isFinite, at > 0, at < 1e11,
            let temperature = celsius(element["temperature"]), let code = code(element["code"])
        else { return nil }
        var isDay = true
        if case .bool(let flag)? = element["isDay"] { isDay = flag }
        return WeatherHour(at: Date(timeIntervalSince1970: at), temperature: temperature, code: code, isDay: isDay)
    }

    static func isStale(updatedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(updatedAt) > staleAfter
    }

    static func degrees(_ celsius: Double, units: WeatherConfig.Units) -> Int {
        let value = units == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return Int(value.rounded())
    }

    static func nextHours(_ hours: [WeatherHour], now: Date) -> [WeatherHour] {
        Array(hours.filter { $0.at > now }.prefix(shownHours))
    }

    static func detail(for size: GridSize) -> Detail {
        if size.columns <= 3 { return .compact }
        if size.rows <= 3 { return .medium }
        return .full
    }

    static func updatedText(updatedAt: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return "Updated " + formatter.string(from: updatedAt)
    }

    static func hourLabel(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH"
        return formatter.string(from: date)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        WeatherTile(config: config, size: context.size, unit: context.metrics.unit, state: context.state)
    }
}

private struct WeatherTile: View {
    let config: WeatherWidget.Config
    let size: GridSize
    let unit: CGFloat

    @State private var observer: TopicObserver

    init(config: WeatherWidget.Config, size: GridSize, unit: CGFloat, state: StateStore) {
        self.config = config
        self.size = size
        self.unit = unit
        _observer = State(initialValue: TopicObserver(store: state, topic: config.topic))
    }

    var body: some View {
        Group {
            // The age follows the clock, so the tile checks it each minute.
            TimelineView(.everyMinute) { timeline in
                switch WeatherWidget.content(from: observer.entry?.value, now: timeline.date) {
                case .report(let report): filled(report, now: timeline.date)
                case .notFound: PlaceholderText(text: "City not found", unit: unit)
                case .noData: PlaceholderText(text: "No weather data", unit: unit)
                }
            }
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(
                colors: [WidgetTheme.highlight.opacity(0.13), .clear],
                center: .topTrailing, startRadius: 0, endRadius: CGFloat(size.columns) * 75 * unit)
                .clipShape(WidgetTheme.tileShape(unit: unit))
        }
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func temp(_ celsius: Double) -> String {
        "\(WeatherWidget.degrees(celsius, units: config.units))°"
    }

    @ViewBuilder private func filled(_ report: WeatherWidget.Report, now: Date) -> some View {
        let detail = WeatherWidget.detail(for: size)
        let stale = WeatherWidget.isStale(updatedAt: report.updatedAt, now: now)
        VStack(alignment: .leading, spacing: 8 * unit) {
            if detail == .full {
                HStack(spacing: 8 * unit) {
                    Text(verbatim: report.city)
                        .font(.system(size: 23 * unit, weight: .semibold))
                        .foregroundStyle(WidgetTheme.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if let rain = report.rainChance {
                        Label(title: { Text(verbatim: "\(rain)%") }, icon: { Image(systemName: "drop.fill") })
                            .font(.system(size: 19 * unit, weight: .medium).monospacedDigit())
                            .foregroundStyle(WidgetTheme.highlight)
                            .lineLimit(1)
                    }
                }
            }
            main(report, detail: detail)
            if detail == .full {
                Spacer(minLength: 0)
                hours(report, now: now)
            }
            if stale {
                Text(verbatim: WeatherWidget.updatedText(updatedAt: report.updatedAt))
                    .font(.system(size: 17 * unit, weight: .medium))
                    .foregroundStyle(WidgetTheme.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: detail == .compact ? .center : .leading)

    }

    @ViewBuilder private func main(_ report: WeatherWidget.Report, detail: WeatherWidget.Detail) -> some View {
        let symbol = Image(systemName: WeatherCode.symbol(code: report.code, isDay: report.isDay))
            .symbolRenderingMode(.multicolor)
        if detail == .compact {
            VStack(spacing: 4 * unit) {
                symbol.font(.system(size: 40 * unit))
                Text(verbatim: temp(report.temperature))
                    .font(.system(size: 48 * unit, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(WidgetTheme.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 14 * unit) {
                Text(verbatim: temp(report.temperature))
                    .font(.system(size: (detail == .full ? 80 : 56) * unit, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(WidgetTheme.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                VStack(alignment: .leading, spacing: 2 * unit) {
                    Text(verbatim: WeatherCode.word(code: report.code))
                        .font(.system(size: 24 * unit, weight: .semibold))
                        .foregroundStyle(WidgetTheme.primary)
                    if let high = report.high, let low = report.low {
                        Text(verbatim: "H \(temp(high))  L \(temp(low))")
                            .font(.system(size: 19 * unit, weight: .medium).monospacedDigit())
                            .foregroundStyle(WidgetTheme.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                symbol.font(.system(size: (size.columns >= 5 ? 58 : 38) * unit))
            }
        }
    }

    private func hours(_ report: WeatherWidget.Report, now: Date) -> some View {
        HStack(spacing: 6 * unit) {
            ForEach(Array(WeatherWidget.nextHours(report.hours, now: now).enumerated()), id: \.offset) { _, hour in
                VStack(spacing: 4 * unit) {
                    Text(verbatim: WeatherWidget.hourLabel(hour.at))
                        .font(.system(size: 17 * unit, weight: .medium).monospacedDigit())
                        .foregroundStyle(WidgetTheme.secondary)
                    Image(systemName: WeatherCode.symbol(code: hour.code, isDay: hour.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 26 * unit))
                        .frame(height: 30 * unit)
                    Text(verbatim: temp(hour.temperature))
                        .font(.system(size: 21 * unit, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(WidgetTheme.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 14 * unit)
        .overlay(alignment: .top) { WidgetTheme.separator.frame(height: max(1, unit)) }
    }
}
