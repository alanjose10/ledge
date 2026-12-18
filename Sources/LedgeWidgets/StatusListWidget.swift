import LedgeCore
import SwiftUI

public enum StatusListWidget: BuiltInWidget {
    public static let type = "core.status-list"
    public static let displayName = "Status list"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 6, rows: 4))

    public typealias Config = TopicWidgetConfig

    public enum ItemState: String, Sendable {
        case ok, warn, error, running, idle
    }

    public struct Item: Equatable {
        public var label: String
        public var state: ItemState
        public var detail: String?

        public init(label: String, state: ItemState = .idle, detail: String? = nil) {
            self.label = label
            self.state = state
            self.detail = detail
        }
    }

    /// An object with an `items` array. An element with no string `label` is skipped;
    /// an absent or unknown `state` is `.idle`.
    static func items(from value: JSONValue?) -> [Item]? {
        guard case .object(let fields)? = value, case .array(let elements)? = fields["items"] else { return nil }
        return elements.compactMap { element in
            guard let label = element["label"]?.stringValue else { return nil }
            let state = element["state"]?.stringValue.flatMap(ItemState.init(rawValue:)) ?? .idle
            return Item(label: label, state: state, detail: element["detail"]?.stringValue)
        }
    }

    /// When the items do not all fit, the last visible row is the `+N more` row.
    static func visibleRows(itemCount: Int, capacity: Int) -> (shown: Int, more: Int) {
        guard capacity > 0 else { return (0, 0) }
        if itemCount <= capacity { return (itemCount, 0) }
        let shown = capacity - 1
        return (shown, itemCount - shown)
    }

    static func color(_ state: ItemState) -> Color {
        switch state {
        case .ok: WidgetTheme.green
        case .warn: WidgetTheme.yellow
        case .error: WidgetTheme.red
        case .running: WidgetTheme.blue
        case .idle: WidgetTheme.gray
        }
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        StatusListTile(config: config, unit: context.metrics.unit, state: context.state)
    }
}

private struct StatusListTile: View {
    let config: StatusListWidget.Config
    let unit: CGFloat

    @State private var observer: TopicObserver

    init(config: StatusListWidget.Config, unit: CGFloat, state: StateStore) {
        self.config = config
        self.unit = unit
        _observer = State(initialValue: TopicObserver(store: state, topic: config.topic))
    }

    private var rowHeight: CGFloat { 40 * unit }

    var body: some View {
        // The task needs a view before the first topic value arrives.
        ZStack {
            if let items = StatusListWidget.items(from: observer.entry?.value) {
                GeometryReader { proxy in
                    rows(items, height: proxy.size.height)
                }
            } else if let placeholder = config.placeholder {
                PlaceholderText(text: placeholder, unit: unit)
            }
        }
        .padding(.horizontal, WidgetTheme.padding * unit)
        .padding(.vertical, 16 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func rows(_ items: [StatusListWidget.Item], height: CGFloat) -> some View {
        let capacity = Int(height / rowHeight)
        let stride = min(70 * unit, height / CGFloat(max(1, min(items.count, capacity))))
        let visible = StatusListWidget.visibleRows(itemCount: items.count, capacity: capacity)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.prefix(visible.shown).enumerated()), id: \.offset) { index, item in
                row(item)
                    .frame(height: stride)
                    .overlay(alignment: .top) {
                        if index > 0 {
                            WidgetTheme.separator
                                .frame(height: max(1, unit))
                                .padding(.leading, 46 * unit)
                        }
                    }
            }
            if visible.more > 0 {
                Text("+\(visible.more) more")
                    .foregroundStyle(WidgetTheme.secondary)
                    .frame(height: stride)
            }
        }
        .font(.system(size: 24 * unit))
        .lineLimit(1)
    }

    private func row(_ item: StatusListWidget.Item) -> some View {
        let color = StatusListWidget.color(item.state)
        let symbol = switch item.state {
        case .ok: "checkmark"
        case .warn: "exclamationmark"
        case .error: "xmark"
        case .running: "arrow.triangle.2.circlepath"
        case .idle: "minus"
        }
        return HStack(spacing: 14 * unit) {
            Image(systemName: symbol)
                .font(.system(size: 16 * unit, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 32 * unit, height: 32 * unit)
                .background(color.opacity(0.14), in: Circle())
                .accessibilityLabel(Text(verbatim: item.state.rawValue))
            Text(verbatim: item.label)
                .font(.system(size: 23 * unit, weight: .semibold))
                .foregroundStyle(WidgetTheme.primary)
            Spacer(minLength: 8 * unit)
            if let detail = item.detail {
                Text(verbatim: detail)
                    .font(.system(size: 20 * unit, weight: .medium).monospacedDigit())
                    .foregroundStyle(WidgetTheme.secondary)
                    .layoutPriority(-1)
            }
        }
    }
}
