import Darwin
import Foundation

/// Writes a file that only the user can read. A reader sees the old file or the new file, never a part of one.
enum PrivateFile {
    /// A person can keep a file such as `state.json.backup`, which has six characters after the dot.
    /// With this mark, `removeLeftovers` cannot take such a file for a temporary file.
    private static let temporaryMark = ".tmp."
    /// The count of the characters that mkostemp sets.
    private static let randomCount = 6

    /// Replaces the item at `url` with a new file of mode 0600 that holds `data`.
    /// rename(2) replaces a symlink at the path, so the bytes never go through a link.
    static func write(_ data: Data, to url: URL) throws {
        let temporary = try makeTemporary(data, for: url)
        guard rename(temporary, url.path(percentEncoded: false)) == 0 else {
            let code = errno
            unlink(temporary)
            throw posixError(code)
        }
    }

    /// Makes a file of mode 0600 in the folder of `url`, with `data` in it, and returns its path.
    static func makeTemporary(_ data: Data, for url: URL) throws -> String {
        let random = String(repeating: "X", count: randomCount)
        var template = Array((url.path(percentEncoded: false) + temporaryMark + random).utf8CString)
        // mkostemp makes the file with mode 0600, so no step is necessary after the file has its name.
        // O_CLOEXEC: a child process of a shell action must not inherit the descriptor.
        let descriptor = mkostemp(&template, O_CLOEXEC)
        guard descriptor >= 0 else { throw posixError(errno) }
        let path = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        do {
            try writeAll(data, to: descriptor)
            // Without the sync, a power loss after the rename can leave a file with no bytes.
            guard fsync(descriptor) == 0 else { throw posixError(errno) }
        } catch {
            close(descriptor)
            unlink(path)
            throw error
        }
        close(descriptor)
        return path
    }

    /// Removes each temporary file that a stop in the middle of `write` left for `url`, and returns the count.
    /// Call it only when no `write` to `url` is in work.
    @discardableResult
    static func removeLeftovers(of url: URL) -> Int {
        let folder = url.deletingLastPathComponent().path(percentEncoded: false)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return 0 }
        var removed = 0
        for name in names where isTemporaryName(name, of: url.lastPathComponent) {
            let path = folder.hasSuffix("/") ? folder + name : folder + "/" + name
            var info = stat()
            // lstat does not follow a link. A folder, a link or a pipe with such a name is not from `write`.
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            if unlink(path) == 0 { removed += 1 }
        }
        return removed
    }

    /// True for the name of the target, then the mark, then six ASCII letters or digits, as mkostemp sets them.
    private static func isTemporaryName(_ name: String, of target: String) -> Bool {
        // Bytes, because the string comparison also accepts other code points that are equal to these letters.
        let start = Array((target + temporaryMark).utf8)
        let bytes = Array(name.utf8)
        guard bytes.count == start.count + randomCount, bytes.starts(with: start) else { return false }
        return bytes[start.count...].allSatisfy { byte in
            (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
        }
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, base + offset, buffer.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    throw posixError(count < 0 ? errno : EIO)
                }
            }
        }
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
