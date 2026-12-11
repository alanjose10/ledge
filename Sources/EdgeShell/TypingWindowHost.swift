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
/// The touch of the Edge never reaches the window server: `TouchInjector` posts it into the queue of the app. So
/// macOS 14 and later refuse `NSApp.activate()`. Typing mode does not ask for it: a non-activating panel becomes key
/// while the noted app stays the active app. The panel keeps the keyboard until the code takes key status away. A
/// request to activate the noted app does not do that, because that app is still the active app.
@MainActor final class TypingWindowHost: NSObject, TypingHost {
    /// The longest wait for the noted app to become active before a keystroke button posts its key.
    static let activationLimit: Duration = .milliseconds(500)

    private weak var window: (any TypingWindow)?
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
        window.allowsTyping = true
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
            giveUpKey(window)
            Self.logState("Typing mode end, after the return", window: window)
        }
    }

    /// Ends typing mode, then waits until the noted app is active again, so the key of a keystroke button reaches
    /// that app and not the dashboard. The wait has a limit. Then no dashboard window can keep the keyboard: also not
    /// an "Open Web Tile" window or its pop-up. If a window still has the keyboard after the hand-back, this throws,
    /// and the key does not post.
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
        guard KeystrokeGate.step(dashboardWindowIsKey: NSApp.keyWindow != nil, afterHandBack: false) == .handBack
        else { return }
        Self.logKey("Keystroke, before the hand-back")
        await releaseKey().value
        let kept = NSApp.keyWindow
        guard KeystrokeGate.step(dashboardWindowIsKey: kept != nil, afterHandBack: true) == .refuse, let window = kept
        else { return }
        Self.logState("Keystroke refused", window: window)
        EdgeLog.action.error(
            "Keystroke refused: a window of the dashboard kept the keyboard, class=\(String(describing: type(of: window)), privacy: .public)"
        )
        throw DashboardHasKeyboard()
    }

    /// AppKit does not read `canBecomeKey` again for the key window. An order out of the dashboard window takes the key
    /// status away, but the screen goes black for a moment. So an invisible helper panel takes the key status, then
    /// orders out. No window of the app can become key after it, and the keyboard goes back to the active app.
    private func giveUpKey(_ window: any TypingWindow) {
        guard window.isKeyWindow, !window.allowsTyping else { return }
        releaseKey()
    }

    /// When the key helper orders out, AppKit makes the next window of the app key, if that window can become key. In
    /// a test app with `NSApp.run()`, the "Open Web Tile" window and its pop-up took the key status back each time. So
    /// they refuse key status from the order front of the helper until one pass of the main queue after its order out.
    /// The returned task ends after that pass.
    @discardableResult
    private func releaseKey() -> Task<Void, Never> {
        KeyHandBack.begin()
        keyReleaser.makeKeyAndOrderFront(nil)
        Self.logKey("Hand-back, the helper ordered in")
        keyReleaser.orderOut(nil)
        Self.logKey("Hand-back, the helper ordered out")
        return Task { @MainActor in
            Self.logKey("Hand-back, one pass later")
            KeyHandBack.end()
        }
    }

    private lazy var keyReleaser = KeyReleasePanel()

    // Temporary, for the next run on the Edge: the class of the key window at each step of the hand-back.
    private static func logKey(_ moment: StaticString) {
        let key = NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none"
        EdgeLog.action.debug("\(moment, privacy: .public): keyWindow=\(key, privacy: .public)")
    }

    private static func logState(_ moment: StaticString, window: NSWindow) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        EdgeLog.layout.debug(
            "\(moment, privacy: .public): appActive=\(NSApp.isActive, privacy: .public) windowKey=\(window.isKeyWindow, privacy: .public) front=\(front, privacy: .private)"
        )
    }
}

/// Counts the hand-backs that are not complete. While one is open, no "Open Web Tile" window or pop-up can become key.
/// A count, because the end of typing mode and a keystroke button can each start a hand-back in the same pass.
@MainActor enum KeyHandBack {
    private static var open = 0

    static var refusesKey: Bool { open > 0 }

    static func begin() { open += 1 }

    static func end() { open = max(0, open - 1) }
}

/// A 1×1 transparent panel off the screen. It becomes key only for a moment, to take the key status from a dashboard
/// window. It is non-activating, so the active app stays active.
@MainActor private final class KeyReleasePanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        alphaValue = 0
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        hasShadow = false
        // On all Spaces, so that the order front never switches the Space.
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("KeyReleasePanel does not support NSCoder.")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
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
