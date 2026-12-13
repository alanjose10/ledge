import Darwin
import Foundation

/// The one place that makes the config folder, for the layout store and the state service.
public enum ConfigFolder {
    /// Makes the folder if it is absent, and sets mode 0700 also on a folder that exists.
    /// Throws if the path is a symlink or not a folder: the socket and the state file must not go elsewhere.
    public static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // O_NOFOLLOW is the lstat check with no gap before the chmod: a symlink fails with ELOOP, a file with ENOTDIR.
        let descriptor = open(directory.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw posixError(errno) }
        defer { close(descriptor) }
        // The umask can clear bits of the mode that createDirectory gets, and an old folder can have a wider mode.
        guard fchmod(descriptor, 0o700) == 0 else { throw posixError(errno) }
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
