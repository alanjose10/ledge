import Foundation

/// The one place that makes the config folder, for the layout store and the state service.
public enum ConfigFolder {
    /// Makes the folder if it is absent, and sets mode 0700 also on a folder that exists.
    public static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The umask can clear bits of the mode that createDirectory gets, and an old folder can have a wider mode.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: directory.path(percentEncoded: false))
    }
}
