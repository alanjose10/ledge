import SwiftUI

public enum WidgetTheme {
    public static let tileColor = Color(white: 0.12)

    /// Reads `#RRGGBB` or `RRGGBB` in any case. Any other text gives nil.
    public static func color(hex: String?) -> Color? {
        guard var text = hex else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        // `UInt32(_:radix:)` also takes a sign, so check each digit first.
        guard text.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}

extension View {
    /// The shared tile background: the tile color, or the given color, in a rounded rectangle.
    func tileBackground(_ color: Color = WidgetTheme.tileColor, unit: CGFloat) -> some View {
        background(color, in: RoundedRectangle(cornerRadius: 16 * unit))
    }
}

/// The dimmed text that a topic widget shows while its topic has no usable value.
struct PlaceholderText: View {
    let text: String
    let unit: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: 26 * unit))
            .foregroundStyle(.white.opacity(0.4))
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .multilineTextAlignment(.center)
    }
}
