import EdgeCore
import Foundation
import Testing
@testable import EdgeWidgets

private func web(_ id: String, url: String, keepData: Bool? = nil, problem: WidgetProblem? = nil) -> PlacedWidget {
    var config: [String: JSONValue] = ["url": .string(url)]
    if let keepData { config["keepData"] = .bool(keepData) }
    return PlacedWidget(
        spec: WidgetSpec(id: id, type: "core.web", frame: GridFrame(x: 0, y: 0, w: 2, h: 1), config: .object(config)),
        problem: problem)
}

private func other(_ id: String, type: String, config: JSONValue) -> PlacedWidget {
    PlacedWidget(spec: WidgetSpec(id: id, type: type, frame: GridFrame(x: 0, y: 0, w: 2, h: 1), config: config), problem: nil)
}

private func layout(_ pages: [(String, [PlacedWidget])]) -> ValidatedLayout {
    ValidatedLayout(grid: GridSize(columns: 12, rows: 4), pages: pages.map { ValidatedPage(name: $0.0, widgets: $0.1) })
}

private func reload(_ widgetID: Any?, name: Notification.Name = WebSignIn.reloadNotification) -> Notification {
    Notification(name: name, object: nil, userInfo: widgetID.map { [WebSignIn.widgetIDKey: $0] })
}

@Suite struct WebSignInTests {
    // No layout, and web tiles without keepData or with keepData false, give no entry.
    @Test func noKeepDataTileGivesNoEntry() {
        #expect(WebSignIn.entries(in: nil).isEmpty)
        let plain = layout([("Main", [web("a", url: "https://a.example"), web("b", url: "https://b.example", keepData: false)])])
        #expect(WebSignIn.entries(in: plain).isEmpty)
    }

    // One keepData tile gives one entry with the page name, the widget id, the host and the url.
    @Test func oneKeepDataTileGivesOneEntry() {
        let entries = WebSignIn.entries(in: layout([("Music", [web("ytm", url: "https://music.youtube.com/", keepData: true)])]))
        #expect(entries.count == 1)
        #expect(entries.first?.widgetID == "ytm")
        #expect(entries.first?.url == URL(string: "https://music.youtube.com/"))
        #expect(entries.first?.title == "Music · ytm (music.youtube.com)")
    }

    // keepData tiles on two pages give one entry each, in page and layout order.
    @Test func tilesOnTwoPagesGiveEntriesInOrder() {
        let entries = WebSignIn.entries(in: layout([
            ("Work", [web("mail", url: "https://mail.example/inbox", keepData: true), web("news", url: "https://news.example")]),
            ("Play", [web("ytm", url: "https://music.youtube.com", keepData: true)]),
        ]))
        #expect(entries.map(\.title) == ["Work · mail (mail.example)", "Play · ytm (music.youtube.com)"])
    }

    // A widget of another type is ignored, also when its config has a url and keepData true.
    @Test func nonWebWidgetIsIgnored() {
        let config: JSONValue = .object(["url": .string("https://a.example"), "keepData": .bool(true)])
        let entries = WebSignIn.entries(in: layout([("Main", [other("t", type: "core.text", config: config)])]))
        #expect(entries.isEmpty)
    }

    // A web tile with a layout problem or a config that does not decode gives no entry, because no tile shows.
    @Test func brokenWebTileIsIgnored() {
        let entries = WebSignIn.entries(in: layout([("Main", [
            web("off", url: "https://a.example", keepData: true, problem: .outOfBounds),
            web("bad", url: "javascript:alert(1)", keepData: true),
        ])]))
        #expect(entries.isEmpty)
    }

    // The menu title cuts a very long page name and widget id from the untrusted layout.
    @Test func longNamesAreCut() throws {
        let long = String(repeating: "x", count: 5_000)
        let entry = try #require(WebSignIn.entries(in: layout([(long, [web(long, url: "https://a.example", keepData: true)])])).first)
        #expect(entry.title.count < 200)
        #expect(entry.widgetID == long)
    }

    // A pop-up of the sign-in page loads only when it is a web URL; a file, script or data URL does not.
    @Test func popUpAllowsOnlyWebURLs() {
        #expect(WebSignIn.allowsPopUp(URL(string: "https://accounts.google.com/o/oauth2")))
        #expect(WebSignIn.allowsPopUp(URL(string: "HTTP://a.example")))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "about:blank", "x-apple.systempreferences:"] {
            #expect(!WebSignIn.allowsPopUp(URL(string: bad)), "\(bad)")
        }
        #expect(!WebSignIn.allowsPopUp(nil))
    }

    // A reload notification for a widget id reaches the tile with that id only.
    @Test func reloadMatchesOnlyItsWidget() {
        let note = WebSignIn.reloadNotification(widgetID: "ytm")
        #expect(WebSignIn.isReload(note, for: "ytm"))
        #expect(!WebSignIn.isReload(note, for: "other"))
        #expect(!WebSignIn.isReload(note, for: "YTM"))
    }

    // A notification with no id, an id that is not text, or another name reloads no tile.
    @Test func reloadIgnoresMalformedNotifications() {
        #expect(!WebSignIn.isReload(reload(nil), for: "ytm"))
        #expect(!WebSignIn.isReload(reload(42), for: "ytm"))
        #expect(!WebSignIn.isReload(reload("ytm", name: Notification.Name("other")), for: "ytm"))
    }

    // A post on a notification center reaches the observer of the matching id and not the observer of another id.
    @Test func postedReloadRoutesToMatchingObserver() {
        let center = NotificationCenter()
        let hits = HitBox()
        let observers = ["ytm", "news"].map { id in
            center.addObserver(forName: WebSignIn.reloadNotification, object: nil, queue: nil) { note in
                if WebSignIn.isReload(note, for: id) { hits.add(id) }
            }
        }
        WebSignIn.postReload(widgetID: "ytm", center: center)
        observers.forEach(center.removeObserver)
        #expect(hits.values == ["ytm"])
    }
}

private final class HitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var values: [String] { lock.withLock { stored } }
    func add(_ value: String) { lock.withLock { stored.append(value) } }
}
