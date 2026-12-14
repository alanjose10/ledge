import LedgeCore
import Foundation
import Testing
import WebKit
@testable import LedgeWidgets

private func config(_ json: String) throws -> WebWidget.Config {
    try JSONDecoder().decode(WebWidget.Config.self, from: Data(json.utf8))
}

private func url(_ text: String) -> URL { URL(string: text)! }

private let webConfig = url("https://example.com/x")
private let fileConfig = url("file:///Users/x/site/page.html")

/// `#expect` cannot hold a mutating call, so each tick goes through this.
private func tick(_ watch: inout WebWidget.HomeWatch, at now: TimeInterval, _ current: URL) -> Bool {
    watch.tick(now: now, current: current, config: webConfig, landed: nil)
}

@MainActor @Suite struct WebWidgetTests {
    // A valid Safari version gives the Safari part of the user agent.
    @Test func applicationNameUsesSafariVersion() {
        #expect(WebWidget.applicationName(safariVersion: "27.0.1") == "Version/27.0.1 Safari/605.1.15")
    }

    // No version gives the fixed fallback version.
    @Test func applicationNameFallsBackWithoutVersion() {
        #expect(WebWidget.applicationName(safariVersion: nil) == "Version/18.0 Safari/605.1.15")
    }

    // A value with a space, a slash, a letter, no digit or more than 16 characters gives the fallback.
    @Test func applicationNameRejectsBadVersions() {
        let fallback = WebWidget.applicationName(safariVersion: nil)
        for bad in ["27 0", "27/0", "27.0b1", "", "...", "1.2.3.4.5.6.7.8.9", "27.0\nX-Evil: 1", "٢٧.٠"] {
            #expect(WebWidget.applicationName(safariVersion: bad) == fallback, "\(bad.debugDescription)")
        }
        #expect(WebWidget.applicationName(safariVersion: "1234567890123456") != fallback)
    }

    // The autoplay field is false when absent, and true when set.
    @Test func configAutoplayDefaultsToFalse() throws {
        #expect(try config(#"{"url":"https://a.b"}"#).autoplay == false)
        #expect(try config(#"{"url":"https://a.b","autoplay":true}"#).autoplay == true)
        #expect(try config(#"{"url":"https://a.b","autoplay":false}"#).autoplay == false)
    }

    // An autoplay value of the wrong type fails the decode.
    @Test func configRejectsBadAutoplayType() {
        for json in [#"{"url":"https://a.b","autoplay":"yes"}"#, #"{"url":"https://a.b","autoplay":1}"#] {
            #expect(throws: DecodingError.self, "\(json)") { try config(json) }
        }
    }

    // Without autoplay the page needs a tap for all media. With autoplay it needs none.
    @Test func autoplayMapsToMediaPlaybackTypes() {
        #expect(WebWidget.mediaTypesRequiringUserAction(autoplay: false) == .all)
        #expect(WebWidget.mediaTypesRequiringUserAction(autoplay: true) == [])
    }

    // The keepData field is false when absent, and true when set.
    @Test func configKeepDataDefaultsToFalse() throws {
        #expect(try config(#"{"url":"https://a.b"}"#).keepData == false)
        #expect(try config(#"{"url":"https://a.b","keepData":true}"#).keepData == true)
        #expect(try config(#"{"url":"https://a.b","keepData":false}"#).keepData == false)
    }

    // A keepData value of the wrong type fails the decode.
    @Test func configRejectsBadKeepDataType() {
        for json in [#"{"url":"https://a.b","keepData":"yes"}"#, #"{"url":"https://a.b","keepData":1}"#] {
            #expect(throws: DecodingError.self, "\(json)") { try config(json) }
        }
    }

    // The keyboard field is false when absent, and true when set.
    @Test func configKeyboardDefaultsToFalse() throws {
        #expect(try config(#"{"url":"https://a.b"}"#).keyboard == false)
        #expect(try config(#"{"url":"https://a.b","keyboard":true}"#).keyboard == true)
        #expect(try config(#"{"url":"https://a.b","keyboard":false}"#).keyboard == false)
    }

    // A keyboard value of the wrong type fails the decode.
    @Test func configRejectsBadKeyboardType() {
        for json in [
            #"{"url":"https://a.b","keyboard":"yes"}"#, #"{"url":"https://a.b","keyboard":1}"#,
            #"{"url":"https://a.b","keyboard":{}}"#,
        ] {
            #expect(throws: DecodingError.self, "\(json)") { try config(json) }
        }
    }

