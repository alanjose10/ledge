import AppKit
import QuartzCore

/// Calls `onFrame` at each display frame while it runs. The time is on the clock of the touch samples.
@MainActor protocol FrameTicking: AnyObject {
    var onFrame: ((TimeInterval) -> Void)? { get set }
    func start(on screen: NSScreen)
    func stop()
}

/// A display link of the screen of the Edge, so that the momentum steps match its refresh rate.
@MainActor final class DisplayLinkTicker: NSObject, FrameTicking {
    var onFrame: ((TimeInterval) -> Void)?
    private var link: CADisplayLink?
    private var screenNumber: NSNumber?

    func start(on screen: NSScreen) {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        if link != nil, number == screenNumber { return }
        stop()
        // The link keeps a strong reference to its target up to `invalidate()` in `stop()`.
        let link = screen.displayLink(target: self, selector: #selector(frame(_:)))
        // The common modes, so that the frames continue during a menu or a resize tracking loop.
        link.add(to: .main, forMode: .common)
        self.link = link
        screenNumber = number
    }

    func stop() {
        link?.invalidate()
        link = nil
        screenNumber = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        // The touch samples use the system uptime, so the momentum curve and the frames share one clock.
        onFrame?(ProcessInfo.processInfo.systemUptime)
    }
}
