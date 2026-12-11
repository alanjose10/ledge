import AppKit
import EdgeCore
import Observation
import os
import WebKit

/// The window side of typing mode. EdgeShell gives the keyboard to the window, and gives it back.
@MainActor public protocol TypingHost: AnyObject {
    /// Notes the front app, lets the window of `view` become key, activates the app and makes `view` the first
    /// responder. False when the window cannot take the keyboard.
    func beginTyping(in view: NSView) -> Bool
    /// The window stops being key and the noted app becomes active again.
    func endTyping()
}

private let typingLog = Logger(subsystem: "io.github.alanjose10.EdgeDashboard", category: "layout")

/// Typing mode for `core.web` tiles with `keyboard: true`. It feeds a `TypingGate` with native taps, the focus
/// messages of the pages and the keys, and applies each change through the `TypingHost`.
@MainActor @Observable public final class WebTyping {
    public static let shared = WebTyping()

    /// The token of the tile in typing mode. The tile shows its highlight while this is its token.
    public private(set) var activeToken: Int?

    @ObservationIgnored public weak var host: (any TypingHost)?
    @ObservationIgnored private var gate = TypingGate<Int>()
    @ObservationIgnored private var views: [Int: WeakView] = [:]
    @ObservationIgnored private var lastToken = 0
    @ObservationIgnored private var clickMonitor: Any?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var otherAppMonitor: Any?
    @ObservationIgnored private var resignObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var tickTask: Task<Void, Never>?

    private static let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private struct WeakView {
        weak var view: NSView?
    }

    init() {}

    func newToken() -> Int {
        lastToken += 1
        return lastToken
    }

    /// Only a tile with `keyboard: true` registers. A tap on any other tile counts as a tap outside.
    func register(_ token: Int, view: NSView) {
        views[token] = WeakView(view: view)
        _ = gate.setOptIn(token, true)
        startClickMonitor()
    }

    /// SwiftUI can make the new view of a token before it removes the old one, so only the registered view counts.
    func unregister(_ token: Int, view: NSView) {
        guard let entry = views[token], entry.view == nil || entry.view === view else { return }
        views[token] = nil
        apply(gate.remove(token))
        if views.isEmpty, let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }

    /// The tile went to a page that does not show, or its web page changed.
    func pageChanged(_ token: Int) {
        apply(gate.tileHidden(token))
    }

    /// From the script of the page. Only the time of the native tap counts, never a time from the page.
    func focusChanged(_ token: Int, inside: Bool) {
        apply(inside ? gate.focusIn(token, at: Self.uptime) : gate.focusOut(token))
    }

    public func end(_ reason: TypingGate<Int>.EndReason) {
        apply(gate.end(reason))
    }

    private func apply(_ change: TypingGate<Int>.Change?, afterEvent: Bool = false) {
        switch change {
        case nil:
            return
        case .started(let token):
            guard let view = views[token]?.view, let host, host.beginTyping(in: view) else {
                _ = gate.end(.keyLost)
                typingLog.info("Typing mode did not start: the window cannot take the keyboard")
                return
            }
            activeToken = token
            startActiveMonitors()
            typingLog.info("Typing mode started")
        case .ended(_, let reason):
            activeToken = nil
            stopActiveMonitors()
            typingLog.info("Typing mode ended: \(String(describing: reason), privacy: .public)")
            if afterEvent {
                // Esc and Return go to the page first, so the search runs before the keyboard goes back.
                DispatchQueue.main.async { [weak self] in self?.host?.endTyping() }
            } else {
                host?.endTyping()
            }
        }
    }

