import LedgeCore
import Foundation
import WebKit

/// One `core.web` tile with `keepData` that the user can open in a window from the menu bar item.
public struct OpenWebTileEntry: Sendable, Equatable {
    public let widgetID: String
    public let url: URL
    /// "<page name> · <widget id> (<host>)", with the names from the layout cut to a menu length.
    /// A tile that the panel did not load gets " · not loaded".
    public let title: String
    /// False when the panel has no live web view for the tile. The menu entry is then disabled.
    public let isLoaded: Bool
}

/// "Open Web Tile": the live web view of a panel tile moves into a window that can take typing.
public enum OpenWebTile {
    private static let maxNameLength = 40

    /// The `core.web` tiles with `keepData` that show, in page and layout order.
    /// `loaded` holds the widget ids that have a live web view in the panel.
    public static func entries(in layout: ValidatedLayout?, loaded: Set<String>) -> [OpenWebTileEntry] {
        guard let layout else { return [] }
        return layout.pages.flatMap { page in
            page.widgets.compactMap { widget -> OpenWebTileEntry? in
                guard widget.spec.type == WebWidget.type, widget.problem == nil,
                    let config = try? widget.spec.config.decode(WebWidget.Config.self), config.keepData
                else { return nil }
                let host = config.url.host(percentEncoded: false).flatMap { $0.isEmpty ? nil : $0 }
                    ?? config.url.lastPathComponent
                let isLoaded = loaded.contains(widget.spec.id)
                let title = "\(cut(page.name)) · \(cut(widget.spec.id)) (\(cut(host)))" + (isLoaded ? "" : " · not loaded")
                return OpenWebTileEntry(widgetID: widget.spec.id, url: config.url, title: title, isLoaded: isLoaded)
            }
        }
    }

    private static func cut(_ text: String) -> String {
        let short = BoundedText.cut(text, max: maxNameLength)
        return short.count < text.count ? short + "…" : short
    }

    /// A pop-up of the window opens in a second window for a web URL. `about:blank` passes too, because a page
    /// can open an empty window and then fill it through `window.opener`.
    public static func allowsPopUp(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "about" { return isBlank(url) }
        return scheme == "https" || scheme == "http"
    }

    /// The most pop-ups of one window at a time.
    public static let maxPopUps = 4

    /// A new pop-up opens only for an allowed URL, and only while the window has fewer than `maxPopUps`.
    public static func allowsPopUp(_ url: URL?, openPopUps: Int) -> Bool {
        openPopUps < maxPopUps && allowsPopUp(url)
    }

    /// The navigation limits in the window and its pop-ups. They are the limits of the tile, except that a link
    /// can open a new window, and a main frame can be the empty page that a pop-up starts with.
    static func windowAllows(_ url: URL?, kind: WebWidget.NavigationKind, config: URL) -> Bool {
        switch kind {
        case .newWindow:
            return allowsPopUp(url)
        case .mainFrame where url.map(isBlank) == true:
            return true
        case .mainFrame, .subframe:
            return WebWidget.allows(url, kind: kind, config: config)
        }
    }

    /// The navigation policy of the window and its pop-ups. A download is always refused.
    @MainActor public static func windowAllows(_ action: WKNavigationAction, config: URL) -> Bool {
        let kind: WebWidget.NavigationKind =
            switch action.targetFrame {
            case nil: .newWindow
            case let frame?: frame.isMainFrame ? .mainFrame : .subframe
            }
        return !action.shouldPerformDownload && windowAllows(action.request.url, kind: kind, config: config)
    }

    private static func isBlank(_ url: URL) -> Bool {
        url.absoluteString.lowercased() == "about:blank"
    }
}
