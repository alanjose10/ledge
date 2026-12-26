import LedgeCore
import SwiftUI

/// The used part of one or more limits, each with its reset time and its pace (`guides/usage.md`, "Usage widget").
public enum UsageWidget: BuiltInWidget {
    public static let type = "core.usage"
    public static let displayName = "Usage"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 4))

    public typealias Config = TopicWidgetConfig

    static let maxWindows = 4
    static let maxLabel = 24

    public struct Window: Equatable {
        public var label: String
        /// In `0...100`.
        public var used: Double
        public var resetsAt: Date?
        /// The length of the window in seconds. The pace needs it.
        public var period: TimeInterval?

        public init(label: String, used: Double, resetsAt: Date? = nil, period: TimeInterval? = nil) {
            self.label = label
            self.used = used
            self.resetsAt = resetsAt
            self.period = period
        }
    }

    /// One short fact below the windows, such as a rate or a count.
    public struct Stat: Equatable {
        public var label: String
        public var value: String
        public var detail: String?
        public var colorHex: String?
    }

    /// A row of bars, one for each value, such as one for each day.
    public struct Series: Equatable {
        public var label: String
        public var values: [Double]
        /// One short text below each bar, or empty.
        public var labels: [String]
        /// A value that the bars are compared with. A bar above it has the warning color.
        public var mark: Double?
    }

    public struct Content: Equatable {
        public var title: String
        public var windows: [Window]
        public var stats: [Stat] = []
        public var series: Series?
    }

    static let maxStats = 4
    static let maxSeriesValues = 31

    public enum Pace: Equatable {
        /// The window is too new for a judgement, or the value has no period.
        case unknown
        case onTrack
        /// At this rate the limit comes before the reset, at this time.
        case over(runsOutAt: Date)
        case atLimit
    }

    /// An object with a `windows` array. An element with no string `label` or no finite number `used` is skipped.
    /// The value is untrusted, so each number has a bound and only the first windows count.
    static func content(from value: JSONValue?) -> Content? {
        guard case .object(let fields)? = value, case .array(let elements)? = fields["windows"] else { return nil }
        let windows = elements.prefix(maxWindows * 4).compactMap { element -> Window? in
            guard let label = element["label"]?.stringValue, let used = element["used"]?.numberValue, used.isFinite
            else { return nil }
            let reset = element["resetsAt"]?.numberValue.flatMap { seconds -> Date? in
                seconds.isFinite && seconds > 0 && seconds < 1e11 ? Date(timeIntervalSince1970: seconds) : nil
            }
            let period = element["period"]?.numberValue.flatMap { seconds -> TimeInterval? in
                seconds.isFinite && seconds >= 60 && seconds <= 366 * 86_400 ? seconds : nil
            }
            return Window(
                label: String(label.prefix(maxLabel)), used: min(max(used, 0), 100), resetsAt: reset, period: period)
        }
        guard !windows.isEmpty else { return nil }
        let title = fields["title"]?.stringValue.map { String($0.prefix(maxLabel)) } ?? "Usage"
        return Content(
            title: title, windows: Array(windows.prefix(maxWindows)), stats: stats(from: fields["stats"]),
            series: series(from: fields["series"]))
    }

    /// An element with no string `label` or no string `value` is skipped.
    static func stats(from value: JSONValue?) -> [Stat] {
        guard case .array(let elements)? = value else { return [] }
        let stats = elements.prefix(maxStats * 4).compactMap { element -> Stat? in
            guard let label = element["label"]?.stringValue, let value = element["value"]?.stringValue else { return nil }
            return Stat(
                label: String(label.prefix(maxLabel)), value: String(value.prefix(maxLabel)),
                detail: element["detail"]?.stringValue.map { String($0.prefix(maxLabel)) },
                colorHex: element["color"]?.stringValue)
        }
        return Array(stats.prefix(maxStats))
    }

    /// An object with a `values` array of numbers. A value that is not a finite number counts as 0, and a negative
    /// value as 0. The `labels` are used only when there is one for each value.
    static func series(from value: JSONValue?) -> Series? {
        guard case .object(let fields)? = value, case .array(let elements)? = fields["values"], !elements.isEmpty
        else { return nil }
        let values = elements.suffix(maxSeriesValues).map { element -> Double in
            guard let number = element.numberValue, number.isFinite else { return 0 }
            return min(max(number, 0), 1e12)
        }
        var labels: [String] = []
        if case .array(let texts)? = fields["labels"], texts.count == elements.count {
            labels = texts.suffix(maxSeriesValues).map { String(($0.stringValue ?? "").prefix(3)) }
        }
        let mark = fields["mark"]?.numberValue.flatMap { $0.isFinite && $0 > 0 && $0 <= 1e12 ? $0 : nil }
        return Series(
            label: String((fields["label"]?.stringValue ?? "").prefix(maxLabel)), values: values, labels: labels,
            mark: mark)
    }

    /// The value at the top of the bar area: the largest value or the mark, with some room above the mark.
    static func seriesTop(_ series: Series) -> Double {
        max(series.values.max() ?? 0, (series.mark ?? 0) * 1.25, .leastNonzeroMagnitude)
    }

    /// A window whose reset time is in the past has a new, empty window behind it.
    static func current(_ window: Window, now: Date) -> Window {
        guard let reset = window.resetsAt, reset <= now else { return window }
        return Window(label: window.label, used: 0, resetsAt: nil, period: window.period)
    }

    /// The part of the window that is over, in `0...1`, or nil with no reset time or no period.
    static func elapsedFraction(_ window: Window, now: Date) -> Double? {
        guard let reset = window.resetsAt, let period = window.period else { return nil }
        return min(max(1 - reset.timeIntervalSince(now) / period, 0), 1)
    }

    // Below this part of the window, one long request can look like a bad pace.
    static let minElapsedForPace = 0.05

    static func pace(_ window: Window, now: Date) -> Pace {
        if window.used >= 100 { return .atLimit }
        guard let reset = window.resetsAt, let period = window.period,
            let elapsed = elapsedFraction(window, now: now), elapsed >= minElapsedForPace
        else { return .unknown }
        guard window.used > elapsed * 100 else { return .onTrack }
        // At a constant rate, `used` grows to 100 after `elapsedSeconds * (100 - used) / used` more seconds.
        let elapsedSeconds = elapsed * period
        let runsOutAt = now.addingTimeInterval(elapsedSeconds * (100 - window.used) / window.used)
        return runsOutAt < reset ? .over(runsOutAt: runsOutAt) : .onTrack
    }

    static func color(_ window: Window, pace: Pace) -> Color {
        if window.used >= 90 { return WidgetTheme.red }
        if case .over = pace { return WidgetTheme.orange }
        return WidgetTheme.green
    }

    /// `<d>d <h>h` from a day, `<h>h <m>m` from an hour, `<m>m` from a minute, else `<1m`.
    static func durationText(_ interval: TimeInterval) -> String {
        guard interval.isFinite, interval >= 60 else { return "<1m" }
        let minutes = Int(min(interval, 400 * 86_400)) / 60
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }

    static func resetText(_ window: Window, now: Date) -> String? {
        window.resetsAt.map { "Resets in \(durationText($0.timeIntervalSince(now)))" }
    }

    static func paceText(_ pace: Pace, now: Date) -> String? {
        switch pace {
        case .unknown: nil
        case .onTrack: "On track"
        case .over(let date): "Runs out in \(durationText(date.timeIntervalSince(now)))"
        case .atLimit: "At the limit"
        }
    }

    /// The age of the value, shown only when it is old enough to be wrong.
    static func ageText(updatedAt: Date, now: Date) -> String? {
        let age = now.timeIntervalSince(updatedAt)
        return age >= 900 ? "\(durationText(age)) ago" : nil
    }

    // A narrower window cuts its label and its number. 4 columns is also the width of the smallest tile.
    static let columnsForEachWindow = 4

    /// A wide tile that is not tall puts the windows side by side, when each window gets `columnsForEachWindow`.
    static func windowsSideBySide(_ size: GridSize, windows: Int) -> Bool {
        // The limits keep the product in the range of `Int` for each count.
        let count = min(max(windows, 1), maxWindows)
        return size.rows <= 6 && size.columns >= max(8, columnsForEachWindow * count)
    }

    /// The facts and the bars need the height of a tall tile. Windows side by side leave them more height.
    static func showsFacts(_ size: GridSize, windows: Int) -> Bool {
        size.rows >= 7 || (size.rows >= 5 && windowsSideBySide(size, windows: windows))
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        UsageTile(config: config, size: context.size, unit: context.metrics.unit, state: context.state)
    }
}

