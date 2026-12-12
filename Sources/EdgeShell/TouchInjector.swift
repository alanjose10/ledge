import AppKit
import EdgeCore
import EdgeServices
import IOKit.pwr_mgt

/// Turns touch samples from the Edge into mouse events, scroll events and page changes for the panel (§5.4).
@MainActor final class TouchInjector {
    static let edgeName = "XENEON EDGE"

    private let service: any TouchService
    private let panel: DashboardPanel
    private let pages: any PageSwitching
    private let conditions: SessionConditionsMonitor

    private var gate = TouchGate()
    private var interpreter = TouchInterpreter(unit: 1)
    private var screen: NSScreen?
    /// The frame and the name at the last change. NSScreen can update its frame in place, so the injector keeps copies.
    private var screenKey: (frame: CGRect, name: String)?
    private var panelOnEdge = false
    private var lastLoggedSpaceVisible: Bool?
    /// The down state of the last sample, so that a drop is logged once for each touch.
    private var fingerDown = false
    /// The time of the last sample, to find a lost release.
    private var lastSampleTime: TimeInterval?
    /// Set when a screen change cuts a touch. The rest of that touch is ignored, so it cannot start a new press.
    private var ignoresUntilRelease = false
    /// The last delivered point on the screen, with a top-left origin. Scroll events go there.
    private var lastPoint = CGPoint.zero
    private var eventNumber = 0
    /// The part of the scroll movement that the integer deltas did not send yet. A slow drag moves less than a
    /// point for each sample, so without it the content stalls.
    private var scrollRemainder: CGFloat = 0
    /// The view under the finger when the scroll began. Each event of that scroll goes to it.
    private weak var scrollTarget: NSView?

    init(service: any TouchService, panel: DashboardPanel, pages: any PageSwitching, conditions: SessionConditionsMonitor) {
        self.service = service
        self.panel = panel
        self.pages = pages
        self.conditions = conditions
    }

    func start() {
        service.onSample = { [weak self] sample in self?.handle(sample) }
        service.onDeviceRemoved = { [weak self] in self?.deviceRemoved() }
        service.start()
    }

    func screenChanged(_ screen: NSScreen?) {
        if let screen, let key = screenKey, screen.frame == key.frame, screen.localizedName == key.name {
            self.screen = screen
            return
        }
        // Before the new screen is stored, so that the end of a scroll still goes to the old position.
        send(interpreter.reset())
        if fingerDown { ignoresUntilRelease = true }
        gate = freshGate()

        self.screen = screen
        screenKey = screen.map { ($0.frame, $0.localizedName) }
        panelOnEdge = screen?.localizedName.contains(Self.edgeName) ?? false
        interpreter = TouchInterpreter(unit: (screen?.frame.height ?? 720) / 720)
        EdgeLog.touch.info("panel on edge=\(self.panelOnEdge, privacy: .public)")
    }

    private func deviceRemoved() {
        // The removal comes once for each interface. The second reset gives no output.
        send(interpreter.reset())
        gate = freshGate()
        fingerDown = false
        ignoresUntilRelease = false
    }

    /// A gate with no latch, so that a release lost in an unplug cannot leave a stale decision.
    private func freshGate() -> TouchGate {
        var gate = TouchGate()
        gate.conditions = self.gate.conditions
        return gate
    }

