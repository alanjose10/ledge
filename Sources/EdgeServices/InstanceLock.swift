import Darwin
import Foundation
import Synchronization

/// One running app for each config folder: an exclusive `flock` on `instance.lock` in the folder.
///
/// The lock lives as long as the descriptor is open, so a crash frees it. The file stays after a release.
public final class InstanceLock: Sendable {
    public enum Failure: Error, Sendable, Equatable { case held, system(Int32) }

    static let fileName = "instance.lock"

    private let descriptor: Mutex<Int32?>

    private init(descriptor: Int32) {
        self.descriptor = Mutex(descriptor)
    }

    deinit { release() }

    /// Throws `.held` if another descriptor holds the lock, also one in this process.
    /// A symlink at the lock path fails with `.system(ELOOP)`.
    public static func acquire(directory: URL) throws -> InstanceLock {
        let path = directory.appending(path: fileName, directoryHint: .notDirectory).path(percentEncoded: false)
        // O_CLOEXEC: a child process of a shell action must not inherit, and so keep, the lock.
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Failure.system(errno) }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EINTR { continue }
            close(descriptor)
            throw code == EWOULDBLOCK ? Failure.held : Failure.system(code)
        }
        return InstanceLock(descriptor: descriptor)
    }

    /// Safe from any thread; only the first call closes the descriptor.
    public func release() {
        let open = descriptor.withLock { descriptor in
            defer { descriptor = nil }
            return descriptor
        }
        if let open { close(open) }
    }
}
