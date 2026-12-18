import LedgeCore
import SwiftUI

public enum TextWidget: BuiltInWidget {
    public static let type = "core.text"
    public static let displayName = "Text"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 2, rows: 2))

    public typealias Config = TopicWidgetConfig

    public struct Content: Equatable {
        public var title: String?
        public var text: String
        public var colorHex: String?

        public init(title: String? = nil, text: String, colorHex: String? = nil) {
            self.title = title
            self.text = text
            self.colorHex = colorHex
        }
    }

    /// A string gives the text alone; an object with a string `text` also gives `title` and `color`.
    static func content(from value: JSONValue?) -> Content? {
        switch value {
        case .string(let text)?:
            return Content(text: text)
        case .object(let fields)?:
            guard case .string(let text)? = fields["text"] else { return nil }
            return Content(title: fields["title"]?.stringValue, text: text, colorHex: fields["color"]?.stringValue)
        default:
            return nil
        }
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        TextTile(config: config, unit: context.metrics.unit, state: context.state)
    }
}

private struct TextTile: View {
    let config: TextWidget.Config
    let unit: CGFloat

    @State private var observer: TopicObserver

    init(config: TextWidget.Config, unit: CGFloat, state: StateStore) {
        self.config = config
        self.unit = unit
        _observer = State(initialValue: TopicObserver(store: state, topic: config.topic))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * unit) {
            if let content = TextWidget.content(from: observer.entry?.value) {
                let ink = WidgetTheme.color(hex: content.colorHex)
                if let title = content.title {
                    HStack(spacing: 9 * unit) {
                        Capsule()
                            .fill(ink ?? WidgetTheme.highlight)
                            .frame(width: 5 * unit, height: 18 * unit)
                        TileCaption(text: title, unit: unit)
                    }
                }
                Text(verbatim: content.text)
                    .font(.system(size: 42 * unit, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(ink ?? WidgetTheme.primary)
                    .lineLimit(3)
                    .minimumScaleFactor(0.3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if let placeholder = config.placeholder {
                PlaceholderText(text: placeholder, unit: unit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }
}
