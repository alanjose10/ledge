import AppKit
import SwiftUI

/// The full-screen panel on the touch display (§6.1). It never takes the focus from the active app.
final class DashboardPanel: NSPanel {
    init(content: some View) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        contentView = FirstMouseHostingView(rootView: content)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        backgroundColor = .black
        hasShadow = false
        isMovable = false
        // Set the level last: other properties, for example `isFloatingPanel`, change it again.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DashboardPanel does not support NSCoder.")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func attach(to screen: NSScreen) {
        setFrame(screen.frame, display: true)
        orderFrontRegardless()
    }

    func detach() {
        orderOut(nil)
    }
}

/// A tap on an inactive window acts at once, instead of only activating the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
