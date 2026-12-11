import Foundation

/// The address field of the "Open Web Tile" window.
public enum WebAddress {
    /// Longer typed text is refused.
    public static let maxTypedLength = 4096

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
}