    private func startClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.clicks) { [weak self] event in
            MainActor.assumeIsolated { self?.noteClick(event) }
            return event
        }
    }

    private func noteClick(_ event: NSEvent) {
        let token = views.first { _, entry in
            guard let view = entry.view else { return false }
            return WebWidget.countsAsInput(
                eventWindowNumber: event.windowNumber, viewWindowNumber: view.window?.windowNumber,
                point: view.convert(event.locationInWindow, from: nil), bounds: view.bounds,
                viewHidden: view.isHiddenOrHasHiddenAncestor)
        }?.key
        apply(gate.tap(on: token, at: Self.uptime))
    }

    private func startActiveMonitors() {
        stopActiveMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.noteKey(event) }
            return event
        }
        // A global monitor sees only the events of other apps: a click on another display or another window.
        otherAppMonitor = NSEvent.addGlobalMonitorForEvents(matching: Self.clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.end(.tapOutside) }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.end(.keyLost) }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    private func stopActiveMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let otherAppMonitor { NSEvent.removeMonitor(otherAppMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        otherAppMonitor = nil
        resignObserver = nil
        tickTask?.cancel()
        tickTask = nil
    }

    private func noteKey(_ event: NSEvent) {
        let key = TypingGate<Int>.Key(keyCode: event.keyCode)
        apply(gate.key(key, at: Self.uptime), afterEvent: key != .other)
    }

    private func tick() {
        if let token = activeToken, views[token]?.view?.window?.isKeyWindow != true {
            end(.keyLost)
            return
        }
        apply(gate.tick(now: Self.uptime))
    }
}

/// Reports the focus of editable elements in the main frame. It runs in its own content world, so the page
/// cannot see the handler or post to it. The page can still move the focus, so the app checks for a native tap.
enum WebTypingScript {
    static let handlerName = "edgeTyping"
    @MainActor static var world: WKContentWorld { .world(name: "EdgeTyping") }

    /// A message body from the script. Each other value is ignored.
    static func isInside(_ body: Any) -> Bool? {
        switch body as? String {
        case "in": true
        case "out": false
        default: nil
        }
    }

    static let source = """
        (() => {
          const textTypes = new Set(["text", "search", "email", "url", "tel", "password", "number"]);
          const deepActive = () => {
            let element = document.activeElement;
            while (element && element.shadowRoot && element.shadowRoot.activeElement) {
              element = element.shadowRoot.activeElement;
            }
            return element;
          };
          const editable = (element) => {
            if (!element || element.nodeType !== 1) return false;
            if (element.isContentEditable) return true;
            if (element.disabled || element.readOnly) return false;
            if (element.tagName === "TEXTAREA") return true;
            return element.tagName === "INPUT" && textTypes.has(String(element.type || "text").toLowerCase());
          };
          const post = (state) => window.webkit.messageHandlers.\(handlerName).postMessage(state);
          // The elements under the last real tap. Only a field that the tap was on counts, so a page that moves
          // the focus to a hidden field after a tap on another element gets no keyboard.
          let tapPath = [];
          const tapped = (element) => editable(element) && tapPath.includes(element);
          let inside = false;
          const report = () => {
            const now = tapped(deepActive());
            if (now !== inside) {
              inside = now;
              post(now ? "in" : "out");
            }
          };
          document.addEventListener("focusin", report, true);
          document.addEventListener("focusout", () => setTimeout(report, 0), true);
          // A tap on a field that has the focus already gives no focusin, so each real tap calculates the state
          // again. A field can keep the focus after typing mode ends, so the old state does not count.
          document.addEventListener("pointerdown", (event) => {
            if (!event.isTrusted) return;
            tapPath = event.composedPath();
            setTimeout(() => {
              if (tapped(deepActive())) {
                inside = true;
                post("in");
              } else {
                report();
              }
            }, 0);
          }, true);
        })();
        """

    @MainActor static func install(in controller: WKUserContentController, handler: any WKScriptMessageHandler) {
        controller.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        controller.add(handler, contentWorld: world, name: handlerName)
    }

    @MainActor static func uninstall(from controller: WKUserContentController) {
        controller.removeScriptMessageHandler(forName: handlerName, contentWorld: world)
        controller.removeAllUserScripts()
    }
}
