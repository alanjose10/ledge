import AppKit
import LedgeCore
import LedgeServices
import LedgeWidgets

/// Gives the mouse events of one dashboard window to a `PointerPager`. A horizontal drag or scroll changes the page,
/// except a gesture that starts on a slider or on a side-scroll web tile.
@MainActor final class PointerPagerHost {
    private unowned let window: NSWindow
    private let model: DashboardModel
    private var pager = PointerPager()
    private var eventNumber = TouchEventNumbers.base

    init(window: NSWindow, model: DashboardModel) {
        self.window = window
        self.model = model
    }

    /// Returns false when the window must drop the event.
    func filter(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp:
            // The touch injector posts its own mouse events. They must reach the widgets as they are.
            if TouchEventNumbers.isTouch(event.eventNumber) { return true }
        case .scrollWheel:
            break
        default:
            return true
        }
        guard let content = window.contentView else { return true }

        let decision: PointerDecision
        switch event.type {
        case .leftMouseDown:
            let point = topLeftPoint(of: event, in: content)
            var onDragTarget = false
            var onSideScrollTarget = false
            var unit: CGFloat = 1
            if let layout = model.layout {
                let metrics = GridMetrics(container: content.bounds.size, grid: layout.grid)
                onDragTarget = DragTargets.contains(point, layout: layout, pageIndex: model.pageIndex, metrics: metrics)
                onSideScrollTarget = SideScrollTargets.contains(
                    point, layout: layout, pageIndex: model.pageIndex, metrics: metrics)
                unit = metrics.unit
            }
            decision = pager.mouseDown(
                at: point, unit: unit, onDragTarget: onDragTarget, onSideScrollTarget: onSideScrollTarget,
                time: event.timestamp)
        case .leftMouseDragged:
            decision = pager.mouseDragged(to: topLeftPoint(of: event, in: content), time: event.timestamp)
        case .leftMouseUp:
            decision = pager.mouseUp(at: topLeftPoint(of: event, in: content))
        default:
            decision = pager.scroll(
                ScrollSample(
                    dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                    phase: Self.phase(event.phase), momentum: !event.momentumPhase.isEmpty,
                    time: event.timestamp, overSideScroll: isOverSideScroll(event, in: content)))
        }

        if decision.cancelPress { cancelPress() }
        if let target = decision.page {
            LedgeLog.touch.info("pointer page")
            try? model.switchPage(target)
        }
        return decision.forward
    }

    private func isOverSideScroll(_ event: NSEvent, in content: NSView) -> Bool {
        guard let layout = model.layout else { return false }
        return SideScrollTargets.contains(
            topLeftPoint(of: event, in: content), layout: layout, pageIndex: model.pageIndex,
            metrics: GridMetrics(container: content.bounds.size, grid: layout.grid))
    }

    private func topLeftPoint(of event: NSEvent, in content: NSView) -> CGPoint {
        let point = content.convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y)
    }

    /// A mouse-up far outside each widget, so that no button fires. The event number marks it as a touch event, so the
    /// pager does not see it again.
    private func cancelPress() {
        eventNumber += 1
        guard let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: CGPoint(x: -10000, y: -10000), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: eventNumber, clickCount: 1, pressure: 0)
        else { return }
        window.sendEvent(up)
    }

    private static func phase(_ phase: NSEvent.Phase) -> ScrollGesturePhase {
        if phase.contains(.began) || phase.contains(.mayBegin) { return .began }
        if phase.contains(.ended) || phase.contains(.cancelled) { return .ended }
        if phase.contains(.changed) || phase.contains(.stationary) { return .changed }
        return .none
    }
}
