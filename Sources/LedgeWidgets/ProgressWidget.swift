import LedgeCore
import SwiftUI

public enum ProgressWidget: BuiltInWidget {
    public static let type = "core.progress"
    public static let displayName = "Progress"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 2))

    public typealias Config = TopicWidgetConfig

    public enum State: String, Sendable {
        case running, ok, failed
    }

    public struct Content: Equatable {
        public var label: String?
        /// In `0...1`.
        public var fraction: Double
        public var state: State

        public init(label: String? = nil, fraction: Double, state: State = .running) {
            self.label = label
            self.fraction = fraction
            self.state = state
        }
    }

    /// An object with a number `value`. An absent or unknown `state` is `.running`.
    static func content(from value: JSONValue?) -> Content? {
        guard case .object(let fields)? = value, let number = fields["value"]?.numberValue else { return nil }
        let state = fields["state"]?.stringValue.flatMap(State.init(rawValue:)) ?? .running
        return Content(label: fields["label"]?.stringValue, fraction: min(max(number, 0), 1), state: state)
    }

    static func color(_ state: State) -> Color {
        switch state {
        case .running: WidgetTheme.blue
        case .ok: WidgetTheme.green
        case .failed: WidgetTheme.red
        }
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        ProgressTile(config: config, unit: context.metrics.unit, state: context.state)
    }
}

private struct ProgressTile: View {
    let config: ProgressWidget.Config
    let unit: CGFloat

    @State private var observer: TopicObserver

    init(config: ProgressWidget.Config, unit: CGFloat, state: StateStore) {
        self.config = config
        self.unit = unit
        _observer = State(initialValue: TopicObserver(store: state, topic: config.topic))
    }

    var body: some View {
        Group {
            if let content = ProgressWidget.content(from: observer.entry?.value) {
                VStack(alignment: .leading, spacing: 14 * unit) {
                    HStack(alignment: .firstTextBaseline, spacing: 8 * unit) {
                        Text(content.label ?? "")
                            .lineLimit(1)
                            .foregroundStyle(WidgetTheme.primary)
                        Spacer(minLength: 0)
                        Text("\(Int((content.fraction * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.secondary)
                    }
                    .font(.system(size: 26 * unit, weight: .medium))
                    .minimumScaleFactor(0.5)
                    bar(content)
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

    private func bar(_ content: ProgressWidget.Content) -> some View {
        Capsule()
            .fill(WidgetTheme.fill)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(ProgressWidget.color(content.state))
                        .frame(width: proxy.size.width * content.fraction)
                }
            }
            .frame(height: 10 * unit)
    }
}
