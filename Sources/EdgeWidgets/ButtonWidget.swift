import AppKit
import EdgeCore
import SwiftUI

public enum ButtonWidget: BuiltInWidget {
    public static let type = "core.button"
    public static let displayName = "Button"
    public static let sizeRule = SizeRule.fixed([
        GridSize(columns: 1, rows: 1), GridSize(columns: 2, rows: 1), GridSize(columns: 2, rows: 2),
    ])

    public struct Config: Decodable, Sendable, Equatable {
        public var icon: String?
        public var label: String?
        public var color: String?
        public var action: Action
        public var stateTopic: Topic?

        public init(
            icon: String? = nil, label: String? = nil, color: String? = nil, action: Action, stateTopic: Topic? = nil
        ) {
            self.icon = icon
            self.label = label
            self.color = color
            self.action = action
            self.stateTopic = stateTopic
        }

        private enum Key: String, CodingKey { case icon, label, color, action, stateTopic }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            label = try c.decodeIfPresent(String.self, forKey: .label)
            color = try c.decodeIfPresent(String.self, forKey: .color)
            action = try c.decode(Action.self, forKey: .action)
            stateTopic = try c.decodeIfPresent(Topic.self, forKey: .stateTopic)
        }
    }

    /// What the tile shows: the config values, with the live state on top.
    struct Appearance: Equatable {
        var icon: String?
        var label: String?
        var colorHex: String?
        var badge: String?
    }

    static let missingSymbol = "questionmark.square.dashed"

    static func symbolName(_ icon: String?) -> String? {
        guard let icon, NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil else { return nil }
        return icon
    }

    /// Each string field `icon`, `label`, `color` and `badge` of an object state replaces the config value.
    /// An empty state field and an empty config label count as absent.
    static func appearance(config: Config, state: JSONValue?) -> Appearance {
        var result = Appearance(icon: config.icon, label: nonEmpty(config.label), colorHex: config.color, badge: nil)
        guard case .object(let fields)? = state else { return result }
        func text(_ key: String) -> String? {
            if case .string(let value)? = fields[key] { return nonEmpty(value) }
            return nil
        }
        result.icon = text("icon") ?? result.icon
        result.label = text("label") ?? result.label
        result.colorHex = text("color") ?? result.colorHex
        if case .number(let number)? = fields["badge"] {
            result.badge = badgeText(number)
        } else {
            result.badge = text("badge")
        }
        return result
    }

    /// A whole number gives integer text; any other number gives at most one decimal.
    static func badgeText(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        // Above this size `Int` can overflow, and the decimal is not visible on a badge.
        if rounded == rounded.rounded(), abs(rounded) < 1e15 {
            return String(Int(rounded))
        }
        return String(format: "%.1f", rounded)
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        ButtonTile(
            config: config, size: context.size, unit: context.metrics.unit,
            actions: context.actions, state: context.state)
    }
}

private struct ButtonTile: View {
    let config: ButtonWidget.Config
    let size: GridSize
    let unit: CGFloat
    let actions: any ActionDispatching

    @State private var observer: TopicObserver?
    @State private var running = false
    @State private var failed = false

    init(config: ButtonWidget.Config, size: GridSize, unit: CGFloat, actions: any ActionDispatching, state: StateStore) {
        self.config = config
        self.size = size
        self.unit = unit
        self.actions = actions
        _observer = State(initialValue: config.stateTopic.map { TopicObserver(store: state, topic: $0) })
    }

    private var appearance: ButtonWidget.Appearance {
        ButtonWidget.appearance(config: config, state: observer?.entry?.value)
    }

    private var iconName: String? {
        if let icon = appearance.icon { return ButtonWidget.symbolName(icon) ?? ButtonWidget.missingSymbol }
        return nil
    }

    private var labelText: String? {
        let look = appearance
        if let label = look.label { return label }
        return look.icon == nil ? config.action.kind : nil
    }

    private var tileColor: Color {
        if failed { return .red }
        return WidgetTheme.color(hex: appearance.colorHex) ?? WidgetTheme.tileColor
    }

    private var scale: CGFloat { size.rows > 1 ? 1.5 : 1 }

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 8 * unit) {
                if let iconName {
                    Image(systemName: iconName)
                        .font(.system(size: 56 * unit * scale))
                }
                if let labelText {
                    Text(labelText)
                        .font(.system(size: 28 * unit * scale, weight: .medium))
                        .lineLimit(2)
                        .minimumScaleFactor(0.4)
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.white)
            .padding(12 * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle(base: tileColor, unit: unit))
        .overlay(alignment: .topTrailing) {
            if let badge = appearance.badge {
                Text(badge)
                    .font(.system(size: 20 * unit, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8 * unit)
                    .padding(.vertical, 2 * unit)
                    .background(.red, in: Capsule())
                    .padding(8 * unit)
                    .allowsHitTesting(false)
            }
        }
        .task {
            await observer?.run()
        }
    }

    private func tap() {
        guard !running else { return }
        running = true
        Task { @MainActor in
            let result = await actions.run(config.action)
            running = false
            if case .failure = result {
                failed = true
                try? await Task.sleep(for: .milliseconds(600))
                failed = false
            }
        }
    }
}

private struct TileStyle: ButtonStyle {
    let base: Color
    let unit: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(base, in: RoundedRectangle(cornerRadius: 16 * unit))
            .overlay {
                RoundedRectangle(cornerRadius: 16 * unit)
                    .fill(.white.opacity(configuration.isPressed ? 0.25 : 0))
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}
