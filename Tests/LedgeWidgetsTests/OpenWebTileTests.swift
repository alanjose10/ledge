import LedgeCore
import Foundation
import Testing
@testable import LedgeWidgets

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

/// The entries with each widget id loaded in the panel.
private func entries(_ layout: ValidatedLayout?) -> [OpenWebTileEntry] {
    let ids = layout.map { Set($0.pages.flatMap { $0.widgets.map(\.spec.id) }) } ?? []
    return OpenWebTile.entries(in: layout, loaded: ids)
}

@Suite struct OpenWebTileTests {
    // No layout, and web tiles without keepData or with keepData false, give no entry.
    @Test func noKeepDataTileGivesNoEntry() {
        #expect(entries(nil).isEmpty)
        let plain = layout([("Main", [web("a", url: "https://a.example"), web("b", url: "https://b.example", keepData: false)])])
        #expect(entries(plain).isEmpty)
    }

    // One keepData tile gives one entry with the page name, the widget id, the host and the url.
    @Test func oneKeepDataTileGivesOneEntry() {
        let found = entries(layout([("Music", [web("ytm", url: "https://music.youtube.com/", keepData: true)])]))
        #expect(found.count == 1)
        #expect(found.first?.widgetID == "ytm")
        #expect(found.first?.url == URL(string: "https://music.youtube.com/"))
        #expect(found.first?.title == "Music · ytm (music.youtube.com)")
        #expect(found.first?.isLoaded == true)
    }

    // keepData tiles on two pages give one entry each, in page and layout order.
    @Test func tilesOnTwoPagesGiveEntriesInOrder() {
        let found = entries(layout([
            ("Work", [web("mail", url: "https://mail.example/inbox", keepData: true), web("news", url: "https://news.example")]),
            ("Play", [web("ytm", url: "https://music.youtube.com", keepData: true)]),
        ]))
        #expect(found.map(\.title) == ["Work · mail (mail.example)", "Play · ytm (music.youtube.com)"])
    }

    // A tile that the panel did not load says so in its title, and is not loaded; the loaded tile is not changed.
    @Test func tileNotLoadedInPanelSaysSo() {
        let both = layout([("Main", [
            web("ytm", url: "https://music.youtube.com", keepData: true), web("mail", url: "https://mail.example", keepData: true),
        ])])
        let found = OpenWebTile.entries(in: both, loaded: ["ytm"])
        #expect(found.map(\.isLoaded) == [true, false])
        #expect(found.map(\.title) == ["Main · ytm (music.youtube.com)", "Main · mail (mail.example) · not loaded"])
    }

    // A widget of another type is ignored, also when its config has a url and keepData true.
    @Test func nonWebWidgetIsIgnored() {
        let config: JSONValue = .object(["url": .string("https://a.example"), "keepData": .bool(true)])
        #expect(entries(layout([("Main", [other("t", type: "core.timer", config: config)])])).isEmpty)
    }

    // A web tile with a layout problem or a config that does not decode gives no entry, because no tile shows.
    @Test func brokenWebTileIsIgnored() {
        let found = entries(layout([("Main", [
            web("off", url: "https://a.example", keepData: true, problem: .outOfBounds),
            web("bad", url: "javascript:alert(1)", keepData: true),
        ])]))
        #expect(found.isEmpty)
    }

    // The menu title cuts a very long page name and widget id from the untrusted layout.
    @Test func longNamesAreCut() throws {
        let long = String(repeating: "x", count: 5_000)
        let entry = try #require(entries(layout([(long, [web(long, url: "https://a.example", keepData: true)])])).first)
        #expect(entry.title.count < 200)
        #expect(entry.widgetID == long)
    }

    // A pop-up of the window opens only for a web URL or an empty page; a file, script or data URL does not.
    @Test func popUpAllowsOnlyWebURLsAndBlank() {
        #expect(OpenWebTile.allowsPopUp(URL(string: "https://accounts.google.com/o/oauth2")))
        #expect(OpenWebTile.allowsPopUp(URL(string: "HTTP://a.example")))
        #expect(OpenWebTile.allowsPopUp(URL(string: "about:blank")))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "about:config", "x-apple.systempreferences:"] {
            #expect(!OpenWebTile.allowsPopUp(URL(string: bad)), "\(bad)")
        }
        #expect(!OpenWebTile.allowsPopUp(nil))
    }

    // A page can open at most 4 pop-ups at a time, so a pop-up loop cannot fill the screen with windows.
    @Test func popUpCountIsCapped() {
        let url = URL(string: "https://accounts.google.com/o/oauth2")
        #expect(OpenWebTile.maxPopUps == 4)
        #expect(OpenWebTile.allowsPopUp(url, openPopUps: 3))
        #expect(!OpenWebTile.allowsPopUp(url, openPopUps: 4))
        #expect(!OpenWebTile.allowsPopUp(url, openPopUps: 1_000))
        #expect(!OpenWebTile.allowsPopUp(URL(string: "file:///etc/passwd"), openPopUps: 0))
    }

    // In the window, a link to a new window opens a pop-up for a web URL, and a pop-up can start on an empty page.
    @Test func windowAllowsNewWindowsAndBlankMainFrame() throws {
        let config = try #require(URL(string: "https://music.youtube.com"))
        #expect(OpenWebTile.windowAllows(URL(string: "https://accounts.google.com/x"), kind: .newWindow, config: config))
        #expect(OpenWebTile.windowAllows(URL(string: "about:blank"), kind: .mainFrame, config: config))
        #expect(!OpenWebTile.windowAllows(URL(string: "javascript:alert(1)"), kind: .newWindow, config: config))
        #expect(!WebWidget.allows(URL(string: "https://accounts.google.com/x"), kind: .newWindow, config: config))
    }

    // In the window, the main frame keeps the limits of the tile: no file outside the folder, no script or data URL.
    @Test func windowKeepsTileLimitsForFrames() throws {
        let config = try #require(URL(string: "https://music.youtube.com"))
        #expect(OpenWebTile.windowAllows(URL(string: "https://a.example"), kind: .mainFrame, config: config))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "about:config"] {
            #expect(!OpenWebTile.windowAllows(URL(string: bad), kind: .mainFrame, config: config), "\(bad)")
        }
        #expect(!OpenWebTile.windowAllows(nil, kind: .mainFrame, config: config))
        #expect(OpenWebTile.windowAllows(URL(string: "about:blank"), kind: .subframe, config: config))
    }
}
