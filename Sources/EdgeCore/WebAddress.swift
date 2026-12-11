import Foundation

/// The address field of the "Open Web Tile" window, and the text of a URL in the log.
public enum WebAddress {
    /// Longer typed text is refused.
    public static let maxTypedLength = 4096
    /// The log text is cut at this length.
    public static let maxLogLength = 200

    /// The URL for text from the address field. Text with no scheme gets `https://`.
    /// Nil for text with a space, with no host, or with a scheme other than http and https.
    public static func url(typed text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= maxTypedLength,
            !text.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) })
        else { return nil }
        let full = hasScheme(text) ? text : "https://" + text
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = url.host(percentEncoded: false), !host.isEmpty
        else { return nil }
        return url
    }

    /// True when the text starts with `scheme:`. A host with a port, as `localhost:8080`, has digits after the colon.
    private static func hasScheme(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":") else { return false }
        let name = text[..<colon]
        // RFC 3986: a letter, then letters, digits, "+", "-" and ".".
        let isLetter: (Unicode.Scalar) -> Bool = { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }
        guard let first = name.unicodeScalars.first, isLetter(first),
            name.unicodeScalars.allSatisfy({ isLetter($0) || ("0"..."9").contains($0) || "+-.".unicodeScalars.contains($0) })
        else { return false }
        let rest = text[text.index(after: colon)...]
        return !(rest.first?.isASCII == true && rest.first?.isNumber == true)
    }

    /// The scheme, the host and the path only. The query and the fragment can hold tokens, so they never show.
    /// A URL with another scheme gives only its scheme, because its body can hold page data.
    public static func logText(_ url: URL?) -> String {
        guard let url, let scheme = url.scheme?.lowercased() else { return "none" }
        let text: String
        switch scheme {
        case "https", "http", "file":
            text = "\(scheme)://\(url.host(percentEncoded: true) ?? "")\(url.path(percentEncoded: true))"
        case "about":
            text = "about:\(url.path(percentEncoded: true))"
        default:
            text = "\(scheme):"
        }
        let cut = BoundedText.cut(text, max: maxLogLength)
        return cut.count < text.count ? cut + "…" : cut
    }
}
