import EdgeCore
import Foundation
import WebKit

/// One `core.web` tile with `keepData` that the user can sign in to from the menu bar item.
public struct WebSignInEntry: Sendable, Equatable {
    public let widgetID: String
    public let url: URL
    /// "<page name> · <widget id> (<host>)", with the names from the layout cut to a menu length.
    public let title: String
}

/// The sign-in window for a web tile. The panel never takes typing, so the user signs in in a separate window
/// that uses the store of the tile. After the window closes, the tile loads its page again.
public enum WebSignIn {
    public static let reloadNotification = Notification.Name("io.github.alanjose10.EdgeDashboard.webTileReload")
    static let widgetIDKey = "widgetID"
    private static let maxNameLength = 40

    /// The `core.web` tiles with `keepData` that show, in page and layout order.
    public static func entries(in layout: ValidatedLayout?) -> [WebSignInEntry] {
        guard let layout else { return [] }
        return layout.pages.flatMap { page in
            page.widgets.compactMap { widget -> WebSignInEntry? in
                guard widget.spec.type == WebWidget.type, widget.problem == nil,
                    let config = try? widget.spec.config.decode(WebWidget.Config.self), config.keepData
                else { return nil }
                let host = config.url.host(percentEncoded: false).flatMap { $0.isEmpty ? nil : $0 }
                    ?? config.url.lastPathComponent
                let title = "\(cut(page.name)) · \(cut(widget.spec.id)) (\(cut(host)))"
                return WebSignInEntry(widgetID: widget.spec.id, url: config.url, title: title)
            }
        }
    }

    private static func cut(_ text: String) -> String {
        let short = BoundedText.cut(text, max: maxNameLength)
        return short.count < text.count ? short + "…" : short
    }

    static func reloadNotification(widgetID: String) -> Notification {
        Notification(name: reloadNotification, object: nil, userInfo: [widgetIDKey: widgetID])
    }

    /// Tells the tile with this widget id to load its page again, so it reads the new cookies of its store.
    public static func postReload(widgetID: String, center: NotificationCenter = .default) {
        center.post(reloadNotification(widgetID: widgetID))
    }

    static func isReload(_ notification: Notification, for widgetID: String) -> Bool {
        notification.name == reloadNotification && notification.userInfo?[widgetIDKey] as? String == widgetID
    }

    /// The same store and user agent as the tile, so the cookies of the sign-in go to the tile.
    /// Pages can open windows here, unlike in a tile: the window delegate loads each one in the same view.
    @MainActor public static func configuration(for entry: WebSignInEntry) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: WebWidget.storeUUID(widgetID: entry.widgetID))
        configuration.applicationNameForUserAgent = WebWidget.userAgentApplicationName
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        return configuration
    }

    /// The pop-up request loads in the sign-in view when it is a web URL.
    public static func allowsPopUp(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http"
    }
}
