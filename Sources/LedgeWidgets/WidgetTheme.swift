import SwiftUI

/// The look that all tiles share: the dark palette of iOS, continuous corners and one type scale.
/// All sizes are multiples of the grid unit.
public enum WidgetTheme {
    public static let tileColor = Color(red: 0.11, green: 0.11, blue: 0.118)

    static let cornerRadius: CGFloat = 28
    /// For a shape inside a tile, such as a row tint or the artwork.
    static let innerRadius: CGFloat = 14
    static let padding: CGFloat = 20

    static let primary = Color.white
    static let secondary = Color(red: 0.92, green: 0.92, blue: 0.96).opacity(0.6)
    static let tertiary = Color(red: 0.92, green: 0.92, blue: 0.96).opacity(0.3)
    static let fill = Color(red: 0.47, green: 0.47, blue: 0.5).opacity(0.36)
    static let separator = Color(red: 0.33, green: 0.33, blue: 0.35).opacity(0.65)
    /// The empty part of a slider pill, as in Control Center. It is lighter than `fill`, so the pill shows on black.
    static let sliderTrack = Color(red: 0.47, green: 0.47, blue: 0.5).opacity(0.5)

    static let volumeAccent = Color(red: 0.016, green: 0.68, blue: 0.875)
    static let claudeUsage = Color(red: 255.0 / 255, green: 178.0 / 255, blue: 88.0 / 255)
    static let codexUsage = Color(red: 104.0 / 255, green: 214.0 / 255, blue: 250.0 / 255)
    static let brightnessAccent = Color(red: 0.94, green: 0.655, blue: 0.07)
    static let sliderBase = Color(red: 0.988, green: 0.988, blue: 0.98)
    static let volumeFill = Color(red: 0.835, green: 0.957, blue: 1)
    static let brightnessFill = Color(red: 1, green: 0.94, blue: 0.79)

    // Fixed colors, so the accent color of the system does not change the dashboard.
    static let blue = Color(red: 0.04, green: 0.52, blue: 1)
    static let green = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let orange = Color(red: 1, green: 0.62, blue: 0.04)
    static let red = Color(red: 1, green: 0.27, blue: 0.23)
    static let yellow = Color(red: 1, green: 0.84, blue: 0.04)
    /// The bar of an event in progress. A fixed color, as the system accent color must not change the dashboard.
    public static let highlight = Color(red: 0.39, green: 0.82, blue: 1)
    static let gray = Color(red: 0.56, green: 0.56, blue: 0.58)
    /// The pulse of a finished timer. A fixed color, because the timer config has no color field.
    static let timerFinished = orange
    static let timerMenuShade = Color.black.opacity(0.46)

    static func tileShape(unit: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius * unit, style: .continuous)
    }

    static func innerShape(unit: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: innerRadius * unit, style: .continuous)
    }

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

/// The surface of a tile: the color, a soft light from the top, and a hairline edge.
struct TileSurface: View {
    var color: Color = WidgetTheme.tileColor
    let unit: CGFloat

    var body: some View {
        let shape = WidgetTheme.tileShape(unit: unit)
        shape
            .fill(color)
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(0.07), .white.opacity(0), .black.opacity(0.1)],
                        startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                shape.strokeBorder(.white.opacity(0.08), lineWidth: max(1, unit))
            }
    }
}

extension View {
    /// The shared tile background: the tile color, or the given color, in the tile shape.
    func tileBackground(_ color: Color = WidgetTheme.tileColor, unit: CGFloat) -> some View {
        background { TileSurface(color: color, unit: unit) }
    }
}

/// The small title at the top of a tile.
struct TileCaption: View {
    let text: String
    let unit: CGFloat
    var color: Color = WidgetTheme.secondary

    var body: some View {
        Text(verbatim: text.uppercased())
            .font(.system(size: 19 * unit, weight: .semibold))
            .tracking(1.2 * unit)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// The feedback of a control inside a tile: it dims and shrinks while pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The dimmed text that a topic widget shows while its topic has no usable value.
struct PlaceholderText: View {
    let text: String
    let unit: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: 24 * unit, weight: .medium))
            .foregroundStyle(WidgetTheme.tertiary)
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .multilineTextAlignment(.center)
    }
}
