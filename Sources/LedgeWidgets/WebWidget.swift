import AppKit
import CryptoKit
import LedgeCore
import os
import SwiftUI
import WebKit

public enum WebWidget: BuiltInWidget {
    public static let type = "core.web"
    public static let displayName = "Web page"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 2))
    /// A new web view loads the page again and stops its media, so the view lives on while another page shows.
    public static let keepsLoaded = true

    static let refreshRange: ClosedRange<Double> = 5...86_400
    static let zoomRange: ClosedRange<Double> = 0.25...4
    /// After this time with no user input, a tile that is on another site goes back to the config URL.
    static let returnHomeIdleSeconds: TimeInterval = 120

    public struct Config: Decodable, Sendable, Equatable {
        public var url: URL
        /// When present, the widget loads `url` again at this interval, in seconds.
        public var refreshSeconds: Double?
        public var zoom: Double
        /// When true, the page can start media with no tap.
        public var autoplay: Bool
        /// When true, the tile keeps cookies and site data across restarts, in a store of its own.
        public var keepData: Bool
        /// When true, a tap on a text field of the page starts typing mode: the dashboard takes the keyboard.
        public var keyboard: Bool
        /// When true, a sideways gesture on the tile scrolls the page sideways and does not change the dashboard page.
        public var sideScroll: Bool

        public init(
            url: URL, refreshSeconds: Double? = nil, zoom: Double = 1, autoplay: Bool = false, keepData: Bool = false,
            keyboard: Bool = false, sideScroll: Bool = false
        ) {
            self.url = url
            self.refreshSeconds = refreshSeconds
            self.zoom = zoom
            self.autoplay = autoplay
            self.keepData = keepData
            self.keyboard = keyboard
            self.sideScroll = sideScroll
        }

        private enum Key: String, CodingKey { case url, refreshSeconds, zoom, autoplay, keepData, keyboard, sideScroll }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            // The description never contains the URL, because the error tile and the logs show it.
            let text = try c.decode(String.self, forKey: .url)
            guard let url = URL(string: text), WebWidget.isLoadableConfigURL(url) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .url, in: c, debugDescription: "url needs the scheme https, http or file, and a host for the web")
            }
            self.url = url
            refreshSeconds = try c.decodeIfPresent(Double.self, forKey: .refreshSeconds)
            if let seconds = refreshSeconds, !WebWidget.refreshRange.contains(seconds) {
                throw DecodingError.dataCorruptedError(
                    forKey: .refreshSeconds, in: c, debugDescription: "refreshSeconds must be from 5 to 86400")
            }
            zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
            guard WebWidget.zoomRange.contains(zoom) else {
                throw DecodingError.dataCorruptedError(forKey: .zoom, in: c, debugDescription: "zoom must be from 0.25 to 4")
            }
            autoplay = try c.decodeIfPresent(Bool.self, forKey: .autoplay) ?? false
            keepData = try c.decodeIfPresent(Bool.self, forKey: .keepData) ?? false
            keyboard = try c.decodeIfPresent(Bool.self, forKey: .keyboard) ?? false
            sideScroll = try c.decodeIfPresent(Bool.self, forKey: .sideScroll) ?? false
        }
    }

    enum DataStoreChoice: Hashable {
        case nonPersistent
        case persistent(UUID)
    }

    /// Never change this value: each change gives each `keepData` tile a new, empty store.
    static let storeNamespace = UUID(uuidString: "d0c4ac09-b3c8-4c76-99e1-f5a39680c30e")!

    /// A version 5 UUID (RFC 4122): SHA-1 of the namespace bytes and the UTF-8 name.
    static func nameBasedUUID(namespace: UUID, name: String) -> UUID {
        var hash = Insecure.SHA1()
        withUnsafeBytes(of: namespace.uuid) { hash.update(bufferPointer: $0) }
        hash.update(data: Data(name.utf8))
        var bytes = Array(hash.finalize().prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// The same widget id gives the same store after a restart, and two ids never share a store.
    static func storeUUID(widgetID: String) -> UUID {
        nameBasedUUID(namespace: storeNamespace, name: widgetID)
    }

    static func dataStore(config: Config, widgetID: String) -> DataStoreChoice {
        config.keepData ? .persistent(storeUUID(widgetID: widgetID)) : .nonPersistent
    }

    /// A music player must start the next song or the song after an ad with no tap, so it needs `[]`.
    static func mediaTypesRequiringUserAction(autoplay: Bool) -> WKAudiovisualMediaTypes {
        autoplay ? [] : .all
    }

    static let fallbackSafariVersion = "18.0"
    /// The WebKit build number that Safari sends in its user agent; it stays fixed for each macOS release line.
    static let safariWebKitBuild = "605.1.15"

    /// The part that WebKit adds to the user agent. Sites such as YouTube Music look for `Version/x Safari/y`.
    /// The version comes from a file on disk, so only digits and dots pass; a bad value gives the fallback.
    static func applicationName(safariVersion: String?) -> String {
        let valid =
            safariVersion.map { text in
                text.utf8.count <= 16 && text.utf8.contains { (0x30...0x39).contains($0) }
                    && text.utf8.allSatisfy { (0x30...0x39).contains($0) || $0 == 0x2E }
            } ?? false
        return "Version/\(valid ? safariVersion! : fallbackSafariVersion) Safari/\(safariWebKitBuild)"
    }

    /// Read once for the process, not for each tile.
    static let userAgentApplicationName: String = {
        let info = Bundle(path: "/Applications/Safari.app")?.infoDictionary
        return applicationName(safariVersion: info?["CFBundleShortVersionString"] as? String)
    }()

    /// The configuration of each tile page. The typing script needs the coordinator, so the tile adds it after.
    @MainActor static func pageConfiguration(config: Config, store: DataStoreChoice) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // `.default()` is never used: it is shared, so one tile could give its data to another.
        configuration.websiteDataStore =
            switch store {
            case .nonPersistent: .nonPersistent()
            case .persistent(let id): WKWebsiteDataStore(forIdentifier: id)
            }
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = mediaTypesRequiringUserAction(autoplay: config.autoplay)
        configuration.applicationNameForUserAgent = userAgentApplicationName
        WebScrollbars.install(in: configuration.userContentController)
        return configuration
    }

    enum NavigationKind {
        case mainFrame, subframe, newWindow
    }

    static func isLoadableConfigURL(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https", "http":
            guard let host = url.host(percentEncoded: false) else { return false }
            return !host.isEmpty
        case "file":
            return isLocalFile(url) && url.path(percentEncoded: false).count > 1
        default:
            return false
        }
    }

    /// The security boundary for page content: the delegate cancels each navigation that this rejects.
    /// `config` is the trusted URL from the layout; `url` is the target that the page asks for.
    static func allows(_ url: URL?, kind: NavigationKind, config: URL) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        switch (kind, scheme) {
        case (.newWindow, _):
            return false
        case (_, "https"), (_, "http"):
            return true
        case (_, "file"):
            return isInsideFolder(of: config, url)
        case (.subframe, "about"), (.subframe, "data"), (.subframe, "blob"):
            return true
        default:
            return false
        }
    }

    /// The web view comes back from its window with a page that loaded there, so an old failure of the tile is stale.
    static func clearsFailureOnReturn(url: URL?, isLoading: Bool) -> Bool {
        url != nil && !isLoading
    }

    /// A cancelled load, and a load that a newer navigation or the policy interrupted, are not failures.
    static func isIgnoredLoadError(_ error: NSError) -> Bool {
        (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && error.code == 102)
    }

    /// A refused main-frame navigation shows the error overlay only while the config URL loads (its first request
    /// or a redirect, type `.other` or `.reload`, or its response with no type), never for a tap on a loaded page.
    static func refusalShowsError(kind: NavigationKind, type: WKNavigationType?, homeLoadPending: Bool) -> Bool {
        guard homeLoadPending, kind == .mainFrame else { return false }
        guard let type else { return true }
        return type == .other || type == .reload
    }

    /// True when the main frame is on another site and nobody used the tile for `returnHomeIdleSeconds`.
    /// `landed` is where the last load of the config URL arrived after its redirects; its host also counts as home,
    /// so a config URL that redirects to another host does not reload in a loop.
    static func shouldReturnHome(current: URL?, config: URL, landed: URL? = nil, idleSeconds: TimeInterval) -> Bool {
        guard let current, idleSeconds >= returnHomeIdleSeconds else { return false }
        if config.isFileURL { return !isInsideFolder(of: config, current) }
        let onHome = isSameHost(current, config) || landed.map { isSameHost(current, $0) } == true
        return !onHome
    }

    /// The clock of the return to home. Times are seconds of system uptime. An input and a return both count as
    /// activity, so after a return the next one is at least `returnHomeIdleSeconds` later, also when the home load
    /// fails and the page stays off the site.
    struct HomeWatch: Equatable {
        private(set) var lastActivity: TimeInterval

        init(now: TimeInterval) {
            lastActivity = now
        }

        mutating func noteInput(at time: TimeInterval) {
            lastActivity = max(lastActivity, time)
        }

        /// True when the tile must go back to the config URL now.
        mutating func tick(now: TimeInterval, current: URL?, config: URL, landed: URL?) -> Bool {
            guard
                WebWidget.shouldReturnHome(
                    current: current, config: config, landed: landed, idleSeconds: now - lastActivity)
            else { return false }
            lastActivity = now
            return true
        }
    }

    /// True when an event is in the window of a web view that shows, and inside its bounds. `point` is in view
    /// coordinates. The web view of a page that does not show is hidden, at the same place as the tiles that show.
    static func countsAsInput(
        eventWindowNumber: Int, viewWindowNumber: Int?, point: CGPoint, bounds: CGRect, viewHidden: Bool
    ) -> Bool {
        guard !viewHidden, let viewWindowNumber, eventWindowNumber == viewWindowNumber else { return false }
        return bounds.contains(point)
    }

    private static func isSameHost(_ a: URL, _ b: URL) -> Bool {
        guard let first = a.host(percentEncoded: false)?.lowercased(), !first.isEmpty,
            let second = b.host(percentEncoded: false)?.lowercased()
        else { return false }
        return first == second
    }

    /// True when `target` is a local file URL under the folder of the file URL `config`.
    private static func isInsideFolder(of config: URL, _ target: URL) -> Bool {
        guard isLocalFile(config), isLocalFile(target),
            let folder = canonicalPath(config.deletingLastPathComponent()),
            let path = canonicalPath(target)
        else { return false }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix)
    }

    /// A file URL with no host, or the host `localhost`.
    private static func isLocalFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let host = url.host(percentEncoded: false) ?? ""
        return host.isEmpty || host.lowercased() == "localhost"
    }

    /// The decoded path with `.` and `..` removed, then with symbolic links resolved, so a link inside the folder
    /// that points outside it does not pass. A path that is not absolute gives nil, because `URL(filePath:)`
    /// would resolve it against the current folder.
    static func canonicalPath(_ url: URL) -> String? {
        let raw = url.path(percentEncoded: false)
        guard raw.hasPrefix("/") else { return nil }
        return URL(filePath: raw).standardized.resolvingSymlinksInPath().path(percentEncoded: false)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        WebTile(
            config: config, widgetID: context.instanceID,
            store: dataStore(config: config, widgetID: context.instanceID), unit: context.metrics.unit)
    }

    static let offText = "Web pages are off in private mode."

    /// The same type, size rule and config check, but a tile with `offText` and no web view: it loads no page.
    public static var offDescriptor: WidgetDescriptor {
        WidgetDescriptor(
            type: type, displayName: displayName, sizeRule: sizeRule,
            checkConfig: { _ = try $0.decode(Config.self) }
        ) { context in
            _ = try context.config.decode(Config.self)
            return AnyView(
                PlaceholderText(text: offText, unit: context.metrics.unit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tileBackground(unit: context.metrics.unit))
        }
    }
}

