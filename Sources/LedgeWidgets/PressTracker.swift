import LedgeCore
import SwiftUI

/// Tracks the press on a tile: a tap, a hold of `TouchTuning.holdSeconds`, and a cancel. A press that reached the hold
/// time, or that ends outside the tile, runs no tap (`ButtonWidget.outcome`).
// A plain `Button` cannot skip its action after a long press, so a tile tracks the press itself.
struct PressTracker<Content: View>: View {
    let onTap: @MainActor () -> Void
    /// Runs in the hold task when the press reaches the hold time. The end of the press cancels that task.
    let onHold: @MainActor () async -> Void
    /// Runs when the press ends or is cancelled, and when the tile goes away.
    let onCancel: @MainActor () -> Void
    let content: (_ isPressed: Bool) -> Content

    // The gesture resets this by itself when it ends or is cancelled, which `onEnded` does not report.
    @GestureState private var isDown = false
    @State private var holdTask: Task<Void, Never>?
    @State private var heldPastHoldTime = false
    @State private var tileSize: CGSize = .zero

    init(
        onTap: @escaping @MainActor () -> Void, onHold: @escaping @MainActor () async -> Void,
        onCancel: @escaping @MainActor () -> Void = {}, @ViewBuilder content: @escaping (_ isPressed: Bool) -> Content
    ) {
        self.onTap = onTap
        self.onHold = onHold
        self.onCancel = onCancel
        self.content = content
    }

    var body: some View {
        content(isDown)
            .onGeometryChange(for: CGSize.self, of: \.size) { tileSize = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, down, _ in down = true }
                    .onEnded { pressEnded(at: $0.location) })
            .onChange(of: isDown) { _, down in
                if down { pressBegan() } else { cancelHold() }
            }
            .onDisappear { cancelHold() }
    }

    private func pressBegan() {
        let start = ContinuousClock.now
        heldPastHoldTime = false
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            try? await Task.sleep(until: start + .seconds(TouchTuning.holdSeconds))
            guard !Task.isCancelled,
                ButtonWidget.holdReached(pressSeconds: Self.seconds(ContinuousClock.now - start))
            else { return }
            heldPastHoldTime = true
            await onHold()
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        onCancel()
    }

    private func pressEnded(at location: CGPoint) {
        cancelHold()
        let outcome = ButtonWidget.outcome(
            heldPastHoldTime: heldPastHoldTime, endedInside: CGRect(origin: .zero, size: tileSize).contains(location))
        // A press that `onChange` never saw (start and end in one update) must not leave a stale value for the next tap.
        heldPastHoldTime = false
        if outcome == .tap { onTap() }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

/// The pressed and pulse look of a tile.
struct TileLook: ViewModifier {
    let base: Color
    let unit: CGFloat
    let isPressed: Bool
    var isPulsing = false

    func body(content: Content) -> some View {
        content
            .background { TileSurface(color: base, unit: unit) }
            .overlay {
                WidgetTheme.tileShape(unit: unit)
                    .fill(.white.opacity(isPressed ? 0.18 : 0))
            }
            .scaleEffect(isPulsing ? 1.04 : isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .animation(.easeOut(duration: 0.1), value: isPulsing)
    }
}