private struct UsageTile: View {
    let config: UsageWidget.Config
    let size: GridSize
    let unit: CGFloat

    @State private var observer: TopicObserver

    init(config: UsageWidget.Config, size: GridSize, unit: CGFloat, state: StateStore) {
        self.config = config
        self.size = size
        self.unit = unit
        _observer = State(initialValue: TopicObserver(store: state, topic: config.topic))
    }

    var body: some View {
        Group {
            if let entry = observer.entry, case .object? = entry.value["providers"] {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    ProviderUsageView(entry: entry, now: timeline.date, unit: unit)
                }
            } else if let entry = observer.entry, let content = UsageWidget.content(from: entry.value) {
                // The reset time and the pace follow the clock.
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    filled(content, updatedAt: entry.updatedAt, now: timeline.date)
                }
            } else {
                PlaceholderText(text: config.placeholder ?? "No usage data", unit: unit)
            }
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func filled(_ content: UsageWidget.Content, updatedAt: Date, now: Date) -> some View {
        let sideBySide = UsageWidget.windowsSideBySide(size, windows: content.windows.count)
        return VStack(alignment: .leading, spacing: 10 * unit) {
            HStack(spacing: 8 * unit) {
                TileCaption(text: content.title, unit: unit)
                Spacer(minLength: 0)
                if let age = UsageWidget.ageText(updatedAt: updatedAt, now: now) {
                    Text(verbatim: age)
                        .font(.system(size: 17 * unit, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary)
                        .lineLimit(1)
                }
            }
            let layout = sideBySide
                ? AnyLayout(HStackLayout(spacing: 20 * unit)) : AnyLayout(VStackLayout(spacing: 10 * unit))
            layout {
                ForEach(Array(content.windows.enumerated()), id: \.offset) { _, window in
                    block(UsageWidget.current(window, now: now), sideBySide: sideBySide, now: now)
                }
            }
            if UsageWidget.showsFacts(size, windows: content.windows.count) {
                if !content.stats.isEmpty { statsRow(content.stats) }
                if let series = content.series { bars(series) }
            }
        }
    }

    private func statsRow(_ stats: [UsageWidget.Stat]) -> some View {
        HStack(alignment: .top, spacing: 12 * unit) {
            ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                VStack(alignment: .leading, spacing: 2 * unit) {
                    Text(verbatim: stat.label.uppercased())
                        .font(.system(size: 15 * unit, weight: .semibold))
                        .tracking(1 * unit)
                        .foregroundStyle(WidgetTheme.secondary)
                    Text(verbatim: stat.value)
                        .font(.system(size: 27 * unit, weight: .semibold).monospacedDigit())
                        .foregroundStyle(WidgetTheme.color(hex: stat.colorHex) ?? WidgetTheme.primary)
                    Text(verbatim: stat.detail ?? " ")
                        .font(.system(size: 16 * unit, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 10 * unit)
        .overlay(alignment: .top) { WidgetTheme.separator.frame(height: max(1, unit)) }
    }

    private func bars(_ series: UsageWidget.Series) -> some View {
        let top = UsageWidget.seriesTop(series)
        return VStack(alignment: .leading, spacing: 6 * unit) {
            if !series.label.isEmpty {
                Text(verbatim: series.label.uppercased())
                    .font(.system(size: 15 * unit, weight: .semibold))
                    .tracking(1 * unit)
                    .foregroundStyle(WidgetTheme.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .bottom, spacing: 8 * unit) {
                ForEach(Array(series.values.enumerated()), id: \.offset) { index, value in
                    VStack(spacing: 4 * unit) {
                        GeometryReader { proxy in
                            let over = series.mark.map { value > $0 } ?? false
                            let isLast = index == series.values.count - 1
                            let color = over ? WidgetTheme.orange : (isLast ? WidgetTheme.green : WidgetTheme.gray)
                            RoundedRectangle(cornerRadius: 5 * unit, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [color, color.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                                .frame(width: min(36 * unit, proxy.size.width), height: max(3 * unit, proxy.size.height * value / top))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                        if !series.labels.isEmpty {
                            Text(verbatim: series.labels[index])
                                .font(.system(size: 14 * unit, weight: .medium))
                                .foregroundStyle(WidgetTheme.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(height: 78 * unit)
            .overlay(alignment: .top) {
                // The line of the mark, at its height above the bar area.
                if let mark = series.mark {
                    GeometryReader { proxy in
                        let area = proxy.size.height - (series.labels.isEmpty ? 0 : 22 * unit)
                        WidgetTheme.secondary
                            .frame(height: max(1, unit))
                            .position(x: proxy.size.width / 2, y: area * (1 - mark / top))
                    }
                }
            }
        }
    }

    private func block(_ window: UsageWidget.Window, sideBySide: Bool, now: Date) -> some View {
        let pace = UsageWidget.pace(window, now: now)
        let color = UsageWidget.color(window, pace: pace)
        let reset = UsageWidget.resetText(window, now: now)
        let forecast = UsageWidget.paceText(pace, now: now)
        return GeometryReader { proxy in
            let stacked = sideBySide && proxy.size.height >= 94 * unit
            let numberSize = min(max(proxy.size.height - (stacked ? 74 : 52) * unit, 26 * unit), 48 * unit)
            VStack(alignment: .leading, spacing: 4 * unit) {
                HStack(alignment: .firstTextBaseline, spacing: 6 * unit) {
                    Text(verbatim: window.label)
                        .font(.system(size: 18 * unit, weight: .semibold))
                        .foregroundStyle(WidgetTheme.secondary)
                    Spacer(minLength: 0)
                    Text(verbatim: "\(Int(window.used.rounded()))%")
                        .font(.system(size: numberSize, weight: .semibold).monospacedDigit())
                        .foregroundStyle(WidgetTheme.primary)
                        .layoutPriority(1)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                bar(window, color: color, now: now)
                Group {
                    if stacked {
                        VStack(alignment: .leading, spacing: 2 * unit) {
                            if let reset { Text(verbatim: reset) }
                            if let forecast { Text(verbatim: forecast).foregroundStyle(color) }
                        }
                    } else {
                        Text(verbatim: [reset, forecast].compactMap { $0 }.joined(separator: " · "))
                    }
                }
                .font(.system(size: 16 * unit, weight: .medium).monospacedDigit())
                .foregroundStyle(WidgetTheme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func bar(_ window: UsageWidget.Window, color: Color, now: Date) -> some View {
        Capsule()
            .fill(WidgetTheme.fill)
            .overlay {
                GeometryReader { proxy in
                    Capsule()
                        .fill(color)
                        .frame(width: window.used > 0 ? max(proxy.size.height, proxy.size.width * window.used / 100) : 0)
                    // The mark shows where the used part would be at a constant rate.
                    if let elapsed = UsageWidget.elapsedFraction(window, now: now) {
                        Capsule()
                            .fill(WidgetTheme.primary)
                            .frame(width: 3 * unit, height: proxy.size.height + 10 * unit)
                            .position(x: proxy.size.width * elapsed, y: proxy.size.height / 2)
                    }
                }
            }
            .frame(height: 8 * unit)
            .padding(.vertical, 5 * unit)
    }
}
