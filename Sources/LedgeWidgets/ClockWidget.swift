import LedgeCore
import SwiftUI

public enum ClockWidget: BuiltInWidget {
    public static let type = "core.clock"
    public static let displayName = "Clock"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 2))

    public struct Config: Decodable, Sendable, Equatable {
        public var hour24: Bool?
        public var showSeconds: Bool
        public var showDate: Bool
        public var timeZone: String?

        public init(hour24: Bool? = nil, showSeconds: Bool = false, showDate: Bool = true, timeZone: String? = nil) {
            self.hour24 = hour24
            self.showSeconds = showSeconds
            self.showDate = showDate
            self.timeZone = timeZone
        }

        // The `style` key is not declared, so the decoder ignores it.
        private enum Key: String, CodingKey { case hour24, showSeconds, showDate, timeZone }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            hour24 = try c.decodeIfPresent(Bool.self, forKey: .hour24)
            showSeconds = try c.decodeIfPresent(Bool.self, forKey: .showSeconds) ?? false
            showDate = try c.decodeIfPresent(Bool.self, forKey: .showDate) ?? true
            timeZone = try c.decodeIfPresent(String.self, forKey: .timeZone)
            if let name = timeZone, TimeZone(identifier: name) == nil {
                throw DecodingError.dataCorruptedError(
                    forKey: .timeZone, in: c, debugDescription: "unknown time zone \(name)")
            }
        }
    }

    static func zone(_ config: Config, systemZone: TimeZone) -> TimeZone {
        config.timeZone.flatMap { TimeZone(identifier: $0) } ?? systemZone
    }

    static func timeText(_ date: Date, config: Config, locale: Locale, systemZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone(config, systemZone: systemZone)
        let seconds = config.showSeconds ? ":ss" : ""
        switch config.hour24 {
        case true?: formatter.dateFormat = "HH:mm\(seconds)"
        case false?: formatter.dateFormat = "h:mm\(seconds) a"
        case nil: formatter.setLocalizedDateFormatFromTemplate(config.showSeconds ? "jmmss" : "jmm")
        }
        return formatter.string(from: date)
    }

    static func dateText(_ date: Date, config: Config, locale: Locale, systemZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone(config, systemZone: systemZone)
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: date)
    }

    /// A 2-row tile has room only for the time.
    static func showsDate(config: Config, size: GridSize) -> Bool {
        config.showDate && size.rows >= 3
    }

    /// The font size of the time in grid units.
    static func timeSize(for size: GridSize) -> CGFloat {
        size.rows >= 3 ? 132 : 84
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        ClockView(config: config, size: context.size, unit: context.metrics.unit)
    }
}

private struct ClockView: View {
    let config: ClockWidget.Config
    let size: GridSize
    let unit: CGFloat

    private var showsDate: Bool { ClockWidget.showsDate(config: config, size: size) }
    private var timeFont: CGFloat { ClockWidget.timeSize(for: size) * unit }

    var body: some View {
        // The minute schedule keeps the redraw rate low when seconds are off.
        if config.showSeconds {
            TimelineView(.periodic(from: .now, by: 1)) { content(at: $0.date) }
        } else {
            TimelineView(.everyMinute) { content(at: $0.date) }
        }
    }

    private func content(at date: Date) -> some View {
        let zone = TimeZone.current
        let local = ClockWidget.zone(config, systemZone: zone)
        return VStack(alignment: .leading, spacing: 6 * unit) {
            if showsDate {
                HStack(spacing: 12 * unit) {
                    Text(ClockWidget.dateText(date, config: config, locale: .current, systemZone: zone))
                        .font(.system(size: 24 * unit, weight: .semibold))
                        .foregroundStyle(WidgetTheme.highlight)
                    Spacer(minLength: 0)
                    if let name = local.abbreviation(for: date) {
                        Text(verbatim: name)
                            .font(.system(size: 18 * unit, weight: .medium))
                            .foregroundStyle(WidgetTheme.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            Text(ClockWidget.timeText(date, config: config, locale: .current, systemZone: zone))
                .font(.system(size: timeFont, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(WidgetTheme.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .frame(maxWidth: .infinity, alignment: showsDate ? .leading : .center)
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
    }
}
