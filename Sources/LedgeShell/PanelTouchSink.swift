import AppKit
import LedgeCore
import LedgeServices

/// Sends the touch outputs of a dashboard gesture to the panel as mouse, scroll and page events.
@MainActor final class PanelTouchSink {
    /// A weak box, so that a view that is gone does not stay in memory up to the next scroll.
    private struct ViewRef {
        weak var view: NSView?
    }

    private let panel: DashboardPanel
    private let pages: any PageSwitching
    // From the base, so that the pointer pager of the window can tell these events from a real mouse.
    private var eventNumber = TouchEventNumbers.base
    /// The view under the finger when the scroll began. Each scroll and momentum event of that gesture goes to it.
    private var gesture = GestureTarget<ViewRef>()
    /// A slow drag moves less than a point for each sample, so without the rest the content stalls.
    private var rounderX = ScrollRounder()
    private var rounderY = ScrollRounder()

    init(panel: DashboardPanel, pages: any PageSwitching) {
        self.panel = panel
        self.pages = pages
    }

    /// `lastPoint` is the last delivered finger point on the panel, with a top-left origin. Scroll events go there.
    func send(_ outputs: [TouchOutput], lastPoint: CGPoint) {
        for output in outputs {
            switch output {
            case .press(let point):
                postMouse(.leftMouseDown, at: windowPoint(point))
            case .release(let point):
                LedgeLog.touch.info("tap")
                postMouse(.leftMouseUp, at: windowPoint(point))
            case .cancelPress:
                // Outside each widget, so that no button fires.
                postMouse(.leftMouseUp, at: CGPoint(x: -10000, y: -10000))
            case .scroll(let dx, let dy, let phase):
                if phase == .began { LedgeLog.touch.info("scroll") }
                let starts = phase == .began, ends = phase == .ended
                let wholeX = rounderX.whole(dx, starts: starts, ends: ends)
                let wholeY = rounderY.whole(dy, starts: starts, ends: ends)
                let target = gesture.scroll(phase) {
                    ViewRef(view: panel.contentView?.hitTest(windowPoint(lastPoint)))
                }
                sendScroll(
                    dx: wholeX, dy: wholeY, scrollPhase: ScrollEventValues.scrollPhase(phase), momentumPhase: 0,
                    to: target?.view, lastPoint: lastPoint)
            case .momentum(let dx, let dy, let phase):
                let starts = phase == .begin, ends = phase == .end
                let wholeX = rounderX.whole(dx, starts: starts, ends: ends)
                let wholeY = rounderY.whole(dy, starts: starts, ends: ends)
                sendScroll(
                    dx: wholeX, dy: wholeY, scrollPhase: 0, momentumPhase: ScrollEventValues.momentumPhase(phase),
                    to: gesture.momentum(phase)?.view, lastPoint: lastPoint)
            case .dragChanged(let point):
                postMouse(.leftMouseDragged, at: windowPoint(point))
            case .dragEnded(let point):
                postMouse(.leftMouseUp, at: windowPoint(point))
            case .page(let target):
                LedgeLog.touch.info("page \(String(describing: target), privacy: .public)")
                try? pages.switchPage(target)
            }
        }
    }

    private func windowPoint(_ point: CGPoint) -> CGPoint {
        TouchMapping.windowPoint(point, height: panel.frame.height)
    }

    private func postMouse(_ type: NSEvent.EventType, at location: CGPoint) {
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)
        else { return }
        // `postEvent` puts the event in the queue, where the local event monitors see it.
        NSApp.postEvent(event, atStart: false)
    }

    private func sendScroll(
        dx: Int32, dy: Int32, scrollPhase: Int64, momentumPhase: Int64, to target: NSView?, lastPoint: CGPoint
    ) {
        guard let target else { return }
        // A finger that moves down or right gives a positive delta, so the content follows the finger.
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
        else { return }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
        event.timestamp = ScrollEventValues.timestamp(uptime: ProcessInfo.processInfo.systemUptime)
        // The first screen is the primary display, the origin of the Quartz space. `NSScreen.main` is the screen of
        // the key window.
        if let primary = NSScreen.screens.first {
            event.location = ScrollEventValues.windowlessLocation(
                windowPoint: windowPoint(lastPoint), primaryHeight: primary.frame.height)
        }
        guard let scroll = NSEvent(cgEvent: event) else { return }
        // Not `postEvent`: the event has no window, so AppKit routes it to the window under the real cursor.
        target.scrollWheel(with: scroll)
    }
}
