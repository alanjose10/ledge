import WebKit

/// Hides the scroll bars of each web tile page and of its embedded frames. Scrolling still works.
/// macOS shows legacy scroll bars at all times when a mouse is connected, and they look bad on the panel.
enum WebScrollbars {
    /// `!important` wins over the scroll bar styles of the page itself.
    static let css = "::-webkit-scrollbar { display: none !important; } * { scrollbar-width: none !important; }"

    /// At document start the document can have no root element yet, so the script waits for one.
    static let source = """
        (() => {
          const style = document.createElement("style");
          style.textContent = \(jsonString(css));
          const add = () => {
            const parent = document.head || document.documentElement;
            if (!parent) return false;
            parent.appendChild(style);
            return true;
          };
          if (add()) return;
          const retry = () => {
            if (style.isConnected || add()) {
              document.removeEventListener("readystatechange", retry);
              document.removeEventListener("DOMContentLoaded", retry);
            }
          };
          document.addEventListener("readystatechange", retry);
          document.addEventListener("DOMContentLoaded", retry);
        })();
        """

    /// The client world keeps the script out of reach of the page. The style element is in the shared DOM.
    @MainActor static func install(in controller: WKUserContentController) {
        controller.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
    }

    private static func jsonString(_ text: String) -> String {
        let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
