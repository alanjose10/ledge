import AppKit
import LedgeCore
import LedgeServices
import LedgeWidgets
import WebKit

/// The "Open Web Tile" windows, one for each widget id. The live web view of the panel tile moves into its window,
/// and back into the tile when the window closes. Unlike the panel, each window can become key, so typing works.
///
/// A touch from the Edge does not go through the window server, so macOS refuses `NSApp.activate()`, and a normal
/// window of an inactive app does not come in front of the windows of the active app. So each window is a
/// non-activating panel: it comes to the front and becomes key while the other app stays the active app.
@MainActor final class WebTileWindows: NSObject, WebTileWindowHost {
    private let tiles: LiveWebTiles
    private var controllers: [String: WebTileWindowController] = [:]
    private var titles: [String: String] = [:]

    var hasOpenWindow: Bool { tiles.hasOpenWindow }

    init(tiles: LiveWebTiles) {
        self.tiles = tiles
        super.init()
        tiles.windowHost = self
    }

    /// Closes each window as its close button does. Each live page goes back to its tile.
    func closeAll() {
        // A copy, because each close removes its controller from the dictionary.
        for controller in Array(controllers.values) {
            controller.window.close()
        }
    }

    func open(_ entry: OpenWebTileEntry) {
        guard let tile = tiles.tile(for: entry.widgetID) else {
            LedgeLog.layout.info("The web tile is not loaded in the panel, so no window opened")
            return
        }
        titles[entry.widgetID] = entry.title
        tile.open()
    }

    // MARK: WebTileWindowHost

    func showWindow(for tile: LiveWebTile) {
        let controller = WebTileWindowController(tile: tile, title: titles[tile.widgetID] ?? tile.widgetID) {
            [weak self] controller in self?.windowDidClose(controller)
        }
        controllers[tile.widgetID] = controller
        controller.show()
        LedgeLog.layout.info("A web tile moved into its window")
        Self.logState("Web tile window open", window: controller.window)
    }

    func bringWindowToFront(for tile: LiveWebTile) {
        guard let controller = controllers[tile.widgetID] else { return }
        controller.raise()
        Self.logState("Web tile window to the front", window: controller.window)
    }

    func closeWindow(for tile: LiveWebTile) {
        controllers[tile.widgetID]?.window.close()
    }

    private func windowDidClose(_ controller: WebTileWindowController) {
        let widgetID = controller.tile.widgetID
        if controllers[widgetID] === controller { controllers[widgetID] = nil }
        // Without a live window, the tile is in its tile again, or it went away.
        controller.tile.windowClosed()
        LedgeLog.layout.info("A web tile window closed")
        Self.logState("Web tile window close", window: nil)
    }

    /// The same values as the typing mode logs. With no window, `windowKey` tells if any window of the app is key.
    private static func logState(_ moment: StaticString, window: NSWindow?) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        let key = window.map(\.isKeyWindow) ?? (NSApp.keyWindow != nil)
        LedgeLog.layout.debug(
            "\(moment, privacy: .public): appActive=\(NSApp.isActive, privacy: .public) windowKey=\(key, privacy: .public) front=\(front, privacy: .private)"
        )
    }
}

