import AppKit
import SwiftUI

/// A normal window that shows the dashboard at half size, for work without the touch display.
final class SimulatorWindow: NSWindow {
    init(content: some View) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 360),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false)
        title = "Edge Simulator"
        isReleasedWhenClosed = false
        contentView = FirstMouseHostingView(rootView: content)
        contentAspectRatio = NSSize(width: 32, height: 9)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SimulatorWindow does not support NSCoder.")
    }
}