    private func handle(_ sample: TouchSample) {
        // The device repeats reports while the finger is down. A long gap means the release was lost, for
        // example in a sleep, so the old touch ends here and this sample starts a new one.
        if sample.down, fingerDown, let last = lastSampleTime, TouchTuning.isLostRelease(gap: sample.time - last) {
            EdgeLog.touch.info("lost release")
            send(interpreter.reset())
            gate = freshGate()
            ignoresUntilRelease = false
            fingerDown = false
        }
        lastSampleTime = sample.time
        let isNewTouch = sample.down && !fingerDown
        fingerDown = sample.down
        if ignoresUntilRelease {
            if !sample.down { ignoresUntilRelease = false }
            return
        }

        var current = conditions.conditions
        current.panelOnEdge = panelOnEdge
        current.edgeUnlocked = !panel.joinsAllSpaces
        current.panelSpaceVisible = panel.isShownOnScreen
        if current.panelSpaceVisible != lastLoggedSpaceVisible {
            lastLoggedSpaceVisible = current.panelSpaceVisible
            EdgeLog.touch.info("space visible=\(current.panelSpaceVisible, privacy: .public)")
        }
        gate.conditions = current
        var decision = gate.decide(down: sample.down)
        // A stray release does not wake the displays.
        if decision == .wakeAndDrop, !sample.down { decision = .drop }

        switch decision {
        case .wakeAndDrop:
            EdgeLog.touch.info("wake")
            declareUserActivity()
        case .drop, .otherApp:
            if isNewTouch { EdgeLog.touch.info("drop") }
        case .deliver:
            guard let screen else { return }
            let point = TouchMapping.point(sample, screenSize: screen.frame.size)
            EdgeLog.touch.debug(
                "point down=\(sample.down, privacy: .public) x=\(point.x, privacy: .public) y=\(point.y, privacy: .public)")
            lastPoint = point
            send(interpreter.handle(down: sample.down, point: point, time: sample.time))
        }
    }

    private func send(_ outputs: [TouchOutput]) {
        for output in outputs {
            switch output {
            case .press(let point):
                postMouse(.leftMouseDown, at: TouchMapping.windowPoint(point, height: panel.frame.height))
            case .release(let point):
                EdgeLog.touch.info("tap")
                postMouse(.leftMouseUp, at: TouchMapping.windowPoint(point, height: panel.frame.height))
            case .cancelPress:
                // Outside each widget, so that no button fires.
                postMouse(.leftMouseUp, at: CGPoint(x: -10000, y: -10000))
            case .scroll(let dy, let phase):
                if phase == .began { EdgeLog.touch.info("scroll") }
                sendScroll(dy: dy, phase: phase)
            case .momentum, .dragChanged, .dragEnded:
                break
            case .page(let target):
                EdgeLog.touch.info("page \(String(describing: target), privacy: .public)")
                try? pages.switchPage(target)
            }
        }
    }

    private func postMouse(_ type: NSEvent.EventType, at location: CGPoint) {
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0)
        else { return }
        post(event)
    }

    private func sendScroll(dy: CGFloat, phase: ScrollPhase) {
        if phase == .began {
            scrollRemainder = 0
            scrollTarget = panel.contentView?.hitTest(TouchMapping.windowPoint(lastPoint, height: panel.frame.height))
        }
        defer { if phase == .ended { scrollTarget = nil } }
        guard let target = scrollTarget else { return }
        let total = dy + scrollRemainder
        let delta = total.rounded()
        scrollRemainder = phase == .ended ? 0 : total - delta
        // A finger that moves down gives a positive delta, so the content follows the finger.
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0,
            wheel3: 0)
        else { return }
        let phaseValue: Int64 = switch phase {
        case .began: 1
        case .changed: 2
        case .ended: 4
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phaseValue)
        if let screen, let primary = NSScreen.screens.first {
            // The first screen is the primary display, the origin of both coordinate systems. `NSScreen.main` is
            // the screen of the key window.
            event.location = TouchMapping.quartzPoint(
                lastPoint, screenFrame: screen.frame, primaryHeight: primary.frame.height)
        }
        guard let scroll = NSEvent(cgEvent: event) else { return }
        // Not `post(_:)`: the event has no window, so AppKit routes it to the window under the real cursor.
        target.scrollWheel(with: scroll)
    }

    /// The path for mouse events. `postEvent` puts them in the queue, where the local event monitors see them.
    private func post(_ event: NSEvent) {
        NSApp.postEvent(event, atStart: false)
    }

    private func declareUserActivity() {
        var assertion = IOPMAssertionID(kIOPMNullAssertionID)
        let result = IOPMAssertionDeclareUserActivity(
            "Edge Dashboard touch" as CFString, kIOPMUserActiveLocal, &assertion)
        guard result == kIOReturnSuccess else {
            EdgeLog.touch.error("wake failed result=\(result, privacy: .public)")
            return
        }
        IOPMAssertionRelease(assertion)
    }
}