// Same subsystem and category as `LedgeLog.layout`, which lives in LedgeServices and is not a dependency here.
private let layoutLog = Logger(subsystem: "io.github.alanjose10.Ledge", category: "layout")

private struct WebTile: View {
    let config: WebWidget.Config
    let widgetID: String
    let store: WebWidget.DataStoreChoice
    let unit: CGFloat

    @State private var failed = false
    @State private var retryToken = 0
    /// The identity of this tile in `WebTyping`. The panel and the simulator show the same widget id.
    @State private var typingToken = WebTyping.shared.newToken()
    @State private var slot = WebTileSlot()

    private struct ViewKey: Hashable {
        let store: WebWidget.DataStoreChoice
        let keyboard: Bool
    }

    var body: some View {
        WebPageView(
            config: config, widgetID: widgetID, store: store, failed: $failed, retryToken: retryToken,
            typingToken: typingToken, slot: slot
        )
            // A web view cannot change its data store or its scripts, so a change of either needs a new view.
            .id(ViewKey(store: store, keyboard: config.keyboard))
            .allowsHitTesting(!failed && !slot.inWindow)
            .overlay {
                if slot.inWindow {
                    inWindow
                } else if failed {
                    unavailable
                }
            }
            .clipShape(WidgetTheme.tileShape(unit: unit))
            .overlay {
                if WebTyping.shared.activeToken == typingToken { typingMark }
            }
            .tileBackground(unit: unit)
    }

