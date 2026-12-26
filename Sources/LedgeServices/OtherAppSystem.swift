import AppKit
import ApplicationServices
import LedgeCore
import Synchronization

/// The on-screen window list of the system, front to back. The bounds stay in global top-left coordinates.
@MainActor public final class SystemWindowList: WindowListing {
    public init() {}

    public func windows() -> [WindowEntry] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return WindowPick.entries(from: raw as? [[String: Any]] ?? [])
    }
}

/// Brings another app to the front: `activate(options: [])` (spike method A), then the Accessibility fallback
/// (method F). It never activates this process.
public struct SystemAppFronting: AppFronting {
    public init() {}

    public func activate(pid: Int32, limit: Duration) async -> Bool {
        await Self.activateOnMain(pid: pid, limit: limit)
    }

    public func setFrontmost(pid: Int32) async {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return }
        let app = AXUIElementCreateApplication(pid)
        // The default limit is about 6 s. A hung app would then hold each later touch in the chain of the sink.
        AXUIElementSetMessagingTimeout(app, 0.25)
        let result = AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if result != .success {
            LedgeLog.touch.debug("other tap: the frontmost fallback failed with \(result.rawValue, privacy: .public)")
        }
    }

    @MainActor private static func activateOnMain(pid: Int32, limit: Duration) async -> Bool {
        guard pid != NSRunningApplication.current.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid)
        else { return false }
        if app.isActive { return true }
        let wait = ActivationWait()
        let center = NSWorkspace.shared.notificationCenter
        // The observer starts before the request, so a fast activation is not lost.
        let token = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
        ) { note in
            let active = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if active?.processIdentifier == pid { wait.finish(true) }
        }
        defer { center.removeObserver(token) }
        app.activate(options: [])
        let timer = Task {
            try? await Task.sleep(for: limit)
            wait.finish(false)
        }
        let activated = await wait.result()
        timer.cancel()
        if !activated {
            LedgeLog.touch.debug(
                "other tap: \(app.localizedName ?? "", privacy: .private) \(app.bundleIdentifier ?? "", privacy: .private) is not active at the limit")
        }
        return activated || app.isActive
    }
}

/// The first result wins. A result before the wait is kept for it.
private final class ActivationWait: Sendable {
    private struct State {
        var result: Bool?
        var waiter: CheckedContinuation<Bool, Never>?
    }

    private let state = Mutex(State())

    func finish(_ value: Bool) {
        state.withLock { state -> CheckedContinuation<Bool, Never>? in
            guard state.result == nil else { return nil }
            state.result = value
            let waiter = state.waiter
            state.waiter = nil
            return waiter
        }?.resume(returning: value)
    }

    func result() async -> Bool {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state -> Bool? in
                if let result = state.result { return result }
                state.waiter = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

/// Posts clicks and scrolls to a window of another app with `postToPid` (spike method M1d).
/// It never posts at the HID or session tap and never moves the cursor.
public struct PrivateEventPoster: OtherAppPosting {
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void

    /// The window number field. It has no public name. AppKit reads it as the window number of the event.
    private static let windowNumberField = CGEventField(rawValue: 51)

    /// Nil when the symbol is absent. A global `let` runs this once, at the first use.
    private static let setWindowLocation: SetWindowLocation? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") else {
            LedgeLog.touch.info("The private CGEventSetWindowLocation symbol is absent. Touch for other apps is not available.")
            return nil
        }
        return unsafeBitCast(symbol, to: SetWindowLocation.self)
    }()

    private let uptime: @Sendable () -> TimeInterval

    /// `uptime` gives the seconds since the system start.
    public init(uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.uptime = uptime
    }

    public var isAvailable: Bool {
        Self.setWindowLocation != nil && CGPreflightPostEventAccess()
    }

    public func post(_ event: OtherAppEvent) -> Bool {
        guard let setWindowLocation = Self.setWindowLocation,
              let cgEvent = Self.cgEvent(for: event, uptime: uptime()),
              // `postToPid` does not report an app that quit.
              NSRunningApplication(processIdentifier: event.pid) != nil
        else { return false }
        setWindowLocation(cgEvent, event.windowLocation)
        cgEvent.postToPid(event.pid)
        return true
    }

    /// The event that `post` sends, with each value but the private window location. It posts nothing.
    static func cgEvent(for event: OtherAppEvent, uptime: TimeInterval) -> CGEvent? {
        guard let windowNumberField, let cgEvent = make(event) else { return nil }
        // A new `CGEvent` has the timestamp 0. With 0 on the momentum events, WebKit never snaps a rubber band back.
        cgEvent.timestamp = ScrollEventValues.timestamp(uptime: uptime)
        let number = Int64(event.windowNumber)
        cgEvent.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: number)
        cgEvent.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: number)
        cgEvent.setIntegerValueField(windowNumberField, value: number)
        return cgEvent
    }

    private static func make(_ event: OtherAppEvent) -> CGEvent? {
        switch event.kind {
        case .mouseDown, .mouseUp:
            let down = event.kind == .mouseDown
            guard let cgEvent = CGEvent(
                mouseEventSource: nil, mouseType: down ? .leftMouseDown : .leftMouseUp,
                mouseCursorPosition: event.globalPoint, mouseButton: .left)
            else { return nil }
            cgEvent.setIntegerValueField(.mouseEventClickState, value: 1)
            if down { cgEvent.setDoubleValueField(.mouseEventPressure, value: 1) }
            return cgEvent
        case .scroll(let dy, let scrollPhase, let momentumPhase):
            guard let cgEvent = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)
            else { return nil }
            cgEvent.location = event.globalPoint
            cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
            cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
            return cgEvent
        }
    }
}
