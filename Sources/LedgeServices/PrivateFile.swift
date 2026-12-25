import Darwin
import Foundation

/// Writes a file that only the user can read. A reader sees the old file or the new file, never a part of one.
enum PrivateFile {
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
        var template = Array((url.path(percentEncoded: false) + ".XXXXXX").utf8CString)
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
