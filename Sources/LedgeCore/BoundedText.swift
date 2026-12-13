/// The cut that bounds untrusted text in the hook events and the now-playing info.
package enum BoundedText {
    /// At most `max` characters and at most `4 * max` UTF-8 bytes, cut on a character boundary.
    /// The byte bound matters because one character can hold any number of combining scalars.
    package static func cut(_ text: String, max: Int) -> String {
        var end = text.startIndex
        var count = 0
        while end < text.endIndex, count < max {
            let next = text.index(after: end)
            if text.utf8.distance(from: text.startIndex, to: next) > 4 * max { break }
            end = next
            count += 1
        }
        return String(text[..<end])
    }
}
