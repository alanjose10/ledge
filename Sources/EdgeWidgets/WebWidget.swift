import AppKit
import EdgeCore
import os
import SwiftUI
import WebKit

public enum WebWidget: BuiltInWidget {
    public static let type = "core.web"
    public static let displayName = "Web page"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 2, rows: 1))

    static let refreshRange: ClosedRange<Double> = 5...86_400
    static let zoomRange: ClosedRange<Double> = 0.25...4

    public struct Config: Decodable, Sendable, Equatable {
        public var url: URL
        /// When present, the widget loads `url` again at this interval, in seconds.
        public var refreshSeconds: Double?
        public var zoom: Double

        public init(url: URL, refreshSeconds: Double? = nil, zoom: Double = 1) {
            self.url = url
            self.refreshSeconds = refreshSeconds
            self.zoom = zoom
        }

        private enum Key: String, CodingKey { case url, refreshSeconds, zoom }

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
        }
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

    /// A cancelled load, and a load that a newer navigation or the policy interrupted, are not failures.
    static func isIgnoredLoadError(_ error: NSError) -> Bool {
        (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && error.code == 102)
    }

    /// True when `target` is a local file URL under the folder of the file URL `config`.
    private static func isInsideFolder(of config: URL, _ target: URL) -> Bool {
        guard isLocalFile(config), isLocalFile(target),
            let folder = standardizedPath(config.deletingLastPathComponent()),
            let path = standardizedPath(target)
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

    /// The decoded path with `.` and `..` removed. A path that is not absolute gives nil,
    /// because `URL(filePath:)` would resolve it against the current folder.
    private static func standardizedPath(_ url: URL) -> String? {
        let raw = url.path(percentEncoded: false)
        guard raw.hasPrefix("/") else { return nil }
        return URL(filePath: raw).standardized.path(percentEncoded: false)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        WebTile(config: config, unit: context.metrics.unit)
    }
}

// Same subsystem and category as `EdgeLog.layout`, which lives in EdgeServices and is not a dependency here.
private let layoutLog = Logger(subsystem: "io.github.alanjose10.EdgeDashboard", category: "layout")

private struct WebTile: View {
    let config: WebWidget.Config
    let unit: CGFloat

    @State private var failed = false
    @State private var retryToken = 0

    var body: some View {
        WebPageView(config: config, failed: $failed, retryToken: retryToken)
            .allowsHitTesting(!failed)
            .overlay {
                if failed { unavailable }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16 * unit))
            .tileBackground(unit: unit)
    }

    private var unavailable: some View {
        VStack(spacing: 12 * unit) {
            Text("Page not available")
                .font(.system(size: 26 * unit, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .multilineTextAlignment(.center)
            Button {
                retryToken += 1
            } label: {
                Text("Retry")
                    .font(.system(size: 24 * unit, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24 * unit)
                    .padding(.vertical, 10 * unit)
                    .background(.white.opacity(0.15), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WidgetTheme.tileColor)
    }
}

/// The panel is never key, so without this the first click on the page would only try to focus the panel.
private final class WidgetWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct WebPageView: NSViewRepresentable {
    let config: WebWidget.Config
    let failed: Binding<Bool>
    let retryToken: Int

    func makeCoordinator() -> WebPageCoordinator {
        WebPageCoordinator(config: config, failed: failed, retryToken: retryToken)
    }

    func makeNSView(context: Context) -> WidgetWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WidgetWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.pageZoom = config.zoom
        view.allowsBackForwardNavigationGestures = false
        view.allowsMagnification = false
        view.allowsLinkPreview = false
        context.coordinator.webView = view
        context.coordinator.loadConfigURL()
        context.coordinator.startRefresh()
        return view
    }

    func updateNSView(_ view: WidgetWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.failed = failed
        if coordinator.config != config {
            coordinator.config = config
            coordinator.retryToken = retryToken
            view.pageZoom = config.zoom
            coordinator.loadConfigURL()
            coordinator.startRefresh()
        } else if coordinator.retryToken != retryToken {
            coordinator.retryToken = retryToken
            coordinator.loadConfigURL()
        }
    }

    static func dismantleNSView(_ view: WidgetWebView, coordinator: WebPageCoordinator) {
        coordinator.stopRefresh()
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
    }
}

/// Every page request that could open a window, show a system panel or leave the policy gets the "no" answer at once.
@MainActor private final class WebPageCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    var config: WebWidget.Config
    var failed: Binding<Bool>
    var retryToken: Int
    weak var webView: WKWebView?
    private var refreshTask: Task<Void, Never>?

    init(config: WebWidget.Config, failed: Binding<Bool>, retryToken: Int) {
        self.config = config
        self.failed = failed
        self.retryToken = retryToken
    }

    /// Always the config URL, not the current URL, so a page cannot keep the tile on a different site.
    func loadConfigURL() {
        guard let webView else { return }
        let url = config.url
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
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

    func stopRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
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
        decisionHandler(allowed ? .allow : .cancel)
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
        // Server trust keeps the system check; other challenges (password, client certificate) go on with no
        // credential, so no keychain or login panel can show.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        setFailed(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        loadDidFail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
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
