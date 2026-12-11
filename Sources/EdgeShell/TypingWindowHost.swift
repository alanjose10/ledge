import AppKit
import EdgeServices
import EdgeWidgets

/// A dashboard window that takes the keyboard only in typing mode. Out of typing mode, `canBecomeKey` is false.
@MainActor protocol TypingWindow: NSWindow {
    var allowsTyping: Bool { get set }
}

/// Gives the keyboard to the dashboard window in typing mode, and gives it back to the app that was in front.
@MainActor final class TypingWindowHost: NSObject, TypingHost {
    /// The longest wait for the noted app to become active before a keystroke button posts its key.
    static let activationLimit: Duration = .milliseconds(500)

    private weak var window: (any TypingWindow)?
    /// The app that was in front when typing mode started.
    private var noted: NSRunningApplication?
    /// The app that must be active again before a keystroke button posts its key.
    private var pendingReturn: NSRunningApplication?
    private var observers: [any NSObjectProtocol] = []

    private static let screenLocked = "com.apple.screenIsLocked"
    private static let screenSaverStarted = "com.apple.screensaver.didstart"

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
    }

    @objc private func sessionEnded(_ notification: Notification) {
        WebTyping.shared.end(.sessionLocked)
    }

    func beginTyping(in view: NSView) -> Bool {
        guard let window = view.window as? any TypingWindow else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        noted = front?.processIdentifier == NSRunningApplication.current.processIdentifier ? nil : front
        pendingReturn = nil
        self.window = window
        window.allowsTyping = true
        NSApp.activate()
        window.makeKey()
        guard window.makeFirstResponder(view) else {
            endTyping()
            return false
        }
        EdgeLog.layout.info("The dashboard took the keyboard for a web tile")
        return true
    }

    func endTyping() {
        window?.allowsTyping = false
        window = nil
        let target = noted
        noted = nil
        if let target, !target.isTerminated {
            pendingReturn = target
            if NSApp.isActive { NSApp.yieldActivation(to: target) }
            if target.activate() { return }
        }
        pendingReturn = nil
        NSApp.deactivate()
    }

    /// Ends typing mode, then waits until the noted app is active again, so the key of a keystroke button
    /// reaches that app and not the dashboard. The wait has a limit.
    func returnFocusForKeystroke() async {
        WebTyping.shared.end(.keystrokeButton)
        guard let target = pendingReturn else { return }
        pendingReturn = nil
        // When the dashboard is not active, the activation of the noted app is complete or another app is in front.
        guard NSApp.isActive else { return }
        let pid = target.processIdentifier
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }
        let waiter = ActivationWaiter()
        await withCheckedContinuation { continuation in
            waiter.start(pid: pid, limit: Self.activationLimit, continuation: continuation)
        }
        if waiter.timedOut {
            EdgeLog.action.info("The front app did not become active in time; the key posts anyway")
        }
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
