import EdgeCore
import SwiftUI

public enum TextWidget: BuiltInWidget {
    public static let type = "core.text"
    public static let displayName = "Text"
    public static let sizeRule = SizeRule.any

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
        VStack(spacing: 8 * unit) {
            if let content = TextWidget.content(from: observer.entry?.value) {
                if let title = content.title {
                    Text(title)
                        .font(.system(size: 22 * unit, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                Text(content.text)
                    .font(.system(size: 48 * unit, weight: .semibold))
                    .foregroundStyle(WidgetTheme.color(hex: content.colorHex) ?? .white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.3)
                    .multilineTextAlignment(.center)
                    .frame(maxHeight: .infinity)
            } else if let placeholder = config.placeholder {
                PlaceholderText(text: placeholder, unit: unit)
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(16 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }
}
