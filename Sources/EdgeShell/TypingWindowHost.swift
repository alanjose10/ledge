import AppKit
import EdgeCore
import EdgeServices
import EdgeWidgets

/// A dashboard window that takes the keyboard only in typing mode. Out of typing mode, `canBecomeKey` is false.
@MainActor protocol TypingWindow: NSWindow {
    var allowsTyping: Bool { get set }
}

/// Gives the keyboard to the dashboard window in typing mode, and gives it back to the app that was in front.
///
/// The touch of the Edge never reaches the window server: `TouchInjector` posts it into the queue of the app. Also,
/// the panels are non-activating. So the app is often not active in typing mode, and macOS 14 and later can refuse
/// `NSApp.activate()`. A non-activating panel is still key then, and it keeps the keyboard until the code takes key
/// status away. A request to activate the noted app does not do that, because that app is still the active app.
@MainActor final class TypingWindowHost: NSObject, TypingHost {
    /// The longest wait for the noted app to become active before a keystroke button posts its key.
    static let activationLimit: Duration = .milliseconds(500)

    private weak var window: (any TypingWindow)?
    /// The window of the last typing mode. A keystroke button checks that it is not key.
    private weak var lastWindow: (any TypingWindow)?
    /// The app that was in front when typing mode started.
    private var noted: NSRunningApplication?
    /// The app that must be active again before a keystroke button posts its key.
    private var focusReturn = FocusReturn<pid_t>()
    private var observers: [any NSObjectProtocol] = []

    private static let screenLocked = "com.apple.screenIsLocked"
    private static let screenSaverStarted = "com.apple.screensaver.didstart"
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private static var ownPID: pid_t { NSRunningApplication.current.processIdentifier }

    /// The screen lock, the screen saver, the sleep and a switch of user end typing mode.
    func start() {
        guard observers.isEmpty else { return }
        // The app is rarely active, and AppKit holds distributed notifications for an inactive app.
        let distributed = DistributedNotificationCenter.default()
        for name in [Self.screenLocked, Self.screenSaverStarted] {
            distributed.addObserver(
                self, selector: #selector(sessionEnded(_:)), name: Notification.Name(name), object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            observers.append(
                workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { WebTyping.shared.end(.sessionLocked) }
                })
        }
        observers.append(
            workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .processIdentifier
                MainActor.assumeIsolated {
                    guard let self, let pid else { return }
                    self.focusReturn.activated(pid, dashboard: Self.ownPID)
                }
            })
    }

    @objc private func sessionEnded(_ notification: Notification) {
        WebTyping.shared.end(.sessionLocked)
    }

    func beginTyping(in view: NSView) -> Bool {
        guard let window = view.window as? any TypingWindow else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        let pid = focusReturn.noteAtStart(front: front?.processIdentifier, dashboard: Self.ownPID, at: Self.uptime)
        noted = pid.flatMap { NSRunningApplication(processIdentifier: $0) }
        self.window = window
        lastWindow = window
        window.allowsTyping = true
        NSApp.activate()
        window.makeKey()
        guard window.makeFirstResponder(view) else {
            endTyping()
            return false
        }
        Self.logState("Typing mode start", window: window)
        EdgeLog.layout.info("The dashboard took the keyboard for a web tile")
        return true
    }

    /// After each end, the web view is not first responder, the window cannot become key and is not key. This holds
    /// whether or not the activation of the noted app works.
    func endTyping() {
        let window = self.window
        self.window = nil
        let target = noted.flatMap { $0.isTerminated ? nil : $0 }
        noted = nil
        if let window { Self.logState("Typing mode end, before the return", window: window) }
        // First take the first responder away, so a stray key reaches no page.
        if let window, !window.makeFirstResponder(nil) {
            EdgeLog.layout.error("The web view did not give up the first responder")
        }
        window?.allowsTyping = false
        focusReturn.ended(returningTo: target?.processIdentifier, at: Self.uptime)
        if let target {
            if NSApp.isActive { NSApp.yieldActivation(to: target) }
            target.activate()
        } else {
            NSApp.deactivate()
        }
        if let window {
            Self.giveUpKey(window)
            Self.logState("Typing mode end, after the return", window: window)
        }
    }

    /// Ends typing mode, then waits until the noted app is active again, so the key of a keystroke button reaches
    /// that app and not the dashboard. The wait has a limit. If a dashboard window still has the keyboard after
    /// that, this throws, and the key does not post.
    func returnFocusForKeystroke() async throws {
        WebTyping.shared.end(.keystrokeButton)
        if let pid = focusReturn.takeKeystrokeTarget(at: Self.uptime),
            NSWorkspace.shared.frontmostApplication?.processIdentifier != pid
        {
            let waiter = ActivationWaiter()
            await withCheckedContinuation { continuation in
                waiter.start(pid: pid, limit: Self.activationLimit, continuation: continuation)
            }
            if waiter.timedOut {
                EdgeLog.action.info("The noted app did not become active in time")
            }
        }
        guard let window = lastWindow, window.isKeyWindow else { return }
        // Typing mode is off here, so the key status is left over.
        Self.giveUpKey(window)
        guard window.isKeyWindow else { return }
        Self.logState("Keystroke refused", window: window)
        throw DashboardHasKeyboard()
    }

    /// AppKit does not read `canBecomeKey` again for the key window. An order out takes the key status away, and the
    /// keyboard goes back to the active app.
    private static func giveUpKey(_ window: any TypingWindow) {
        guard window.isKeyWindow, !window.allowsTyping else { return }
        window.orderOut(nil)
        window.orderFrontRegardless()
    }

    private static func logState(_ moment: StaticString, window: NSWindow) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        EdgeLog.layout.info(
            "\(moment, privacy: .public): appActive=\(NSApp.isActive, privacy: .public) windowKey=\(window.isKeyWindow, privacy: .public) front=\(front, privacy: .public)"
        )
    }
}

/// Waits for one `didActivateApplicationNotification` of a process, or for the limit.
@MainActor private final class ActivationWaiter {
    private var continuation: CheckedContinuation<Void, Never>?
    private var observer: (any NSObjectProtocol)?
    private var timeout: Task<Void, Never>?
    private(set) var timedOut = false

    func start(pid: pid_t, limit: Duration, continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let activated = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .processIdentifier
            MainActor.assumeIsolated {
                if activated == pid { self?.finish(timedOut: false) }
            }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: limit)
            self?.finish(timedOut: true)
        }
    }

    private func finish(timedOut: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        self.timedOut = timedOut
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        timeout?.cancel()
        timeout = nil
        continuation.resume()
    }
}
