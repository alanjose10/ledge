import Foundation
import Testing
import EdgeCore
@testable import EdgeServices

/// A valid layout with `count` pages and no widgets.
private func layoutText(pages count: Int) -> String {
    let pages = (1...count).map { #"{"name":"P\#($0)","widgets":[]}"# }.joined(separator: ",")
    return #"{"version":1,"grid":{"columns":16,"rows":4},"pages":[\#(pages)]}"#
}

private func writeAtomic(_ text: String, to url: URL) throws {
    try Data(text.utf8).write(to: url, options: .atomic)
}

private func isUnparseable(_ snapshot: LayoutSnapshot) -> Bool {
    if case .unparseable = snapshot.error { return true }
    return false
}

private func isUnreadable(_ snapshot: LayoutSnapshot) -> Bool {
    if case .unreadable = snapshot.error { return true }
    return false
}

private func writeInPlace(_ text: String, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: 0)
    try handle.write(contentsOf: Data(text.utf8))
}

/// Owns a temporary folder and a store in a subfolder that does not exist yet.
private final class Harness {
    let root: URL
    let store: LayoutStore
    private let snapshots: AsyncStream<LayoutSnapshot>
    private let continuation: AsyncStream<LayoutSnapshot>.Continuation

    init(debounce: Duration = .milliseconds(20)) throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "LayoutStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        store = LayoutStore(
            directory: root.appending(path: "EdgeDashboard", directoryHint: .isDirectory),
            debounce: debounce,
            sizeRule: { _ in .any })
        (snapshots, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    deinit {
        store.stop()
        continuation.finish()
        try? FileManager.default.removeItem(at: root)
    }

    var fileURL: URL { store.fileURL }

    func makeFolder() throws {
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: false)
    }

    func start() throws {
        let continuation = continuation
        try store.start { continuation.yield($0) }
    }

    /// Returns nil when no snapshot arrives before the timeout.
    /// A timeout cancels the pending read, and that ends the stream: use it only for the last read of a test.
    func nextSnapshot(timeout: Duration) async -> LayoutSnapshot? {
        let snapshots = snapshots
        return await withTaskGroup(of: LayoutSnapshot?.self) { group in
            group.addTask {
                var iterator = snapshots.makeAsyncIterator()
                return await iterator.next()
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    func nextSnapshot(sourceLocation: SourceLocation = #_sourceLocation) async throws -> LayoutSnapshot {
        try #require(await nextSnapshot(timeout: .seconds(2)), "No snapshot arrived in 2 s.", sourceLocation: sourceLocation)
    }

    /// Reads snapshots until one satisfies `condition`, for 2 s in total.
    /// One save can give more than one load, when its events fall on both sides of a debounce deadline.
    func snapshot(
        sourceLocation: SourceLocation = #_sourceLocation,
        where condition: @escaping @Sendable (LayoutSnapshot) -> Bool
    ) async throws -> LayoutSnapshot {
        let snapshots = snapshots
        let found = await withTaskGroup(of: LayoutSnapshot?.self) { group in
            group.addTask {
                for await snapshot in snapshots where condition(snapshot) { return snapshot }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return try #require(found, "No matching snapshot arrived in 2 s.", sourceLocation: sourceLocation)
    }
}

@Suite(.serialized) struct LayoutStoreTests {
    // Checks the first start: the folder, the default file and the first snapshot.
    @Test func firstStartWritesDefault() async throws {
        let harness = try Harness()
        try harness.start()
        let snapshot = try await harness.nextSnapshot()

        let folder = harness.fileURL.deletingLastPathComponent().path
        let mode = try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int
        #expect(mode == 0o700)
        let fileMode = try FileManager.default.attributesOfItem(atPath: harness.fileURL.path)[.posixPermissions] as? Int
        #expect(fileMode == 0o644)
        #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == DefaultLayout.json)
        #expect(snapshot.layout?.pages.count == 1)
        #expect(snapshot.error == nil)
    }

    // Checks that start sets mode 0700 on a folder that exists with mode 0755.
    @Test func existingFolderGetsMode0700() async throws {
        let harness = try Harness()
        try harness.makeFolder()
        let folder = harness.fileURL.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)

        try harness.start()
        _ = try await harness.nextSnapshot()

        let mode = try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    // Checks that an existing file is not replaced.
    @Test func existingFileIsKept() async throws {
        let harness = try Harness()
        try harness.makeFolder()
        let text = layoutText(pages: 2)
        try writeAtomic(text, to: harness.fileURL)

        try harness.start()
        let snapshot = try await harness.nextSnapshot()

        #expect(snapshot.layout?.pages.count == 2)
        #expect(snapshot.error == nil)
        #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == text)
    }

    // Checks a reload after an atomic save.
    @Test func atomicSaveReloads() async throws {
        let harness = try Harness()
        try harness.start()
        _ = try await harness.nextSnapshot()

        try writeAtomic(layoutText(pages: 2), to: harness.fileURL)
        let snapshot = try await harness.snapshot { $0.layout?.pages.count == 2 }

        #expect(snapshot.error == nil)
    }

    // Checks a reload after a save in place (no rename).
    @Test func inPlaceSaveReloads() async throws {
        let harness = try Harness()
        try harness.start()
        _ = try await harness.nextSnapshot()

        try writeInPlace(layoutText(pages: 2), to: harness.fileURL)
        #expect(try await harness.snapshot { $0.layout?.pages.count == 2 }.error == nil)

        // The atomic save replaces the inode, so the save in place after it proves that the file watch follows.
        try writeAtomic(layoutText(pages: 3), to: harness.fileURL)
        #expect(try await harness.snapshot { $0.layout?.pages.count == 3 }.error == nil)

        try writeInPlace(layoutText(pages: 1), to: harness.fileURL)
        #expect(try await harness.snapshot { $0.layout?.pages.count == 1 }.error == nil)
    }

    // Checks that a bad save keeps the last good layout.
    @Test func badSaveKeepsLastGood() async throws {
        let harness = try Harness()
        try harness.start()
        _ = try await harness.nextSnapshot()
        // Each good save has a new page count, so each wait can match only a snapshot of its own save.

        // An atomic save of text that is not JSON keeps the 1-page layout.
        try writeAtomic("{", to: harness.fileURL)
        _ = try await harness.snapshot { isUnparseable($0) && $0.layout?.pages.count == 1 }

        // A good save clears the error.
        try writeAtomic(layoutText(pages: 2), to: harness.fileURL)
        _ = try await harness.snapshot { $0.error == nil && $0.layout?.pages.count == 2 }

        // A save in place of an empty file keeps the 2-page layout.
        try writeInPlace("", to: harness.fileURL)
        _ = try await harness.snapshot { isUnparseable($0) && $0.layout?.pages.count == 2 }

        // A good save in place clears the error.
        try writeInPlace(layoutText(pages: 3), to: harness.fileURL)
        _ = try await harness.snapshot { $0.error == nil && $0.layout?.pages.count == 3 }

        // An atomic save of an empty file keeps the 3-page layout.
        try writeAtomic("", to: harness.fileURL)
        _ = try await harness.snapshot { isUnparseable($0) && $0.layout?.pages.count == 3 }

        // A good atomic save clears the error.
        try writeAtomic(layoutText(pages: 4), to: harness.fileURL)
        _ = try await harness.snapshot { $0.error == nil && $0.layout?.pages.count == 4 }
    }

    // Checks the behaviour when the file is deleted while the store runs.
    @Test func deletedFileKeepsLastGood() async throws {
        let harness = try Harness()
        try harness.start()
        _ = try await harness.nextSnapshot()

        try FileManager.default.removeItem(at: harness.fileURL)
        let snapshot = try await harness.snapshot(where: isUnreadable)

        #expect(snapshot.layout?.pages.count == 1)
        #expect(!FileManager.default.fileExists(atPath: harness.fileURL.path))
    }

    // Checks the first start with a bad file.
    @Test func firstStartWithBadFile() async throws {
        let harness = try Harness()
        try harness.makeFolder()
        try writeAtomic("nope", to: harness.fileURL)

        try harness.start()
        let snapshot = try await harness.nextSnapshot()

        #expect(snapshot.layout == nil)
        guard case .unparseable = snapshot.error else {
            Issue.record("Expected unparseable, got \(String(describing: snapshot.error))")
            return
        }
        #expect(try String(contentsOf: harness.fileURL, encoding: .utf8) == "nope")
    }

    // Checks that a write of another file in the folder, as a state.json save, gives no reload (M6).
    @Test func otherFileGivesNoReload() async throws {
        let harness = try Harness()
        try harness.start()
        _ = try await harness.nextSnapshot()

        let folder = harness.fileURL.deletingLastPathComponent()
        try writeAtomic("[]", to: folder.appending(path: "state.json"))
        try writeInPlace("[1]", to: folder.appending(path: "state.json"))

        // A bounded wait is the only way to prove that no call arrives.
        let extra = await harness.nextSnapshot(timeout: .milliseconds(300))
        #expect(extra == nil, "A write of another file gave a reload.")
    }

    // Checks that a file deleted and then written again with the same text loads again.
    @Test func restoredFileReloads() async throws {
        let harness = try Harness()
        try harness.start()
        let text = try String(contentsOf: harness.fileURL, encoding: .utf8)
        _ = try await harness.nextSnapshot()

        try FileManager.default.removeItem(at: harness.fileURL)
        _ = try await harness.snapshot(where: isUnreadable)

        try writeAtomic(text, to: harness.fileURL)
        #expect(try await harness.snapshot { $0.error == nil }.layout?.pages.count == 1)
    }

    // Checks that reloadNow loads also when the file did not change.
    @Test func reloadNowAlwaysLoads() async throws {
        let harness = try Harness()
        try harness.start()
        _ = try await harness.nextSnapshot()

        harness.store.reloadNow()
        #expect(try await harness.nextSnapshot().layout?.pages.count == 1)
    }

    // Checks that a burst of saves gives one reload.
    @Test func burstIsDebounced() async throws {
        // A longer debounce makes sure that the 5 writes fall in one window on a busy machine.
        let harness = try Harness(debounce: .milliseconds(100))
        try harness.start()
        _ = try await harness.nextSnapshot()

        let clock = ContinuousClock()
        let elapsed = try clock.measure {
            for pages in 1...5 { try writeInPlace(layoutText(pages: pages), to: harness.fileURL) }
        }
        let snapshot = try await harness.nextSnapshot()
        #expect(snapshot.layout?.pages.count == 5)

        // A bounded wait is the only way to prove that no second call arrives.
        let extra = await harness.nextSnapshot(timeout: .milliseconds(300))
        #expect(extra == nil, "A second call arrived. The burst took \(elapsed).")
    }
}
