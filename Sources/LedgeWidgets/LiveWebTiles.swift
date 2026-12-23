import AppKit
import LedgeCore
import Observation
import os
import WebKit

private let liveLog = Logger(subsystem: "io.github.alanjose10.Ledge", category: "layout")

/// The window side of "Open Web Tile". LedgeShell makes the window.
@MainActor public protocol WebTileWindowHost: AnyObject {
    /// Puts `tile.webView` in a new window, sets the delegates of the window, and makes the window key.
    func showWindow(for tile: LiveWebTile)
    func bringWindowToFront(for tile: LiveWebTile)
    /// Closes the window of `tile` as its close button does. The window calls `tile.windowClosed()`, which moves
    /// the view back unless the tile went away.
    func closeWindow(for tile: LiveWebTile)
}

/// The live web views of the panel tiles, by widget id. Only the panel grid has one: the simulator grid
/// makes its own web views, and they never move.
@MainActor public final class LiveWebTiles {
    public weak var windowHost: (any WebTileWindowHost)?
    private var tiles: [String: LiveWebTile] = [:]

    public init() {}

    public func tile(for widgetID: String) -> LiveWebTile? {
        tiles[widgetID]
    }

    /// The widget ids with a live web view. The menu disables the entry of each other tile.
    public var loadedIDs: Set<String> {
        Set(tiles.keys)
    }

    /// True while a tile is in an "Open Web Tile" window.
    public var hasOpenWindow: Bool {
        tiles.values.contains(where: \.isInWindow)
    }

    /// SwiftUI can make the new view of a widget id before it removes the old one, so the old one drops here.
    func register(_ tile: LiveWebTile) {
        if let old = tiles[tile.widgetID], old !== tile { old.drop() }
        tiles[tile.widgetID] = tile
    }

    func unregister(_ tile: LiveWebTile) {
        if tiles[tile.widgetID] === tile { tiles[tile.widgetID] = nil }
    }
}

/// The tile part of a live web view: the coordinator of the tile. It is the delegate while the view is in the tile.
@MainActor protocol LiveWebTileSide: WKNavigationDelegate, WKUIDelegate {
    /// Stops the timers, the input count and typing mode of the tile: the window owns the page now.
    func willMoveToWindow()
    /// Starts them again. The page stays where the window left it.
    func didMoveToTile()
}

/// What the tile view shows. The tile reads it, and the live web view sets it.
@MainActor @Observable final class WebTileSlot {
    /// True while the web view is in the window. The tile then shows a placeholder.
    fileprivate(set) var inWindow = false
    @ObservationIgnored weak var live: LiveWebTile?
}

/// The tile view of a live web view. The web view is a subview, so it can leave for the window and come back,
/// while SwiftUI keeps this view.
final class WebTileContainer: NSView {
    /// False for a tile on a page that does not show. It hides the web view only while the view is here.
    var tileShown = true {
        didSet { applyShown() }
    }

    func applyShown() {
        for view in subviews { view.isHidden = !tileShown }
    }

    func put(_ webView: WKWebView) {
        webView.frame = bounds
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        webView.isHidden = !tileShown
    }
}

/// The one owner of the live web view of a panel tile. The tile and the window reach the view through it.
/// A web view can be in one superview only. This object moves it, and `WebTilePlacement` decides each move.
@MainActor public final class LiveWebTile {
    public let widgetID: String
    /// The config URL. "Clear Site Data" loads it after the clear.
    public let url: URL
    public let webView: WKWebView
    private let zoom: Double
    private weak var container: WebTileContainer?
    private weak var side: (any LiveWebTileSide)?
    private weak var owners: LiveWebTiles?
    private let slot: WebTileSlot
    private var placement = WebTilePlacement()

    init(
        widgetID: String, url: URL, zoom: Double, webView: WKWebView, container: WebTileContainer,
        side: any LiveWebTileSide, owners: LiveWebTiles, slot: WebTileSlot
    ) {
        self.widgetID = widgetID
        self.url = url
        self.zoom = zoom
        self.webView = webView
        self.container = container
        self.side = side
        self.owners = owners
        self.slot = slot
        slot.live = self
    }

    public var isInWindow: Bool { placement.state == .inWindow }

    /// A pick in the menu: the first moves the view into a window, a second brings the window to the front.
    /// False when the app has no window host, or the tile went away.
    @discardableResult public func open() -> Bool {
        guard let host = owners?.windowHost else { return false }
        switch placement.open() {
        case .moveToWindow:
            side?.willMoveToWindow()
            webView.removeFromSuperview()
            webView.isHidden = false
            webView.pageZoom = 1
            webView.allowsBackForwardNavigationGestures = true
            slot.inWindow = true
            host.showWindow(for: self)
        case .bringWindowToFront:
            host.bringWindowToFront(for: self)
        case .moveToTile, .closeWindow, .closeWindowForReturn, nil:
            return false
        }
        return true
    }

    /// A tap on the placeholder of the tile. The window closes, and `windowClosed` moves the view back.
    func tapOnTile() {
        let step = placement.tapOnTile()
        let hasHost = owners?.windowHost != nil
        liveLog.debug(
            "A tap on the placeholder of a web tile: step=\(String(describing: step), privacy: .public) host=\(hasHost, privacy: .public)"
        )
        if step == .closeWindowForReturn { owners?.windowHost?.closeWindow(for: self) }
    }

    /// The window closed. The same web view goes back into the tile, with the delegates and the zoom of the tile.
    public func windowClosed() {
        guard placement.windowClosed() == .moveToTile else { return }
        slot.inWindow = false
        webView.navigationDelegate = side
        webView.uiDelegate = side
        webView.pageZoom = zoom
        webView.allowsBackForwardNavigationGestures = false
        container?.put(webView)
        side?.didMoveToTile()
    }

    /// The tile went away or got a new web view. A window closes, and the view never moves again.
    func drop() {
        if placement.drop() == .closeWindow { owners?.windowHost?.closeWindow(for: self) }
        owners?.unregister(self)
    }
}
