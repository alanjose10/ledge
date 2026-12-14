import CoreGraphics
import LedgeCore

/// Gives a copy of the on-screen window list, front to back.
@MainActor public protocol WindowListing: AnyObject {
    func windows() -> [WindowEntry]
}

/// Brings another app to the front.
public protocol AppFronting: Sendable {
    /// Asks the app to become active. Returns false when it is not active at the limit.
    func activate(pid: Int32, limit: Duration) async -> Bool
    /// The fallback: sets the app frontmost through Accessibility.
    func setFrontmost(pid: Int32) async
}

/// One event for a window of another app.
public struct OtherAppEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case mouseDown, mouseUp
        /// A phase value of 0 means that the event has no phase of that kind.
        case scroll(dy: Int32, scrollPhase: Int64, momentumPhase: Int64)
    }

    public var kind: Kind
    public var pid: Int32
    public var windowNumber: UInt32
    public var globalPoint: CGPoint
    public var windowLocation: CGPoint

    public init(kind: Kind, pid: Int32, windowNumber: UInt32, globalPoint: CGPoint, windowLocation: CGPoint) {
        self.kind = kind
        self.pid = pid
        self.windowNumber = windowNumber
        self.globalPoint = globalPoint
        self.windowLocation = windowLocation
    }
}

/// Posts an event to the window of another app, with no move of the cursor.
public protocol OtherAppPosting: Sendable {
    /// False when the private symbol is absent or the Accessibility permission is not granted.
    var isAvailable: Bool { get }
    /// Returns false when the event cannot be made or posted.
    func post(_ event: OtherAppEvent) -> Bool
}

/// Sends the touch outputs to the window of another app under the touch (spec 9.3 and 9.4).
/// Each failure drops the touch quietly, with a debug-level log.
@MainActor public final class OtherAppSink {
    private struct Window: Sendable {
        var number: UInt32
        var pid: Int32
        var origin: CGPoint
    }

    private let windows: any WindowListing
    private let fronting: any AppFronting
    private let poster: any OtherAppPosting
    private let ownPID: Int32
    private let activationLimit: Duration
    private var tail: Task<Void, Never>?
    private var gesture = GestureTarget<Window>()
    private var rounder = ScrollRounder()

    public init(
        windows: any WindowListing, fronting: any AppFronting, poster: any OtherAppPosting, ownPID: Int32,
        activationLimit: Duration = .milliseconds(150)
    ) {
        self.windows = windows
        self.fronting = fronting
        self.poster = poster
        self.ownPID = ownPID
        self.activationLimit = activationLimit
    }

    /// Queues the output behind the earlier ones, so the order stays while an activation waits.
    /// `globalPoint` is the touch point in global Quartz coordinates: the top-left origin of the primary display, the
    /// space of `kCGWindowBounds`. The sink uses it for each output and ignores the point in the output.
    public func send(_ output: TouchOutput, at globalPoint: CGPoint) {
        let previous = tail
        tail = Task {
            await previous?.value
            await self.handle(output, at: globalPoint)
        }
    }

    /// Returns when each queued output is done.
    public func drain() async {
        while let current = tail {
            await current.value
            if tail == current { return }
        }
    }

    private func handle(_ output: TouchOutput, at point: CGPoint) async {
        switch output {
        case .release:
            await tap(at: point)
        // Another app has no side-scroll targets, so `dx` is always 0 here.
        case .scroll(_, let dy, let phase):
            let whole = rounder.whole(dy, starts: phase == .began, ends: phase == .ended)
            let target = gesture.scroll(phase) {
                let window = pick(at: point)
                if window != nil { LedgeLog.touch.info("other scroll") }
                return window
            }
            guard let target else { return }
            post(.scroll(dy: whole, scrollPhase: ScrollEventValues.scrollPhase(phase), momentumPhase: 0),
                 to: target, at: point)
        case .momentum(_, let dy, let phase):
            let whole = rounder.whole(dy, starts: phase == .begin, ends: phase == .end)
            guard let target = gesture.momentum(phase) else { return }
            post(.scroll(dy: whole, scrollPhase: 0, momentumPhase: ScrollEventValues.momentumPhase(phase)),
                 to: target, at: point)
        case .press, .cancelPress, .page, .dragChanged, .dragEnded:
            break
        }
    }

    private func tap(at point: CGPoint) async {
        guard let window = pick(at: point) else { return }
        LedgeLog.touch.info("other tap")
        if await !fronting.activate(pid: window.pid, limit: activationLimit) {
            LedgeLog.touch.debug("other tap: the app is not active at the limit, so the fallback sets it frontmost")
            await fronting.setFrontmost(pid: window.pid)
        }
        for kind in [OtherAppEvent.Kind.mouseDown, .mouseUp] {
            guard post(kind, to: window, at: point) else { return }
        }
    }

    private func pick(at point: CGPoint) -> Window? {
        guard poster.isAvailable else {
            LedgeLog.touch.debug("other touch dropped: no window location symbol or no Accessibility permission")
            return nil
        }
        switch WindowPick.pick(windows.windows(), at: point, ownPID: ownPID) {
        case .drop(let reason):
            LedgeLog.touch.debug("other touch dropped: \(String(describing: reason), privacy: .public)")
            return nil
        case .window(let number, let pid, let location):
            LedgeLog.touch.debug("other touch window \(number, privacy: .private)")
            return Window(number: number, pid: pid, origin: CGPoint(x: point.x - location.x, y: point.y - location.y))
        }
    }

    @discardableResult
    private func post(_ kind: OtherAppEvent.Kind, to window: Window, at point: CGPoint) -> Bool {
        let event = OtherAppEvent(
            kind: kind, pid: window.pid, windowNumber: window.number, globalPoint: point,
            windowLocation: CGPoint(x: point.x - window.origin.x, y: point.y - window.origin.y))
        guard poster.post(event) else {
            LedgeLog.touch.debug("other touch dropped: the event cannot be made or posted")
            return false
        }
        return true
    }
}
