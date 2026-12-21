import LedgeCore
import SwiftUI

public enum WorldClockWidget: BuiltInWidget {
    public static let type = "core.world-clock"
    public static let displayName = "World clock"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 3))
    public typealias Config = WorldClockConfig

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        TimelineView(.everyMinute) { clock in
            WorldClockTile(
                rows: config.rows(at: clock.date), wide: context.size.columns >= 6, unit: context.metrics.unit)
        }
    }
}

private struct WorldClockTile: View {
    let rows: [WorldClockConfig.Row]
    let wide: Bool
    let unit: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height / CGFloat(rows.count)
            let width = proxy.size.width
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    row(rows[index], height: height, width: width)
                        .frame(height: height)
                        .overlay(alignment: .top) {
                            if index > 0 {
                                WidgetTheme.separator.frame(height: unit)
                            }
                        }
                }
            }
        }
        .padding(.horizontal, (wide ? WidgetTheme.padding : 16) * unit)
        .padding(.vertical, 10 * unit)
        .tileBackground(unit: unit)
    }

    private func row(_ row: WorldClockConfig.Row, height: CGFloat, width: CGFloat) -> some View {
        let compact = height < 46 * unit
        let timeSize = min(height * 0.62, width * 0.145, 76 * unit)
        let labelSize = compact ? 17 * unit : min(height * 0.38, width * 0.09, 28 * unit)
        let dateSize = compact ? 14 * unit : min(height * 0.27, 18 * unit)
        let layout = compact
            ? AnyLayout(HStackLayout(spacing: 8 * unit))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 2 * unit))
        return HStack(spacing: (compact ? 8 : 12) * unit) {
            layout {
                HStack(spacing: (compact ? 5 : 10) * unit) {
                    Text(verbatim: row.label)
                        .font(.system(size: labelSize, weight: .semibold))
                        .foregroundStyle(WidgetTheme.primary)
                        .minimumScaleFactor(0.8)
                    period(row.period, size: dateSize, showsName: wide && !compact)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: wide ? "\(row.date)  ·  \(row.offset)" : row.date)
                    .font(.system(size: dateSize, weight: .medium).monospacedDigit())
                    .foregroundStyle(WidgetTheme.secondary)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
            }
            Text(verbatim: row.time)
                .font(.system(size: timeSize, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(WidgetTheme.primary)
                .fixedSize()
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.label))
        .accessibilityValue(Text(verbatim: "\(row.time), \(row.period.rawValue), \(row.date), \(row.offset)"))
    }

    private func period(_ period: WorldClockConfig.Period, size: CGFloat, showsName: Bool) -> some View {
        let (symbol, color) = switch period {
        case .morning: ("sunrise.fill", WidgetTheme.yellow)
        case .afternoon: ("sun.max.fill", WidgetTheme.yellow)
        case .evening: ("sunset.fill", WidgetTheme.orange)
        case .night: ("moon.stars.fill", WidgetTheme.highlight)
        }
        return HStack(spacing: 5 * unit) {
            Image(systemName: symbol)
            if showsName { Text(verbatim: period.rawValue) }
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(color)
        .fixedSize()
    }
}
