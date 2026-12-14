import LedgeCore
import SwiftUI

/// The pill that shows after a page change: the page dots or the count, and the page name.
/// It takes no touch and no focus. All sizes are multiples of `unit`.
struct PageIndicatorView: View {
    let content: PageIndicatorContent
    let unit: CGFloat

    var body: some View {
        HStack(spacing: 12 * unit) {
            switch content.marks {
            case .dots(let count, let current):
                HStack(spacing: 8 * unit) {
                    ForEach(0..<count, id: \.self) { index in
                        Circle()
                            .fill(index == current ? WidgetTheme.primary : WidgetTheme.tertiary)
                            .frame(width: 10 * unit, height: 10 * unit)
                    }
                }
            case .count(let text):
                Text(verbatim: text)
                    .font(.system(size: 18 * unit, weight: .semibold).monospacedDigit())
                    .foregroundStyle(WidgetTheme.secondary)
            }
            Text(verbatim: content.name)
                .font(.system(size: 18 * unit, weight: .semibold))
                .foregroundStyle(WidgetTheme.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 20 * unit)
        .padding(.vertical, 12 * unit)
        .background(Capsule().fill(WidgetTheme.tileColor))
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: max(1, unit)))
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
