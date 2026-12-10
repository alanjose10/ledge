import AppKit
import SwiftUI

/// A titled panel at the normal window level that shows the dashboard at half size, for work without the touch display.
/// It never activates the app and never becomes key, so a tap in it acts as a tap in the dashboard panel does.
final class SimulatorWindow: NSPanel {
    init(content: some View) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 360),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        title = "Edge Simulator"
        isReleasedWhenClosed = false
        contentView = FirstMouseHostingView(rootView: content)
        contentAspectRatio = NSSize(width: 32, height: 9)
        // A panel hides by default when its app is not active, and this app is almost never active.
        hidesOnDeactivate = false
        isFloatingPanel = false
        // Set the level last: other properties, for example `isFloatingPanel`, change it again.
        level = .normal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SimulatorWindow does not support NSCoder.")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
