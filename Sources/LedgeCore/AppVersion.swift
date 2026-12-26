import Foundation

/// The version line of the menu and of `ledgectl version`.
public enum AppVersion {
    /// A release version is `MAJOR.MINOR.PATCH`, so the limit cuts only a bad value.
    public static let maxLength = 32

    /// `version` is `CFBundleShortVersionString` and `build` is `CFBundleVersion`.
    /// `scripts/make-app.sh` sets the two to the same value for a release only, so equal values mark a release.
    public static func line(version: String?, build: String?) -> String {
        guard let version = clean(version) else { return "Ledge (unknown version)" }
        return version == clean(build) ? "Ledge \(version)" : "Ledge \(version) (source build)"
    }

    /// The line for an Info.plist dictionary. A value that is not a string counts as absent.
    public static func line(info: [String: Any]?) -> String {
        line(version: info?["CFBundleShortVersionString"] as? String, build: info?["CFBundleVersion"] as? String)
    }

    /// The bundle folder of an executable in `Contents/MacOS`, or nil for an executable at any other place.
    /// The path must be absolute and must have no symlink in it, because the check reads the text only.
    public static func bundlePath(ofExecutable path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        // An absolute path starts with an empty part. Then come the bundle, `Contents`, `MacOS` and the name.
        guard parts.count >= 5, parts[0].isEmpty, !parts[parts.count - 1].isEmpty, !parts[parts.count - 4].isEmpty,
              parts[parts.count - 2].lowercased() == "macos", parts[parts.count - 3].lowercased() == "contents"
        else { return nil }
        return parts.dropLast(3).joined(separator: "/")
    }

    /// One line of text with no white space at its ends, or nil if nothing stays.
    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let words = text.unicodeScalars.split(whereSeparator: separators.contains).map { String(String.UnicodeScalarView($0)) }
        // The cut can end after a space.
        let cut = BoundedText.cut(words.joined(separator: " "), max: maxLength).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }
}