    // The sideScroll field is false when absent, and true when set.
    @Test func configSideScrollDefaultsToFalse() throws {
        #expect(try config(#"{"url":"https://a.b"}"#).sideScroll == false)
        #expect(try config(#"{"url":"https://a.b","sideScroll":true}"#).sideScroll == true)
        #expect(try config(#"{"url":"https://a.b","sideScroll":false}"#).sideScroll == false)
    }

    // A sideScroll value of the wrong type fails the decode.
    @Test func configRejectsBadSideScrollType() {
        for json in [
            #"{"url":"https://a.b","sideScroll":"yes"}"#, #"{"url":"https://a.b","sideScroll":1}"#,
            #"{"url":"https://a.b","sideScroll":[]}"#,
        ] {
            #expect(throws: DecodingError.self, "\(json)") { try config(json) }
        }
    }

    // The name-based UUID matches the version 5 example of RFC 4122 for the DNS namespace.
    @Test func storeUUIDMatchesRFCVector() {
        let dns = UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8")!
        #expect(WebWidget.nameBasedUUID(namespace: dns, name: "www.example.com")
            == UUID(uuidString: "2ed6657d-e927-568b-95e1-2665a8aea6a2"))
    }

    // The same widget id gives the same store UUID; different ids give different ones.
    @Test func storeUUIDIsStablePerID() {
        #expect(WebWidget.storeUUID(widgetID: "music") == WebWidget.storeUUID(widgetID: "music"))
        #expect(WebWidget.storeUUID(widgetID: "music") != WebWidget.storeUUID(widgetID: "Music"))
        #expect(WebWidget.storeUUID(widgetID: "music") != WebWidget.storeUUID(widgetID: "status-page"))
        #expect(WebWidget.storeUUID(widgetID: "") != WebWidget.storeUUID(widgetID: "music"))
    }

    // A store UUID has version 5 and the RFC 4122 variant, also for an empty or long id.
    @Test func storeUUIDIsVersion5() {
        for id in ["music", "", String(repeating: "é", count: 500)] {
            let bytes = WebWidget.storeUUID(widgetID: id).uuid
            #expect(bytes.6 >> 4 == 5, "\(id)")
            #expect(bytes.8 >> 6 == 0b10, "\(id)")
        }
    }

    // Without keepData the tile has no persistent store; with keepData it has the store of its own id.
    @Test func dataStoreChoiceFollowsKeepData() throws {
        let plain = try config(#"{"url":"https://a.b"}"#)
        let kept = try config(#"{"url":"https://a.b","keepData":true}"#)
        #expect(WebWidget.dataStore(config: plain, widgetID: "music") == .nonPersistent)
        #expect(WebWidget.dataStore(config: kept, widgetID: "music") == .persistent(WebWidget.storeUUID(widgetID: "music")))
        #expect(WebWidget.dataStore(config: kept, widgetID: "news") != WebWidget.dataStore(config: kept, widgetID: "music"))
    }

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

    // The rule allows a file URL with no host or with the host `localhost`, and no other host.
    @Test func navigationPolicyForLocalhostFile() {
        #expect(WebWidget.allows(url("file://localhost/Users/x/site/other.html"), kind: .mainFrame, config: fileConfig))
        #expect(WebWidget.allows(url("file://LOCALHOST/Users/x/site/other.html"), kind: .subframe, config: fileConfig))
        #expect(!WebWidget.allows(url("file://localhost/etc/passwd"), kind: .mainFrame, config: fileConfig))
        #expect(!WebWidget.allows(url("file://other/Users/x/site/other.html"), kind: .mainFrame, config: fileConfig))
    }

    // A symbolic link inside the folder that points outside it is denied; a link to a place inside is allowed.
    @Test func navigationPolicyResolvesSymlinks() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "ew-" + UUID().uuidString).path(percentEncoded: false)
        try files.createDirectory(atPath: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(atPath: root) }
        try files.createDirectory(atPath: root + "/site/sub", withIntermediateDirectories: true)
        try files.createDirectory(atPath: root + "/outside", withIntermediateDirectories: true)
        try Data().write(to: URL(filePath: root + "/site/page.html"))
        try Data().write(to: URL(filePath: root + "/site/sub/a.html"))
        try Data().write(to: URL(filePath: root + "/outside/secret.html"))
        try files.createSymbolicLink(atPath: root + "/site/link", withDestinationPath: root + "/outside")
        try files.createSymbolicLink(atPath: root + "/site/alias", withDestinationPath: root + "/site/sub")
        let config = URL(filePath: root + "/site/page.html")

        #expect(!WebWidget.allows(URL(filePath: root + "/site/link/secret.html"), kind: .mainFrame, config: config))
        #expect(!WebWidget.allows(URL(filePath: root + "/site/link/secret.html"), kind: .subframe, config: config))
        #expect(WebWidget.allows(URL(filePath: root + "/site/alias/a.html"), kind: .mainFrame, config: config))
        #expect(WebWidget.allows(URL(filePath: root + "/site/sub/a.html"), kind: .mainFrame, config: config))
        #expect(WebWidget.canonicalPath(URL(filePath: root + "/site/link/secret.html"))
            == WebWidget.canonicalPath(URL(filePath: root + "/outside/secret.html")))
    }

    // A tile on another host goes back to the config URL only after 120 s with no input.
    @Test func returnHomeForWebConfig() {
        let other = url("https://other.example/page")
        #expect(WebWidget.shouldReturnHome(current: other, config: webConfig, idleSeconds: 120))
        #expect(!WebWidget.shouldReturnHome(current: other, config: webConfig, idleSeconds: 119))
        #expect(!WebWidget.shouldReturnHome(current: nil, config: webConfig, idleSeconds: 1000))
        #expect(WebWidget.shouldReturnHome(current: url("about:blank"), config: webConfig, idleSeconds: 1000))
    }

    // A page on the config host, in any case and on any path, is never forced back.
    @Test func returnHomeNeverForConfigHost() {
        for current in ["https://example.com/x", "https://EXAMPLE.com/other?q=1", "http://example.com/"] {
            #expect(!WebWidget.shouldReturnHome(current: url(current), config: webConfig, idleSeconds: 100_000), "\(current)")
        }
    }

    // The host where the config URL arrived after its redirects also counts as home.
    @Test func returnHomeKeepsRedirectHost() {
        let config = url("https://example.com/")
        let landed = url("https://www.example.com/")
        #expect(!WebWidget.shouldReturnHome(
            current: url("https://www.example.com/a"), config: config, landed: landed, idleSeconds: 1000))
        #expect(WebWidget.shouldReturnHome(
            current: url("https://other.example/a"), config: config, landed: landed, idleSeconds: 1000))
    }

    // For a file config, home is the folder of the config file.
    @Test func returnHomeForFileConfig() {
        #expect(!WebWidget.shouldReturnHome(
            current: url("file:///Users/x/site/other.html"), config: fileConfig, idleSeconds: 1000))
        #expect(WebWidget.shouldReturnHome(current: url("https://example.com"), config: fileConfig, idleSeconds: 1000))
        #expect(WebWidget.shouldReturnHome(current: url("file:///Users/x/other.html"), config: fileConfig, idleSeconds: 1000))
        #expect(!WebWidget.shouldReturnHome(current: url("https://example.com"), config: fileConfig, idleSeconds: 60))
    }

    // After a return whose home load fails, ticks at 5 to 115 s give no return, and the tick at 120 s gives one.
    @Test func homeWatchWaitsAfterAReturn() {
        let offSite = url("https://other.example/a")
        var watch = WebWidget.HomeWatch(now: -200)
        #expect(tick(&watch, at: 0, offSite))
        for second in stride(from: 5.0, through: 115, by: 5) {
            #expect(!tick(&watch, at: second, offSite), "\(second)")
        }
        #expect(tick(&watch, at: 120, offSite))
        #expect(!tick(&watch, at: 125, offSite))
    }

    // An input delays the return until 120 s after the input; an older input time changes nothing.
    @Test func homeWatchCountsInput() {
        let offSite = url("https://other.example/a")
        var watch = WebWidget.HomeWatch(now: 0)
        watch.noteInput(at: 50)
        watch.noteInput(at: 10)
        #expect(watch.lastActivity == 50)
        #expect(!tick(&watch, at: 120, offSite))
        #expect(!tick(&watch, at: 169, offSite))
        #expect(tick(&watch, at: 170, offSite))
    }

    // A tick on the config host never returns and does not count as activity.
    @Test func homeWatchStaysOnHome() {
        var watch = WebWidget.HomeWatch(now: 0)
        #expect(!tick(&watch, at: 10_000, url("https://example.com/y")))
        #expect(watch.lastActivity == 0)
    }

    // An event counts as input only in the window of the web view and inside its bounds.
    @Test func inputMustBeInsideTheWebView() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        #expect(WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: 7, point: CGPoint(x: 10, y: 10), bounds: bounds, viewHidden: false))
        #expect(WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: 7, point: .zero, bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: 7, point: CGPoint(x: 400, y: 10), bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: 7, point: CGPoint(x: -1, y: 10), bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: 7, point: CGPoint(x: 10, y: 250), bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(eventWindowNumber: 8, viewWindowNumber: 7, point: CGPoint(x: 10, y: 10), bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: nil, point: CGPoint(x: 10, y: 10), bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(eventWindowNumber: 7, viewWindowNumber: 7, point: .zero, bounds: .zero, viewHidden: false))
    }

    // A web view of a page that does not show is hidden, so a tap on the same spot of another page is not its input.
    @Test func inputDoesNotCountForAHiddenWebView() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        let point = CGPoint(x: 10, y: 10)
        #expect(WebWidget.countsAsInput(
            eventWindowNumber: 7, viewWindowNumber: 7, point: point, bounds: bounds, viewHidden: false))
        #expect(!WebWidget.countsAsInput(
            eventWindowNumber: 7, viewWindowNumber: 7, point: point, bounds: bounds, viewHidden: true))
    }

    // A refused main-frame load or redirect of the config URL shows the error; a refused tap does not.
    @Test func refusalShowsErrorOnlyForConfigLoad() {
        #expect(WebWidget.refusalShowsError(kind: .mainFrame, type: .other, homeLoadPending: true))
        #expect(WebWidget.refusalShowsError(kind: .mainFrame, type: .reload, homeLoadPending: true))
        #expect(WebWidget.refusalShowsError(kind: .mainFrame, type: nil, homeLoadPending: true))
        #expect(!WebWidget.refusalShowsError(kind: .mainFrame, type: .linkActivated, homeLoadPending: true))
        #expect(!WebWidget.refusalShowsError(kind: .mainFrame, type: .formSubmitted, homeLoadPending: true))
        #expect(!WebWidget.refusalShowsError(kind: .mainFrame, type: .other, homeLoadPending: false))
        #expect(!WebWidget.refusalShowsError(kind: .mainFrame, type: nil, homeLoadPending: false))
        #expect(!WebWidget.refusalShowsError(kind: .subframe, type: .other, homeLoadPending: true))
        #expect(!WebWidget.refusalShowsError(kind: .newWindow, type: .linkActivated, homeLoadPending: true))
    }

    // A cancelled load and a load that WebKit interrupted are not failures; other errors are.
    @Test func ignoredLoadErrors() {
        #expect(WebWidget.isIgnoredLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        #expect(WebWidget.isIgnoredLoadError(NSError(domain: "WebKitErrorDomain", code: 102)))
        #expect(!WebWidget.isIgnoredLoadError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)))
        #expect(!WebWidget.isIgnoredLoadError(NSError(domain: NSURLErrorDomain, code: 102)))
        #expect(!WebWidget.isIgnoredLoadError(NSError(domain: "WebKitErrorDomain", code: -999)))
    }

    // registerBuiltIns adds the web widget with a minimum size of 4×2.
    @Test func isRegistered() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let rule = registry.sizeRule(for: "core.web")
        #expect(rule?.allows(GridSize(columns: 4, rows: 2)) == true)
        #expect(rule?.allows(GridSize(columns: 16, rows: 9)) == true)
        #expect(rule?.allows(GridSize(columns: 3, rows: 2)) == false)
        #expect(rule?.allows(GridSize(columns: 4, rows: 1)) == false)
    }

    // A tile that gets back a page that the window loaded drops its old "Page not available" state.
    @Test func returnClearsFailureOnlyForLoadedPage() {
        let page = URL(string: "https://music.youtube.com/watch?v=1")
        #expect(WebWidget.clearsFailureOnReturn(url: page, isLoading: false))
        #expect(!WebWidget.clearsFailureOnReturn(url: page, isLoading: true))
        #expect(!WebWidget.clearsFailureOnReturn(url: nil, isLoading: false))
    }
}
