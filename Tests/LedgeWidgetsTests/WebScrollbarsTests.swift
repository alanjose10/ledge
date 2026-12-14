import Foundation
import Testing
import WebKit
@testable import LedgeWidgets

/// Gives the result of the first main-frame navigation, or `false` when the time limit ends first.
@MainActor private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?

    func wait(limit: Duration) async -> Bool {
        if let result { return result }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                self.finish(false)
            }
        }
    }

    private func finish(_ value: Bool) {
        guard result == nil else { return }
        result = value
        continuation?.resume(returning: value)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) { finish(false) }
}

/// A scrollable box with its own `thin` scroll bar style, in the page and in an embedded frame.
private let scrollPage = """
    <!doctype html><html><head><style>
    #box { width: 100px; height: 100px; overflow: scroll; scrollbar-width: thin; }
    #wide { width: 1000px; height: 1000px; }
    </style></head><body>
    <div id="box"><div id="wide"></div></div>
    <iframe srcdoc='<style>#box { width: 100px; height: 100px; overflow: scroll; scrollbar-width: thin; }
    #wide { width: 1000px; height: 1000px; }</style><div id="box"><div id="wide"></div></div>'></iframe>
    </body></html>
    """

@MainActor @Suite struct WebScrollbarsTests {
    // A tile page hides the scroll bars of a scrollable box in the page and in an embedded frame.
    @Test func tilePageHidesScrollbars() async throws {
        let tileConfig = WebWidget.Config(url: URL(string: "https://example.com")!)
        let view = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 400, height: 400),
            configuration: WebWidget.pageConfiguration(config: tileConfig, store: .nonPersistent))
        let waiter = LoadWaiter()
        view.navigationDelegate = waiter
        // The base URL only gives the page an origin. The page has no subresource, so nothing goes to the network.
        view.loadHTMLString(scrollPage, baseURL: URL(string: "https://ledge.invalid/"))
        let loaded = await waiter.wait(limit: .seconds(10))
        try #require(loaded, "The page did not load within 10 s.")

        let value = try await view.callAsyncJavaScript(
            """
            const frame = document.querySelector("iframe").contentDocument;
            return [
              getComputedStyle(document.getElementById("box")).scrollbarWidth,
              frame ? getComputedStyle(frame.getElementById("box")).scrollbarWidth : "no frame",
            ];
            """,
            contentWorld: .page)
        let widths = try #require(value as? [String])
        #expect(widths == ["none", "none"])
    }
}
