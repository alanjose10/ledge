import AppKit
import LedgeCore
import Foundation
import Testing
import WebKit
@testable import LedgeWidgets

/// Records the calls of the tile owner, and holds the web view as a window would.
@MainActor private final class FakeWindowHost: WebTileWindowHost {
    var calls: [String] = []
    let windowView = NSView()

    func showWindow(for tile: LiveWebTile) {
        calls.append("show \(tile.widgetID)")
        windowView.addSubview(tile.webView)
    }

    func bringWindowToFront(for tile: LiveWebTile) {
        calls.append("front \(tile.widgetID)")
    }

    func closeWindow(for tile: LiveWebTile) {
        calls.append("close \(tile.widgetID)")
        tile.webView.removeFromSuperview()
        tile.windowClosed()
    }
}

@MainActor private final class FakeSide: NSObject, LiveWebTileSide {
    var events: [String] = []
    func willMoveToWindow() { events.append("toWindow") }
    func didMoveToTile() { events.append("toTile") }
}

/// One live tile in a container, as the panel grid makes it. No page loads.
@MainActor private struct Fixture {
    let owners = LiveWebTiles()
    let host = FakeWindowHost()
    let side = FakeSide()
    let slot = WebTileSlot()
    let container = WebTileContainer(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let webView = WKWebView(frame: .zero)
    let tile: LiveWebTile

    init(id: String = "ytm", zoom: Double = 1.5, withHost: Bool = true) {
        if withHost { owners.windowHost = host }
        container.put(webView)
        webView.navigationDelegate = side
        webView.uiDelegate = side
        webView.pageZoom = zoom
        tile = LiveWebTile(
            widgetID: id, url: URL(string: "https://music.youtube.com")!, zoom: zoom, webView: webView,
            container: container, side: side, owners: owners, slot: slot)
        owners.register(tile)
    }
}

@MainActor @Suite struct LiveWebTilesTests {
    // Checks that an open moves the same web view out of the tile into the window, at zoom 1, with the placeholder.
    @Test func openMovesTheViewToTheWindow() {
        let f = Fixture()
        #expect(f.tile.open())
        #expect(f.host.calls == ["show ytm"])
        #expect(f.webView.superview === f.host.windowView)
        #expect(f.container.subviews.isEmpty)
        #expect(f.webView.pageZoom == 1)
        #expect(f.slot.inWindow)
        #expect(f.tile.isInWindow)
        #expect(f.side.events == ["toWindow"])
    }

    // Checks that a second open only brings the window to the front.
    @Test func secondOpenBringsWindowToFront() {
        let f = Fixture()
        f.tile.open()
        #expect(f.tile.open())
        #expect(f.host.calls == ["show ytm", "front ytm"])
        #expect(f.side.events == ["toWindow"])
    }

    // Checks that a tap on the placeholder closes the window and puts the same view back in the tile at its zoom.
    @Test func tapOnPlaceholderClosesWindowAndReturnsTheView() {
        let f = Fixture(zoom: 1.5)
        f.tile.open()
        f.slot.live?.tapOnTile()
        #expect(f.host.calls == ["show ytm", "close ytm"])
        #expect(f.webView.superview === f.container)
        #expect(f.webView.pageZoom == 1.5)
        #expect(!f.slot.inWindow)
        #expect(f.side.events == ["toWindow", "toTile"])
    }

    // Checks that a tap on a tile that has its view opens no window.
    @Test func tapOnTileWithItsViewDoesNothing() {
        let f = Fixture()
        f.slot.live?.tapOnTile()
        #expect(f.host.calls.isEmpty)
        #expect(f.webView.superview === f.container)
    }

    // Checks that the close of the window puts the same view back, with the delegates and the zoom of the tile.
    @Test func windowCloseMovesTheSameViewBack() {
        let f = Fixture(zoom: 1.5)
        f.tile.open()
        f.webView.navigationDelegate = nil
        f.webView.uiDelegate = nil
        f.webView.removeFromSuperview()
        f.tile.windowClosed()
        #expect(f.webView.superview === f.container)
        #expect(f.webView.frame == f.container.bounds)
        #expect(f.webView.navigationDelegate === f.side)
        #expect(f.webView.uiDelegate === f.side)
        #expect(f.webView.pageZoom == 1.5)
        #expect(!f.slot.inWindow)
        #expect(f.side.events == ["toWindow", "toTile"])
        #expect(f.owners.tile(for: "ytm") === f.tile)
    }

    // Checks that a view that comes back to a tile on a page that does not show stays hidden.
    @Test func viewComesBackHiddenOnHiddenPage() {
        let f = Fixture()
        f.tile.open()
        #expect(!f.webView.isHidden)
        f.container.tileShown = false
        f.tile.windowClosed()
        #expect(f.webView.isHidden)
    }

    // Checks that a new live tile with the same widget id closes the window of the old one, and the old view stays out.
    @Test func newTileWithSameIDDropsTheOld() {
        let old = Fixture()
        old.tile.open()
        let newView = WKWebView(frame: .zero)
        let newTile = LiveWebTile(
            widgetID: "ytm", url: URL(string: "https://music.youtube.com")!, zoom: 1, webView: newView,
            container: WebTileContainer(), side: FakeSide(), owners: old.owners, slot: WebTileSlot())
        old.owners.register(newTile)
        #expect(old.host.calls == ["show ytm", "close ytm"])
        #expect(old.webView.superview == nil)
        #expect(old.owners.tile(for: "ytm") === newTile)
        #expect(!old.tile.open())
    }

    // Checks that the drop of a tile in its tile closes no window, and removes only that tile from the loaded ids.
    @Test func dropInTileClosesNoWindow() {
        let f = Fixture()
        let other = LiveWebTile(
            widgetID: "mail", url: URL(string: "https://mail.example")!, zoom: 1, webView: WKWebView(frame: .zero),
            container: WebTileContainer(), side: FakeSide(), owners: f.owners, slot: WebTileSlot())
        f.owners.register(other)
        #expect(f.owners.loadedIDs == ["ytm", "mail"])
        f.tile.drop()
        #expect(f.host.calls.isEmpty)
        #expect(f.owners.loadedIDs == ["mail"])
        #expect(!f.tile.open())
    }

    // Checks that the late drop of a replaced tile does not remove the tile that replaced it.
    @Test func lateDropKeepsTheNewTile() {
        let f = Fixture()
        let newTile = LiveWebTile(
            widgetID: "ytm", url: URL(string: "https://music.youtube.com")!, zoom: 1, webView: WKWebView(frame: .zero),
            container: WebTileContainer(), side: FakeSide(), owners: f.owners, slot: WebTileSlot())
        f.owners.register(newTile)
        f.tile.drop()
        #expect(f.owners.tile(for: "ytm") === newTile)
    }

    // Checks that with no window host, an open moves nothing.
    @Test func openWithoutHostMovesNothing() {
        let f = Fixture(withHost: false)
        #expect(!f.tile.open())
        #expect(f.webView.superview === f.container)
        #expect(!f.slot.inWindow)
        #expect(f.side.events.isEmpty)
    }

    // Checks that the registry knows about an open window, up to its close.
    @Test func hasOpenWindowFollowsTheWindow() {
        let f = Fixture()
        #expect(!f.owners.hasOpenWindow)
        f.tile.open()
        #expect(f.owners.hasOpenWindow)
        f.tile.windowClosed()
        #expect(!f.owners.hasOpenWindow)
    }
}
