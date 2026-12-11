import AppKit
import EdgeServices
import EdgeWidgets
import WebKit

/// The sign-in windows for web tiles, one for each widget id. Unlike the panel, each window can become key,
/// because the user types a password in it.
@MainActor final class WebSignInWindows: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private var windows: [String: NSWindow] = [:]
    /// The app that was in front before the first window opened. It gets the keys of keystroke buttons again.
    private var previousApp: NSRunningApplication?

    func open(_ entry: WebSignInEntry) {
        if windows.isEmpty {
            let front = NSWorkspace.shared.frontmostApplication
            previousApp = front?.processIdentifier == NSRunningApplication.current.processIdentifier ? nil : front
        }
        // An agent app is not active after a menu click, so without this the window cannot take typing.
        NSApp.activate()
        if let window = windows[entry.widgetID] {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = WKWebView(frame: .zero, configuration: WebSignIn.configuration(for: entry))
        view.navigationDelegate = self
        view.uiDelegate = self
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Sign in · \(entry.title)"
        window.contentView = view
        window.delegate = self
        window.center()
        windows[entry.widgetID] = window
        view.load(URLRequest(url: entry.url))
        window.makeKeyAndOrderFront(nil)
        EdgeLog.layout.info("A sign-in window for a web tile opened")
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
            let widgetID = windows.first(where: { $0.value === window })?.key
        else { return }
        windows[widgetID] = nil
        if let view = window.contentView as? WKWebView {
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
        }
        window.delegate = nil
        WebSignIn.postReload(widgetID: widgetID)
        if windows.isEmpty { giveBackFocus() }
    }

    /// Keystroke buttons post their keys to the front app, so the dashboard must not stay in front.
    private func giveBackFocus() {
        defer { previousApp = nil }
        guard NSApp.isActive else { return }
        if let previousApp, !previousApp.isTerminated {
            NSApp.yieldActivation(to: previousApp)
            if previousApp.activate() { return }
        }
        NSApp.deactivate()
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.cancel(nil)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.cancel(nil)
    }

    // MARK: WKUIDelegate

    /// Google sign-in can open a pop-up. It loads in the same view, so no second window and no second store exist.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if WebSignIn.allowsPopUp(navigationAction.request.url) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        completionHandler(nil)
    }

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }
}
