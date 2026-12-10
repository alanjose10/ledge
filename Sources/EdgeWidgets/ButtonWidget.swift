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

        public init(icon: String? = nil, label: String? = nil, color: String? = nil, action: Action) {
            self.icon = icon
            self.label = label
            self.color = color
            self.action = action
        }

        // `stateTopic` is not declared in milestone 1, so the decoder ignores it.
        private enum Key: String, CodingKey { case icon, label, color, action }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            label = try c.decodeIfPresent(String.self, forKey: .label)
            color = try c.decodeIfPresent(String.self, forKey: .color)
            action = try c.decode(Action.self, forKey: .action)
        }
    }

    static let missingSymbol = "questionmark.square.dashed"
    static let defaultTileColor = Color(white: 0.12)

    static func symbolName(_ icon: String?) -> String? {
        guard let icon, NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil else { return nil }
        return icon
    }

    /// Reads `#RRGGBB`. Any other text gives the default tile color.
    static func tileColor(_ text: String?) -> Color {
        guard let text, text.count == 7, text.hasPrefix("#"),
              let value = UInt32(text.dropFirst(), radix: 16)
        else { return defaultTileColor }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        ButtonTile(config: config, size: context.size, unit: context.metrics.unit, actions: context.actions)
    }
}

private struct ButtonTile: View {
    let config: ButtonWidget.Config
    let size: GridSize
    let unit: CGFloat
    let actions: any ActionDispatching

    @State private var running = false
    @State private var failed = false

    private var iconName: String? {
        if let icon = config.icon { return ButtonWidget.symbolName(icon) ?? ButtonWidget.missingSymbol }
        return nil
    }

    private var labelText: String? {
        if let label = config.label { return label }
        return config.icon == nil ? config.action.kind : nil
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
        .buttonStyle(TileStyle(base: failed ? .red : ButtonWidget.tileColor(config.color), unit: unit))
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
