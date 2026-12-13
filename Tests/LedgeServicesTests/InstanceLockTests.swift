import Darwin
import Foundation
import Testing
@testable import LedgeServices

private func lockPath(_ folder: String) -> String {
    folder + "/instance.lock"
}

private func folderURL(_ folder: String) -> URL {
    URL(filePath: folder, directoryHint: .isDirectory)
}

@Suite struct InstanceLockTests {
    // Checks that one folder gives one lock.
    @Test func secondAcquireIsHeld() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }

        let first = try InstanceLock.acquire(directory: folderURL(folder))
        defer { first.release() }
        #expect(throws: InstanceLock.Failure.held) { _ = try InstanceLock.acquire(directory: folderURL(folder)) }

        var info = stat()
        #expect(lstat(lockPath(folder), &info) == 0)
        #expect(info.st_mode & S_IFMT == S_IFREG)
        #expect(info.st_mode & 0o777 == 0o600)
    }

    // Checks that a release frees the lock.
    @Test func releaseFreesLock() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }

        let first = try InstanceLock.acquire(directory: folderURL(folder))
        first.release()
        first.release()
        let second = try InstanceLock.acquire(directory: folderURL(folder))
        defer { second.release() }

        // The release keeps the file.
        var info = stat()
        #expect(lstat(lockPath(folder), &info) == 0)
    }

    // Checks two simultaneous starts (Review Focus 8).
    @Test func raceGivesExactlyOneLock() async throws {
        for round in 0..<50 {
            let folder = try makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let directory = folderURL(folder)
            let arrived = Counter()

            // 8 tasks wait at a start barrier, then all try to take the lock. Each task returns its lock,
            // so a lock that a task got stays held until all 8 tasks ended.
            let results = await withTaskGroup(of: Result<InstanceLock, any Error>.self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        arrived.increment()
                        while arrived.value < 8 { await Task.yield() }
                        return Result { try InstanceLock.acquire(directory: directory) }
                    }
                }
                var results: [Result<InstanceLock, any Error>] = []
                for await result in group { results.append(result) }
                return results
            }

            // Exactly one task got the lock, and the other 7 got held.
            var locks: [InstanceLock] = []
            var held = 0
            for result in results {
                switch result {
                case .success(let lock): locks.append(lock)
                case .failure(let error): if (error as? InstanceLock.Failure) == .held { held += 1 }
                }
            }
            #expect(locks.count == 1, "round \(round)")
            #expect(held == 7, "round \(round)")
            for lock in locks { lock.release() }
        }
    }

    // Checks that a symlink at the lock path is refused.
    @Test func symlinkIsRefused() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let target = folder + "/target"
        let content = Data("keep".utf8)
        try content.write(to: URL(filePath: target))
        #expect(chmod(target, 0o644) == 0)
        #expect(symlink(target, lockPath(folder)) == 0)

        #expect(throws: InstanceLock.Failure.system(ELOOP)) { _ = try InstanceLock.acquire(directory: folderURL(folder)) }

        // The target keeps its content and its mode.
        #expect(try Data(contentsOf: URL(filePath: target)) == content)
        var info = stat()
        #expect(lstat(target, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o644)
    }
}
