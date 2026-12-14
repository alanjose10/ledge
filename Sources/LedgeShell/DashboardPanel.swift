import AppKit
import SwiftUI

/// The full-screen panel on the touch display (§6.1). It takes the focus from the active app only in typing mode.
final class DashboardPanel: NSPanel, TypingWindow {
    /// Locked: the panel is on each Space of the Edge.
    static let allSpaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    /// Unlocked ("Unlock Edge"): the panel is on one Space of the Edge only.
    /// No `.stationary`: a stationary window stays above the Mission Control view and covers it on the Edge.
    /// `.transient` (the default above the normal level) hides the panel in Mission Control.
    static let oneSpace: NSWindow.CollectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

    init(content: some View) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        contentView = FirstMouseHostingView(rootView: content)
        collectionBehavior = Self.allSpaces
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

    /// True only in typing mode of a web tile with `keyboard: true`. See `TypingWindowHost`.
    var allowsTyping = false

    override var canBecomeKey: Bool { allowsTyping }
    override var canBecomeMain: Bool { false }

    /// Returns false for an event that the window must drop. See `PointerPagerHost`.
    var pointerFilter: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if let pointerFilter, !pointerFilter(event) { return }
        super.sendEvent(event)
    }

    var joinsAllSpaces: Bool { collectionBehavior.contains(.canJoinAllSpaces) }

    /// True while the panel shows on its screen. On one Space only, it is false while the Edge shows another Space.
    var isShownOnScreen: Bool { occlusionState.contains(.visible) }

    func setJoinsAllSpaces(_ all: Bool) {
        guard all != joinsAllSpaces else { return }
        collectionBehavior = all ? Self.allSpaces : Self.oneSpace
        guard isVisible else { return }
        if !all {
            // A window that orders in without `.canJoinAllSpaces` goes on the current Space of its display.
            orderOut(nil)
        }
        orderFrontRegardless()
    }

    func attach(to screen: NSScreen) {
        setFrame(screen.frame, display: true)
        // On one Space, an order front at a display change could switch the Edge back to the panel Space.
        if joinsAllSpaces || !isVisible {
            orderFrontRegardless()
        }
    }

    func detach() {
        orderOut(nil)
    }
}

/// A tap on an inactive window acts at once, instead of only activating the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