    /// The live page is in the "Open Web Tile" window. A tap closes the window and brings the page back.
    private var inWindow: some View {
        Button {
            slot.live?.tapOnTile()
        } label: {
            VStack(spacing: 12 * unit) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 40 * unit, weight: .medium))
                Text("In a window · tap to bring back")
                    .font(.system(size: 24 * unit, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(WidgetTheme.secondary)
            .padding(WidgetTheme.padding * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WidgetTheme.tileColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("In a window. Tap to bring the page back into the tile.")
    }

    /// The owner must always see that the keyboard goes to the dashboard.
    private var typingMark: some View {
        ZStack(alignment: .topTrailing) {
            WidgetTheme.tileShape(unit: unit)
                .strokeBorder(WidgetTheme.highlight, lineWidth: 4 * unit)
            Image(systemName: "keyboard")
                .font(.system(size: 20 * unit, weight: .semibold))
                .foregroundStyle(WidgetTheme.tileColor)
                .padding(.horizontal, 10 * unit)
                .padding(.vertical, 6 * unit)
                .background(WidgetTheme.highlight, in: Capsule())
                .padding(10 * unit)
        }
        .allowsHitTesting(false)
        .accessibilityLabel("Typing mode: the keyboard goes to this tile")
    }

    private var unavailable: some View {
        VStack(spacing: 12 * unit) {
            Text("Page not available")
                .font(.system(size: 24 * unit, weight: .medium))
                .foregroundStyle(WidgetTheme.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .multilineTextAlignment(.center)
            Button {
                retryToken += 1
            } label: {
                Text("Retry")
                    .font(.system(size: 22 * unit, weight: .semibold))
                    .foregroundStyle(WidgetTheme.primary)
                    .padding(.horizontal, 24 * unit)
                    .padding(.vertical, 10 * unit)
                    .background(WidgetTheme.fill, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WidgetTheme.tileColor)
    }
}

private final class WidgetWebView: WKWebView {
    /// The panel is never key, so without this the first click on the page would only try to focus the panel.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The default menu has Share, Services and Look Up, which give text that the page chose to other apps.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeAllItems()
    }
}

private struct WebPageView: NSViewRepresentable {
    let config: WebWidget.Config
    let widgetID: String
    let store: WebWidget.DataStoreChoice
    let failed: Binding<Bool>
    let retryToken: Int
    let typingToken: Int
    let slot: WebTileSlot

    func makeCoordinator() -> WebPageCoordinator {
        WebPageCoordinator(config: config, failed: failed, retryToken: retryToken, typingToken: typingToken)
    }

    func makeNSView(context: Context) -> WebTileContainer {
        let configuration = WebWidget.pageConfiguration(config: config, store: store)
        if config.keyboard {
            WebTypingScript.install(in: configuration.userContentController, handler: context.coordinator)
            context.coordinator.typingScriptInstalled = true
        }
        let view = WidgetWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.pageZoom = config.zoom
        view.allowsBackForwardNavigationGestures = false
        view.allowsMagnification = false
        view.allowsLinkPreview = false
        let container = WebTileContainer()
        container.tileShown = context.environment.tileIsShown
        container.put(view)
        context.coordinator.webView = view
        context.coordinator.loadConfigURL()
        context.coordinator.startRefresh()
        context.coordinator.startHomeWatch()
        context.coordinator.startInputMonitor()
        if config.keyboard { WebTyping.shared.register(context.coordinator.typingToken, view: view) }
        if let owners = context.environment.liveWebTiles {
            let live = LiveWebTile(
                widgetID: widgetID, url: config.url, zoom: config.zoom, webView: view, container: container,
                side: context.coordinator, owners: owners, slot: slot)
            context.coordinator.live = live
            owners.register(live)
        }
        return container
    }

    func updateNSView(_ container: WebTileContainer, context: Context) {
        let coordinator = context.coordinator
        coordinator.failed = failed
        // AppKit then leaves the view out of hit tests and accessibility, and WebKit treats it as a background tab.
        container.tileShown = context.environment.tileIsShown
        // The end of typing mode changes observed state, so it waits until this view update is over.
        if !container.tileShown, WebTyping.shared.activeToken == coordinator.typingToken {
            let token = coordinator.typingToken
            Task { @MainActor in WebTyping.shared.pageChanged(token) }
        }
        // The grid keys each tile by its config, so a config change gives a new tile and a new live web view.
        // This path is for a direct use of the view, and a moved view does not change.
        if coordinator.config != config, coordinator.live?.isInWindow != true {
            coordinator.config = config
            coordinator.retryToken = retryToken
            coordinator.landed = nil
            coordinator.webView?.pageZoom = config.zoom
            coordinator.loadConfigURL()
            coordinator.startRefresh()
        } else if coordinator.retryToken != retryToken {
            coordinator.retryToken = retryToken
            if coordinator.live?.isInWindow != true { coordinator.loadConfigURL() }
        }
    }

    static func dismantleNSView(_ container: WebTileContainer, coordinator: WebPageCoordinator) {
        coordinator.stop()
        guard let view = coordinator.webView else { return }
        // A view in the window has no tile container, so the live tile drops it and closes the window.
        coordinator.live?.drop()
        coordinator.live = nil
        let token = coordinator.typingToken
        Task { @MainActor in WebTyping.shared.unregister(token, view: view) }
        if coordinator.typingScriptInstalled {
            WebTypingScript.uninstall(from: view.configuration.userContentController)
        }
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.removeFromSuperview()
    }
}

/// Every page request that could open a window, show a system panel or leave the policy gets the "no" answer at once.
@MainActor private final class WebPageCoordinator: NSObject, LiveWebTileSide, WKScriptMessageHandler {
    var config: WebWidget.Config
    var failed: Binding<Bool>
    var retryToken: Int
    let typingToken: Int
    /// While the view is in the window, `live` holds it.
    weak var webView: WidgetWebView?
    /// True when the view has the typing script, so only that view removes the scripts of its controller.
    var typingScriptInstalled = false
    /// Nil in the simulator, which has no live web views.
    var live: LiveWebTile?
    /// True while the live web view is in the "Open Web Tile" window.
    private var inWindow = false
    /// Where the last load of the config URL arrived, after its redirects.
    var landed: URL?
    /// The load of the config URL until it commits, fails or the policy refuses it.
    private var pendingHome: WKNavigation?
    private var refreshTask: Task<Void, Never>?
    private var homeWatchTask: Task<Void, Never>?
    private var homeWatch = WebWidget.HomeWatch(now: WebPageCoordinator.uptime)
    /// The local event monitor; it holds the coordinator weakly.
    private var inputMonitor: Any?
    private static let homeCheckSeconds: Double = 5
    // WebKit draws the page in its own subviews, so an override in `WidgetWebView` can miss an event;
    // a local monitor sees each event of the app before hit testing.
    private static let inputEvents: NSEvent.EventTypeMask = [
        .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDown, .scrollWheel, .magnify, .swipe,
        .directTouch,
    ]

    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(config: WebWidget.Config, failed: Binding<Bool>, retryToken: Int, typingToken: Int) {
        self.config = config
        self.failed = failed
        self.retryToken = retryToken
        self.typingToken = typingToken
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // In the window, typing is normal key-window typing, so the focus of a field starts no typing mode.
        guard !inWindow, message.frameInfo.isMainFrame, message.webView === webView,
            let inside = WebTypingScript.isInside(message.body)
        else { return }
        WebTyping.shared.focusChanged(typingToken, inside: inside)
    }

    /// Always the config URL, not the current URL, so a page cannot keep the tile on a different site.
    func loadConfigURL() {
        guard let webView else { return }
        let url = config.url
        if url.isFileURL {
            pendingHome = webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            pendingHome = webView.load(URLRequest(url: url))
        }
    }

    func startRefresh() {
        stopRefresh()
        guard let seconds = config.refreshSeconds else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { return }
                self.loadConfigURL()
            }
        }
    }

    private func stopRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func startHomeWatch() {
        homeWatchTask?.cancel()
        homeWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.homeCheckSeconds))
                guard !Task.isCancelled, let self else { return }
                self.returnHomeIfIdle()
            }
        }
    }

    func startInputMonitor() {
        guard inputMonitor == nil else { return }
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.inputEvents) { [weak self] event in
            MainActor.assumeIsolated { self?.noteInputIfInside(event) }
            return event
        }
    }

    // MARK: LiveWebTileSide

    func willMoveToWindow() {
        inWindow = true
        stopRefresh()
        homeWatchTask?.cancel()
        homeWatchTask = nil
        // This also ends typing mode of the tile, if it is on.
        if config.keyboard, let webView { WebTyping.shared.unregister(typingToken, view: webView) }
    }

    func didMoveToTile() {
        inWindow = false
        // The window did its own loads, so no load of the config URL is pending, and the idle time starts now.
        pendingHome = nil
        homeWatch.noteInput(at: Self.uptime)
        if let webView, WebWidget.clearsFailureOnReturn(url: webView.url, isLoading: webView.isLoading) {
            setFailed(false)
        }
        startRefresh()
        startHomeWatch()
        if config.keyboard, let webView { WebTyping.shared.register(typingToken, view: webView) }
    }

    /// Stops the timers and removes the event monitor.
    func stop() {
        stopRefresh()
        homeWatchTask?.cancel()
        homeWatchTask = nil
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        inputMonitor = nil
    }

    private func noteInputIfInside(_ event: NSEvent) {
        guard !inWindow, let webView else { return }
        let point = webView.convert(event.locationInWindow, from: nil)
        if WebWidget.countsAsInput(
            eventWindowNumber: event.windowNumber, viewWindowNumber: webView.window?.windowNumber, point: point,
            bounds: webView.bounds, viewHidden: webView.isHiddenOrHasHiddenAncestor)
        {
            homeWatch.noteInput(at: Self.uptime)
        }
    }

    // No check of `isLoading`: a page with a request that never ends would keep the tile off the site for ever.
    // `HomeWatch` counts each return as activity, so a slow home load still gets the full idle time.
    private func returnHomeIfIdle() {
        guard let webView else { return }
        if homeWatch.tick(now: Self.uptime, current: webView.url, config: config.url, landed: landed) {
            loadConfigURL()
        }
    }

    private func homeLoadRefused() {
        pendingHome = nil
        layoutLog.error("The navigation policy refused the web page of the config")
        setFailed(true)
    }

    private func setFailed(_ value: Bool) {
        if failed.wrappedValue != value { failed.wrappedValue = value }
    }

    private func loadDidFail(_ error: any Error) {
        let error = error as NSError
        guard !WebWidget.isIgnoredLoadError(error) else { return }
        layoutLog.error("A web page did not load: code \(error.code, privacy: .public)")
        setFailed(true)
    }

    // MARK: WKNavigationDelegate

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let kind: WebWidget.NavigationKind =
            switch navigationAction.targetFrame {
            case nil: .newWindow
            case let frame?: frame.isMainFrame ? .mainFrame : .subframe
            }
        let allowed =
            !navigationAction.shouldPerformDownload
            && WebWidget.allows(navigationAction.request.url, kind: kind, config: config.url)
        if !allowed,
            WebWidget.refusalShowsError(
                kind: kind, type: navigationAction.navigationType, homeLoadPending: pendingHome != nil)
        {
            homeLoadRefused()
        }
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        let allowed = navigationResponse.canShowMIMEType
        let kind: WebWidget.NavigationKind = navigationResponse.isForMainFrame ? .mainFrame : .subframe
        if !allowed, WebWidget.refusalShowsError(kind: kind, type: nil, homeLoadPending: pendingHome != nil) {
            homeLoadRefused()
        }
        decisionHandler(allowed ? .allow : .cancel)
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
        // Server trust keeps the system check; other challenges (password, client certificate) go on with no
        // credential, so no keychain or login panel can show.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // A newer navigation replaces the config load, so a later refusal is not about the config URL.
        if let navigation, navigation !== pendingHome { pendingHome = nil }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // A new document has no field with the focus.
        WebTyping.shared.pageChanged(typingToken)
        if let navigation, navigation === pendingHome {
            pendingHome = nil
            landed = webView.url
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        setFailed(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if let navigation, navigation === pendingHome { pendingHome = nil }
        loadDidFail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if let navigation, navigation === pendingHome { pendingHome = nil }
        loadDidFail(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        layoutLog.error("The web content process ended")
        setFailed(true)
    }

    // MARK: WKUIDelegate

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        completionHandler()
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        completionHandler(false)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        completionHandler(nil)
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