/// One window with the live web view of a tile, a toolbar, and the pop-ups of its pages.
@MainActor final class WebTileWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate, WKNavigationDelegate,
    WKUIDelegate
{
    let tile: LiveWebTile
    let window: NSWindow
    private let onClose: (WebTileWindowController) -> Void
    private let address = NSTextField()
    private var backItem: NSToolbarItem?
    private var forwardItem: NSToolbarItem?
    private var observations: [NSKeyValueObservation] = []
    private var popUps: [NSWindow] = []
    private var isClosed = false
    /// For the tile web view and each pop-up view.
    private var reloads = ReloadLimiter<ObjectIdentifier>()

    private static let backID = NSToolbarItem.Identifier("back")
    private static let forwardID = NSToolbarItem.Identifier("forward")
    private static let reloadID = NSToolbarItem.Identifier("reload")
    private static let addressID = NSToolbarItem.Identifier("address")
    private static let clearID = NSToolbarItem.Identifier("clearSiteData")

    init(tile: LiveWebTile, title: String, onClose: @escaping (WebTileWindowController) -> Void) {
        self.tile = tile
        self.onClose = onClose
        window = EditKeysWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable])
        super.init()
        window.isReleasedWhenClosed = false
        window.title = title
        window.delegate = self
        window.contentMinSize = NSSize(width: 480, height: 320)
        let toolbar = NSToolbar(identifier: "WebTileWindow")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        address.placeholderString = "Address"
        address.target = self
        address.action = #selector(goToAddress(_:))
        address.lineBreakMode = .byTruncatingTail
        address.cell?.isScrollable = true
        address.cell?.wraps = false
    }

    func show() {
        let webView = tile.webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        let content = NSView()
        window.contentView = content
        webView.frame = content.bounds
        webView.autoresizingMask = [.width, .height]
        content.addSubview(webView)
        observe(webView)
        window.center()
        raise()
        window.makeFirstResponder(webView)
    }

    /// `orderFrontRegardless` works also when the app is not active. `makeKeyAndOrderFront` does not.
    func raise() {
        window.orderFrontRegardless()
        window.makeKey()
    }

    private func observe(_ webView: WKWebView) {
        observations = [
            webView.observe(\.url, options: [.initial]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateAddress() }
            },
            webView.observe(\.canGoBack, options: [.initial]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateButtons() }
            },
            webView.observe(\.canGoForward, options: [.initial]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateButtons() }
            },
        ]
    }

    private func updateAddress() {
        // Text that the user types now stays until Return.
        if let editor = address.currentEditor(), window.firstResponder === editor { return }
        address.stringValue = tile.webView.url?.absoluteString ?? ""
    }

    private func updateButtons() {
        backItem?.isEnabled = tile.webView.canGoBack
        forwardItem?.isEnabled = tile.webView.canGoForward
    }

    // MARK: Toolbar actions

    @objc private func goBack(_ sender: Any?) {
        tile.webView.goBack()
    }

    @objc private func goForward(_ sender: Any?) {
        tile.webView.goForward()
    }

    @objc private func reloadPage(_ sender: Any?) {
        tile.webView.reload()
    }

    @objc private func goToAddress(_ sender: NSTextField) {
        guard let url = WebAddress.url(typed: sender.stringValue) else {
            NSSound.beep()
            return
        }
        tile.webView.load(URLRequest(url: url))
        window.makeFirstResponder(tile.webView)
    }

    @objc private func confirmClearSiteData(_ sender: Any?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear the site data of this tile?"
        alert.informativeText =
            "This removes all cookies and site data of this tile. You are signed out of its sites. Then the tile loads its page again."
        alert.addButton(withTitle: "Clear Site Data")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.clearSiteData() }
        }
    }

    private func clearSiteData() {
        let store = tile.webView.configuration.websiteDataStore
        Task { [weak self] in
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            guard let self, !self.isClosed else { return }
            LedgeLog.layout.info("The site data of a web tile was removed")
            self.loadTileURL()
        }
    }

    private func loadTileURL() {
        let url = tile.url
        if url.isFileURL {
            tile.webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            tile.webView.load(URLRequest(url: url))
        }
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.backID, Self.forwardID, Self.reloadID, Self.addressID, Self.clearID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.autovalidates = false
        switch itemIdentifier {
        case Self.backID:
            button(item, "Back", "chevron.backward", #selector(goBack(_:)))
            backItem = item
        case Self.forwardID:
            button(item, "Forward", "chevron.forward", #selector(goForward(_:)))
            forwardItem = item
        case Self.reloadID:
            button(item, "Reload", "arrow.clockwise", #selector(reloadPage(_:)))
        case Self.addressID:
            item.label = "Address"
            address.translatesAutoresizingMaskIntoConstraints = false
            address.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true
            item.view = address
            item.visibilityPriority = .high
        case Self.clearID:
            item.label = "Clear Site Data"
            item.view = NSButton(title: "Clear Site Data", target: self, action: #selector(confirmClearSiteData(_:)))
        default:
            return nil
        }
        updateButtons()
        return item
    }

    private func button(_ item: NSToolbarItem, _ label: String, _ symbol: String, _ action: Selector) {
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isBordered = true
        item.target = self
        item.action = action
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window {
            tearDown()
        } else if let index = popUps.firstIndex(where: { $0 === closing }) {
            popUps.remove(at: index)
            closePopUpView(in: closing)
        }
    }

    private func tearDown() {
        guard !isClosed else { return }
        isClosed = true
        for popUp in popUps {
            closePopUpView(in: popUp)
            popUp.delegate = nil
            popUp.close()
        }
        popUps = []
        observations = []
        let webView = tile.webView
        if webView.navigationDelegate === self { webView.navigationDelegate = nil }
        if webView.uiDelegate === self { webView.uiDelegate = nil }
        webView.removeFromSuperview()
        window.delegate = nil
        onClose(self)
    }

    private func closePopUpView(in popUp: NSWindow) {
        guard let view = popUp.contentView as? WKWebView else { return }
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
    }

    // MARK: WKNavigationDelegate

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(OpenWebTile.windowAllows(navigationAction, config: tile.url) ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.cancel(nil)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.cancel(nil)
    }

    func webView(
        _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // As in the tile: no keychain or login panel shows.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard reloads.allowsReload(of: ObjectIdentifier(webView), at: ProcessInfo.processInfo.systemUptime) else {
            LedgeLog.layout.error("The web content process of a web tile window ended again within 10 s, so no reload")
            return
        }
        LedgeLog.layout.error("The web content process of a web tile window ended")
        webView.reload()
    }

    // MARK: WKUIDelegate

    /// A pop-up opens in a second window with the same configuration, so `window.opener` works. Google sign-in
    /// can need it.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard !isClosed, OpenWebTile.allowsPopUp(navigationAction.request.url, openPopUps: popUps.count) else {
            return nil
        }
        let popUpView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
        popUpView.navigationDelegate = self
        popUpView.uiDelegate = self
        let popUp = EditKeysWindow(contentRect: popUpView.frame, styleMask: [.titled, .closable, .resizable])
        popUp.isReleasedWhenClosed = false
        popUp.title = window.title
        popUp.contentView = popUpView
        popUp.delegate = self
        window.addChildWindow(popUp, ordered: .above)
        popUps.append(popUp)
        popUp.orderFrontRegardless()
        popUp.makeKey()
        return popUpView
    }

    /// The page called `window.close()`.
    func webViewDidClose(_ webView: WKWebView) {
        if webView === tile.webView {
            window.close()
        } else {
            popUps.first { $0.contentView === webView }?.close()
        }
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

    @available(macOS 27.0, *)
    func webView(
        _ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }
}

/// A titled window that takes the keyboard and does not activate the app, so it works when macOS refuses the
/// activation. The app is an agent app with no main menu, so no Edit menu gives the edit keys to the first responder.
/// Without the key equivalents here, Command-V cannot paste a password into a page.
final class EditKeysWindow: NSPanel {
    init(contentRect: NSRect, styleMask: NSWindow.StyleMask) {
        // The style must hold `.nonactivatingPanel` at init: a later change does not reach the window server.
        super.init(contentRect: contentRect, styleMask: styleMask.union(.nonactivatingPanel), backing: .buffered, defer: false)
        // A panel hides by default when its app is not active, and this app is almost never active.
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = false
        // Set the level last: other properties, for example `isFloatingPanel`, change it again.
        level = .normal
    }

    /// False only during a hand-back of the key status. See `TypingWindowHost.releaseKey()`.
    override var canBecomeKey: Bool { !KeyHandBack.refusesKey }

    /// The page gets Esc first. WebKit then sends a key that the page did not stop up the responder chain, and the
    /// `NSPanel` default closes the panel on Esc. Only the close button and Command-W close this window.
    override func cancelOperation(_ sender: Any?) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let action: Selector? =
            switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
            case (.command, "x"): #selector(NSText.cut(_:))
            case (.command, "c"): #selector(NSText.copy(_:))
            case (.command, "v"): #selector(NSText.paste(_:))
            case (.command, "a"): #selector(NSText.selectAll(_:))
            case (.command, "z"): Selector(("undo:"))
            case ([.command, .shift], "z"): Selector(("redo:"))
            case (.command, "w"): #selector(NSWindow.performClose(_:))
            default: nil
            }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
