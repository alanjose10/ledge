import AppKit
import LedgeCore
import LedgeServices
import LedgeWidgets
import IOKit.pwr_mgt

/// Turns touch samples from the Edge into mouse events, scroll events and page changes for the panel (§5.4), and into
/// taps and scrolls for the window of another app (spec 9). `TouchFlow` holds the rules. This class reads the session
/// and the screen, and sends the results.
@MainActor final class TouchInjector {
    static let edgeName = "XENEON EDGE"

    private let service: any TouchService
    private let panel: DashboardPanel
    private let model: DashboardModel
    private let conditions: SessionConditionsMonitor
    private let ticker: any FrameTicking
    private let panelSink: PanelTouchSink
    private let otherApps: OtherAppSink

    /// The "Experimental: Touch Other Apps" item. The gate reads it at each sample and each frame.
    var touchOtherApps = false
    /// The "Dashboard On/Off" item. `DisplayManager` sets it. The gate reads it at each sample and each frame.
    var dashboardOn = true
    /// Called with true when the panel is on the Edge but the Edge has no touch device, and with false when this ends.
    var onTouchDeviceMissing: ((Bool) -> Void)?

    private var flow = TouchFlow(unit: 1)
    private var screen: NSScreen?
    /// The frame and the name at the last change. NSScreen can update its frame in place, so the injector keeps copies.
    private var screenKey: (frame: CGRect, name: String)?
    private var panelOnEdge = false
    private var deviceWatch = TouchDeviceWatch()
    private var deviceMissing = false
    private var deviceWatchTimer: Timer?
    private var lastLoggedSpaceVisible: Bool?
    /// The down state of the last sample, so that a drop is logged once for each touch.
    private var fingerDown = false
    /// The time of the last sample, to find a lost release.
    private var lastSampleTime: TimeInterval?
    /// Set when a screen or page change cuts a touch. The rest of that touch is ignored, so it cannot start a new press.
    private var ignoresUntilRelease = false
    /// The last delivered point on the screen, with a top-left origin. Scroll events go there.
    private var lastPoint = CGPoint.zero
    /// The last point of a touch for another app, with the same origin. Each output for another app goes there, except
    /// a release, which goes to its start point.
    private var lastOtherPoint = CGPoint.zero

    init(
        service: any TouchService, panel: DashboardPanel, model: DashboardModel, conditions: SessionConditionsMonitor,
        ticker: any FrameTicking, otherApps: OtherAppSink
    ) {
        self.service = service
        self.panel = panel
        self.model = model
        self.conditions = conditions
        self.ticker = ticker
        self.otherApps = otherApps
        panelSink = PanelTouchSink(panel: panel, pages: model)
    }

    func start() {
        ticker.onFrame = { [weak self] time in self?.frame(time) }
        service.onSample = { [weak self] sample in self?.handle(sample) }
        service.onDeviceRemoved = { [weak self] in self?.deviceRemoved() }
        service.onDevicePresence = { [weak self] present in
            guard let self else { return }
            deviceWatch.devicePresent(present, now: Date())
            publishDeviceWatch()
        }
        service.start()
    }

    func screenChanged(_ screen: NSScreen?) {
        if let screen, let key = screenKey, screen.frame == key.frame, screen.localizedName == key.name {
            self.screen = screen
            return
        }
        // Before the new screen is stored, so that the end of a scroll still goes to the old position.
        cutGesture()

        self.screen = screen
        screenKey = screen.map { ($0.frame, $0.localizedName) }
        panelOnEdge = screen?.localizedName.contains(Self.edgeName) ?? false
        flow = TouchFlow(unit: (screen?.frame.height ?? 720) / 720)
        LedgeLog.touch.info("panel on edge=\(self.panelOnEdge, privacy: .public)")
        deviceWatch.panelOnEdge(panelOnEdge, now: Date())
        publishDeviceWatch()
    }

    /// Sends a change of the warning, and sets a timer for the end of the grace.
    private func publishDeviceWatch() {
        let now = Date()
        let missing = deviceWatch.warns(now: now)
        deviceWatchTimer?.invalidate()
        deviceWatchTimer = nil
        if !missing, let warnTime = deviceWatch.warnTime {
            deviceWatchTimer = Timer.scheduledTimer(withTimeInterval: warnTime.timeIntervalSince(now), repeats: false) {
                [weak self] _ in MainActor.assumeIsolated { self?.publishDeviceWatch() }
            }
        }
        guard missing != deviceMissing else { return }
        deviceMissing = missing
        LedgeLog.touch.info("touch device missing=\(missing, privacy: .public)")
        onTouchDeviceMissing?(missing)
    }

    /// A page change removes the views of the gesture, so no momentum or drag may go to them.
    func pageChanged() {
        cutGesture()
    }

