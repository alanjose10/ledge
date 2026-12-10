import EdgeCore
import SwiftUI

public enum StatusListWidget: BuiltInWidget {
    public static let type = "core.status-list"
    public static let displayName = "Status list"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 3, rows: 2))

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
        case .ok: .green
        case .warn: .yellow
        case .error: .red
        case .running: .accentColor
        case .idle: .gray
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
        Group {
            if let items = StatusListWidget.items(from: observer.entry?.value) {
                GeometryReader { proxy in
                    rows(items, capacity: Int(proxy.size.height / rowHeight))
                }
            } else if let placeholder = config.placeholder {
                PlaceholderText(text: placeholder, unit: unit)
            }
        }
        .padding(16 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func rows(_ items: [StatusListWidget.Item], capacity: Int) -> some View {
        let visible = StatusListWidget.visibleRows(itemCount: items.count, capacity: capacity)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<visible.shown, id: \.self) { index in
                row(items[index])
            }
            if visible.more > 0 {
                Text("+\(visible.more) more")
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(height: rowHeight)
            }
        }
        .font(.system(size: 24 * unit))
        .lineLimit(1)
    }

    private func row(_ item: StatusListWidget.Item) -> some View {
        HStack(spacing: 12 * unit) {
            Circle()
                .fill(StatusListWidget.color(item.state))
                .frame(width: 14 * unit, height: 14 * unit)
            Text(item.label)
                .foregroundStyle(.white)
            Spacer(minLength: 8 * unit)
            if let detail = item.detail {
                Text(detail)
                    .foregroundStyle(.white.opacity(0.5))
                    .layoutPriority(-1)
            }
        }
        .frame(height: rowHeight)
    }
}
