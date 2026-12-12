import AppKit
import EdgeCore
import EdgeServices

/// Sends the touch outputs of a dashboard gesture to the panel as mouse, scroll and page events.
@MainActor final class PanelTouchSink {
    /// A weak box, so that a view that is gone does not stay in memory up to the next scroll.
    private struct ViewRef {
        weak var view: NSView?
    }

    private let panel: DashboardPanel
    private let pages: any PageSwitching
    private var eventNumber = 0
    /// The view under the finger when the scroll began. Each scroll and momentum event of that gesture goes to it.
    private var gesture = GestureTarget<ViewRef>()
    /// A slow drag moves less than a point for each sample, so without the rest the content stalls.
    private var rounder = ScrollRounder()
    /// Counts of one momentum, for the debug log of a fling: events sent, their pixel sum, and events with no view.
    private var momentumSent = 0
    private var momentumSum = 0
    private var momentumDropped = 0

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
                EdgeLog.touch.info("tap")
                postMouse(.leftMouseUp, at: windowPoint(point))
            case .cancelPress:
                // Outside each widget, so that no button fires.
                postMouse(.leftMouseUp, at: CGPoint(x: -10000, y: -10000))
            case .scroll(let dy, let phase):
                if phase == .began { EdgeLog.touch.info("scroll") }
                let whole = rounder.whole(dy, starts: phase == .began, ends: phase == .ended)
                let target = gesture.scroll(phase) {
                    ViewRef(view: panel.contentView?.hitTest(windowPoint(lastPoint)))
                }
                if phase == .began {
                    EdgeLog.touch.debug("panel scroll target=\(Self.typeName(target?.view), privacy: .public)")
                }
                sendScroll(
                    whole, scrollPhase: ScrollEventValues.scrollPhase(phase), momentumPhase: 0, to: target?.view,
                    lastPoint: lastPoint)
            case .momentum(let dy, let phase):
                let whole = rounder.whole(dy, starts: phase == .begin, ends: phase == .end)
                let view = gesture.momentum(phase)?.view
                noteMomentum(whole, phase: phase, view: view)
                sendScroll(
                    whole, scrollPhase: 0, momentumPhase: ScrollEventValues.momentumPhase(phase),
                    to: view, lastPoint: lastPoint)
            case .dragChanged(let point):
                postMouse(.leftMouseDragged, at: windowPoint(point))
            case .dragEnded(let point):
                postMouse(.leftMouseUp, at: windowPoint(point))
            case .page(let target):
                EdgeLog.touch.info("page \(String(describing: target), privacy: .public)")
                try? pages.switchPage(target)
            }
        }
    }

    private func noteMomentum(_ whole: Int32, phase: MomentumPhase, view: NSView?) {
        if phase == .begin {
            momentumSent = 0
            momentumSum = 0
            momentumDropped = 0
            EdgeLog.touch.debug(
                "panel momentum begin target=\(Self.typeName(view), privacy: .public) dy=\(whole, privacy: .public)")
        }
        if view == nil { momentumDropped += 1 } else { momentumSent += 1 }
        momentumSum += Int(whole)
        if phase == .end {
            EdgeLog.touch.debug(
                "panel momentum end sent=\(self.momentumSent, privacy: .public) sum=\(self.momentumSum, privacy: .public) dropped=\(self.momentumDropped, privacy: .public)")
        }
    }

    private static func typeName(_ view: NSView?) -> String {
        view.map { String(describing: type(of: $0)) } ?? "none"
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
        _ delta: Int32, scrollPhase: Int64, momentumPhase: Int64, to target: NSView?, lastPoint: CGPoint
    ) {
        guard let target else { return }
        // A finger that moves down gives a positive delta, so the content follows the finger.
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)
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
