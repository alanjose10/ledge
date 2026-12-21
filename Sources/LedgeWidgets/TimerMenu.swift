import LedgeCore
import SwiftUI

struct TimerMenuRequest {
    let id: String
    let config: TimerConfig
    let duration: TimeInterval
    let run: @MainActor (TimerOp) -> Void
}

extension EnvironmentValues {
    @Entry var timerMenu: Binding<TimerMenuRequest?> = .constant(nil)
}

// Keep the menu in the panel. Edge touch events go only to that window.
struct TimerMenu: View {
    let request: TimerMenuRequest
    let unit: CGFloat
    let rect: CGRect
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            WidgetTheme.timerMenuShade
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)
            VStack(spacing: 12 * unit) {
                header
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8 * unit), count: 2), spacing: 8 * unit) {
                    ForEach(TimerConfig.presetMinutes, id: \.self) { minutes in
                        option(minutes)
                    }
                }
                reset
            }
            .padding(16 * unit)
            .frame(width: rect.width, height: rect.height)
            .tileBackground(unit: unit)
            .foregroundStyle(WidgetTheme.primary)
            .buttonStyle(PressStyle())
            .position(x: rect.midX, y: rect.midY)
        }
    }

    private var header: some View {
        HStack(spacing: 10 * unit) {
            Image(systemName: "timer")
                .foregroundStyle(WidgetTheme.highlight)
                .accessibilityHidden(true)
            Text(verbatim: request.config.label.isEmpty ? TimerConfig.defaultLabel : request.config.label)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 18 * unit, weight: .semibold))
                    .frame(width: 44 * unit, height: 44 * unit)
                    .background(WidgetTheme.fill, in: Circle())
            }
            .accessibilityLabel("Close timer menu")
        }
        .font(.system(size: 24 * unit, weight: .semibold))
    }

    private func option(_ minutes: Int) -> some View {
        let selected = request.duration == TimeInterval(minutes) * 60
        return Button {
            choose(.select(minutes: minutes))
        } label: {
            HStack(spacing: 6 * unit) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16 * unit, weight: .bold))
                }
                Text("\(minutes) min")
                    .font(.system(size: 22 * unit, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(selected ? WidgetTheme.highlight : WidgetTheme.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 56 * unit)
            .background(selected ? WidgetTheme.highlight.opacity(0.17) : WidgetTheme.fill,
                        in: WidgetTheme.innerShape(unit: unit))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: minutes == 1 ? "1 minute" : "\(minutes) minutes"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var reset: some View {
        Button {
            choose(.reset)
        } label: {
            HStack(spacing: 8 * unit) {
                Image(systemName: "arrow.counterclockwise")
                Text("Reset to \(request.config.minutes) min")
            }
            .font(.system(size: 20 * unit, weight: .semibold))
            .foregroundStyle(WidgetTheme.highlight)
            .frame(maxWidth: .infinity)
            .frame(height: 56 * unit)
            .background(WidgetTheme.highlight.opacity(0.10), in: WidgetTheme.innerShape(unit: unit))
            .contentShape(Rectangle())
        }
    }

    private func choose(_ op: TimerOp) {
        dismiss()
        request.run(op)
    }
}