    /// Ends the gesture. The rest of a touch that is down is ignored.
    private func cutGesture() {
        send(flow.reset())
        if fingerDown { ignoresUntilRelease = true }
    }

    private func deviceRemoved() {
        // The removal comes once for each interface. The second reset gives no output.
        send(flow.reset())
        fingerDown = false
        ignoresUntilRelease = false
    }

    /// The gate inputs now. A touch sample and a display frame both read them here.
    private func refreshConditions() -> SessionConditions {
        var current = conditions.conditions
        current.panelOnEdge = panelOnEdge
        current.edgeUnlocked = !panel.joinsAllSpaces
        current.panelSpaceVisible = panel.isShownOnScreen
        current.touchOtherApps = touchOtherApps
        current.dashboardOn = dashboardOn
        if current.panelSpaceVisible != lastLoggedSpaceVisible {
            lastLoggedSpaceVisible = current.panelSpaceVisible
            LedgeLog.touch.info("space visible=\(current.panelSpaceVisible, privacy: .public)")
        }
        return current
    }

    private func handle(_ sample: TouchSample) {
        // The device repeats reports while the finger is down. A long gap means the release was lost, for
        // example in a sleep, so the old touch ends here and this sample starts a new one.
        if sample.down, fingerDown, let last = lastSampleTime, TouchTuning.isLostRelease(gap: sample.time - last) {
            LedgeLog.touch.info("lost release")
            send(flow.reset())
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

        var point: CGPoint?
        var onDragTarget = false
        var onSideScrollTarget = false
        if let screen {
            let mapped = TouchMapping.point(sample, screenSize: screen.frame.size)
            point = mapped
            if isNewTouch, let layout = model.layout {
                let metrics = GridMetrics(container: screen.frame.size, grid: layout.grid)
                onDragTarget = DragTargets.contains(mapped, layout: layout, pageIndex: model.pageIndex, metrics: metrics)
                onSideScrollTarget = SideScrollTargets.contains(
                    mapped, layout: layout, pageIndex: model.pageIndex, metrics: metrics)
            }
        }
        let step = flow.sample(
            refreshConditions(), down: sample.down, isNewTouch: isNewTouch, time: sample.time, point: point,
            onDragTarget: onDragTarget, onSideScrollTarget: onSideScrollTarget)

        switch step.decision {
        case .wakeAndDrop:
            LedgeLog.touch.info("wake")
            declareUserActivity()
        case .drop:
            if isNewTouch { LedgeLog.touch.info("drop") }
        case .otherApp:
            if isNewTouch { LedgeLog.touch.info("other app") }
            if let point { lastOtherPoint = point }
        case .deliver:
            if let point {
                LedgeLog.touch.debug(
                    "point down=\(sample.down, privacy: .public) x=\(point.x, privacy: .public) y=\(point.y, privacy: .public)")
                lastPoint = point
            }
        case nil:
            break
        }
        send(step)
    }

    private func frame(_ time: TimeInterval) {
        send(flow.frame(refreshConditions(), time: time))
    }

    private func send(_ step: TouchStep) {
        if step.momentumStopped { LedgeLog.touch.info("momentum stop") }
        if let speed = step.flingSpeed {
            LedgeLog.touch.info("fling")
            LedgeLog.touch.debug("fling speed=\(speed, privacy: .public)")
        }
        let panelOutputs = step.outputs.filter { $0.sink == .panel }.map(\.output)
        if !panelOutputs.isEmpty {
            panelSink.send(panelOutputs, lastPoint: lastPoint)
        }
        sendToOtherApps(step.outputs.filter { $0.sink == .otherApp }.map(\.output))
        if step.needsFrames, let screen {
            ticker.start(on: screen)
        } else {
            ticker.stop()
        }
    }

    private func sendToOtherApps(_ outputs: [TouchOutput]) {
        // The first screen is the primary display, the origin of the global Quartz space.
        guard !outputs.isEmpty, let screen, let primary = NSScreen.screens.first else { return }
        for output in outputs {
            let point: CGPoint
            if case .release(let start) = output { point = start } else { point = lastOtherPoint }
            otherApps.send(
                output,
                at: TouchMapping.quartzPoint(point, screenFrame: screen.frame, primaryHeight: primary.frame.height))
        }
    }

    private func declareUserActivity() {
        var assertion = IOPMAssertionID(kIOPMNullAssertionID)
        let result = IOPMAssertionDeclareUserActivity(
            "Ledge touch" as CFString, kIOPMUserActiveLocal, &assertion)
        guard result == kIOReturnSuccess else {
            LedgeLog.touch.error("wake failed result=\(result, privacy: .public)")
            return
        }
        IOPMAssertionRelease(assertion)
    }
}
