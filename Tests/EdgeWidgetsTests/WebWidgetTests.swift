import EdgeCore
import Foundation
import Testing
@testable import EdgeWidgets

private func config(_ json: String) throws -> WebWidget.Config {
    try JSONDecoder().decode(WebWidget.Config.self, from: Data(json.utf8))
}

private func url(_ text: String) -> URL { URL(string: text)! }

private let webConfig = url("https://example.com/x")
private let fileConfig = url("file:///Users/x/site/page.html")

@MainActor @Suite struct WebWidgetTests {
    // A web or file URL decodes, with zoom 1 and no refresh as the defaults.
    @Test func configDecodes() throws {
        let plain = try config(#"{"url":"https://example.com/x"}"#)
        #expect(plain == WebWidget.Config(url: url("https://example.com/x"), refreshSeconds: nil, zoom: 1))
        let full = try config(#"{"url":"https://example.com/x","refreshSeconds":60,"zoom":1.5}"#)
        #expect(full.refreshSeconds == 60)
        #expect(full.zoom == 1.5)
        #expect(try config(#"{"url":"HTTPS://Example.com"}"#).url == url("HTTPS://Example.com"))
        #expect(try config(#"{"url":"http://example.com"}"#).url == url("http://example.com"))
        #expect(try config(#"{"url":"file:///Users/x/page.html"}"#).url.isFileURL)
    }

    // The limits of refreshSeconds and zoom are inside the range.
    @Test func configAcceptsRangeLimits() throws {
        #expect(try config(#"{"url":"https://a.b","refreshSeconds":5}"#).refreshSeconds == 5)
        #expect(try config(#"{"url":"https://a.b","refreshSeconds":86400}"#).refreshSeconds == 86400)
        #expect(try config(#"{"url":"https://a.b","zoom":0.25}"#).zoom == 0.25)
        #expect(try config(#"{"url":"https://a.b","zoom":4}"#).zoom == 4)
    }

    // A missing or bad URL, an unsupported scheme, and a value out of range fail the decode.
    @Test func configRejects() {
        let bad = [
            #"{}"#,
            #"{"url":"example.com"}"#,
            #"{"url":"ftp://x"}"#,
            #"{"url":"javascript:alert(1)"}"#,
            #"{"url":"https://"}"#,
            #"{"url":"http://"}"#,
            #"{"url":"https://a.b","refreshSeconds":1}"#,
            #"{"url":"https://a.b","refreshSeconds":4.9}"#,
            #"{"url":"https://a.b","refreshSeconds":100000}"#,
            #"{"url":"https://a.b","zoom":0}"#,
            #"{"url":"https://a.b","zoom":0.2}"#,
            #"{"url":"https://a.b","zoom":9}"#,
            #"{"url":5}"#,
        ]
        for json in bad {
            #expect(throws: DecodingError.self, "\(json)") { try config(json) }
        }
    }

    // Review Focus 7: a web config allows web pages in the main frame and nothing else.
    @Test func navigationPolicyForWebConfig() {
        #expect(WebWidget.allows(url("https://other.example/a"), kind: .mainFrame, config: webConfig))
        #expect(WebWidget.allows(url("http://other.example/a"), kind: .mainFrame, config: webConfig))
        #expect(WebWidget.allows(url("HTTPS://other.example/a"), kind: .mainFrame, config: webConfig))
        for denied in [
            "tel:123", "mailto:a@b.c", "file:///Users/x/site/page.html", "custom://open", "javascript:alert(1)",
            "data:text/html,hi", "about:blank", "blob:https://example.com/1", "x-apple-helpviewer://x",
        ] {
            #expect(!WebWidget.allows(url(denied), kind: .mainFrame, config: webConfig), "\(denied)")
        }
        #expect(!WebWidget.allows(nil, kind: .mainFrame, config: webConfig))
    }

    // Review Focus 7: a subframe also allows about, data and blob, but not tel or file.
    @Test func navigationPolicyForSubframes() {
        for allowed in ["https://ads.example/f", "http://x.example", "about:blank", "data:text/html,hi", "blob:https://a.b/1"] {
            #expect(WebWidget.allows(url(allowed), kind: .subframe, config: webConfig), "\(allowed)")
        }
        for denied in ["tel:123", "file:///Users/x/site/page.html", "javascript:alert(1)", "mailto:a@b.c"] {
            #expect(!WebWidget.allows(url(denied), kind: .subframe, config: webConfig), "\(denied)")
        }
        #expect(!WebWidget.allows(nil, kind: .subframe, config: webConfig))
    }

    // Review Focus 7: a new window is never allowed, for any URL and any config.
    @Test func navigationPolicyForNewWindows() {
        for target in ["https://example.com/x", "http://a.b", "about:blank", "file:///Users/x/site/other.html"] {
            #expect(!WebWidget.allows(url(target), kind: .newWindow, config: webConfig), "\(target)")
            #expect(!WebWidget.allows(url(target), kind: .newWindow, config: fileConfig), "\(target)")
        }
        #expect(!WebWidget.allows(nil, kind: .newWindow, config: webConfig))
    }

    // Review Focus 7: a file config allows file URLs inside the folder of the config file only.
    @Test func navigationPolicyForFileConfig() {
        #expect(WebWidget.allows(url("file:///Users/x/site/other.html"), kind: .mainFrame, config: fileConfig))
        #expect(WebWidget.allows(url("file:///Users/x/site/sub/a.html"), kind: .mainFrame, config: fileConfig))
        #expect(WebWidget.allows(url("file:///Users/x/site/page.html"), kind: .mainFrame, config: fileConfig))
        #expect(WebWidget.allows(url("file:///Users/x/site/other.html"), kind: .subframe, config: fileConfig))
        #expect(WebWidget.allows(url("https://example.com"), kind: .mainFrame, config: fileConfig))
        for denied in [
            "file:///Users/x/site/../.ssh/id", "file:///Users/x/site/%2E%2E/.ssh/id", "file:///etc/passwd",
            "file:///Users/x/site2/a.html", "file:///Users/x/site", "file://evil.example/Users/x/site/a.html",
        ] {
            #expect(!WebWidget.allows(url(denied), kind: .mainFrame, config: fileConfig), "\(denied)")
            #expect(!WebWidget.allows(url(denied), kind: .subframe, config: fileConfig), "\(denied)")
        }
    }

    // A cancelled load and a load that WebKit interrupted are not failures; other errors are.
    @Test func ignoredLoadErrors() {
        #expect(WebWidget.isIgnoredLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        #expect(WebWidget.isIgnoredLoadError(NSError(domain: "WebKitErrorDomain", code: 102)))
        #expect(!WebWidget.isIgnoredLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)))
        #expect(!WebWidget.isIgnoredLoadError(NSError(domain: NSURLErrorDomain, code: 102)))
        #expect(!WebWidget.isIgnoredLoadError(NSError(domain: "WebKitErrorDomain", code: -999)))
    }

    // registerBuiltIns adds the web widget with a minimum size of 2×1.
    @Test func isRegistered() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let rule = registry.sizeRule(for: "core.web")
        #expect(rule?.allows(GridSize(columns: 2, rows: 1)) == true)
        #expect(rule?.allows(GridSize(columns: 8, rows: 4)) == true)
        #expect(rule?.allows(GridSize(columns: 1, rows: 1)) == false)
    }
}
