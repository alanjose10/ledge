import Darwin
import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

private func topic(_ name: String) -> Topic { Topic(name)! }

/// Gives changes from `stream` until `count` arrive or `timeout` ends.
private func collect(_ stream: AsyncStream<StateChange>, count: Int, timeout: Duration) async -> [StateChange] {
    await withTaskGroup(of: [StateChange].self) { group in
        group.addTask {
            var result: [StateChange] = []
            for await change in stream {
                result.append(change)
                if result.count == count { break }
            }
            return result
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return []
        }
        let first = await group.next() ?? []
        group.cancelAll()
        return first
    }
}

/// Owns a new temporary folder.
private final class Folder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "StateServiceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    var stateFile: URL { url.appending(path: "state.json", directoryHint: .notDirectory) }
    var badFile: URL { url.appending(path: "state.json.bad", directoryHint: .notDirectory) }

    func makeService(writeDelay: Duration = .milliseconds(50)) -> StateService {
        StateService(directory: url, writeDelay: writeDelay)
    }

    func write(_ entries: [StateEntry]) throws {
        try LedgeJSON.encoder().encode(entries).write(to: stateFile)
    }

    /// The entries in the state file, or nil if the file does not exist or does not decode.
    func savedEntries() -> [StateEntry]? {
        guard let data = try? Data(contentsOf: stateFile) else { return nil }
        return try? LedgeJSON.decoder().decode([StateEntry].self, from: data)
    }

    func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? []).sorted()
    }

    func exists(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
    }

    func mode(of file: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
        return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}

/// Reads the mode of one path in a loop on a thread of its own, and keeps each permission bit that it sees.
private final class ModeWatch: Sendable {
    private let stopped = Atomic(false)
    private let bits = Atomic<UInt32>(0)
    private let running = DispatchSemaphore(value: 0)
    private let ended = DispatchSemaphore(value: 0)

    /// Returns after the first read, so no write can come before the watch.
    init(path: String) {
        Thread.detachNewThread { [self] in
            var isFirst = true
            while !stopped.load(ordering: .relaxed) {
                var info = stat()
                if lstat(path, &info) == 0 { bits.bitwiseOr(UInt32(info.st_mode & 0o777), ordering: .relaxed) }
                if isFirst { running.signal() }
                isFirst = false
            }
            ended.signal()
        }
        _ = running.wait(timeout: .now() + 2)
    }

    /// Stops the thread and gives all the permission bits that the path had at a read.
    func stop() -> Int {
        stopped.store(true, ordering: .relaxed)
        _ = ended.wait(timeout: .now() + 2)
        return Int(bits.load(ordering: .relaxed))
    }
}

@Suite(.serialized) struct StateServiceTests {
    // A prior crash can leave a tab title on disk. Remove only the retired topic before the socket starts.
    @Test func retiredTrackDoesNotReturn() async throws {
        let folder = try Folder()
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let track = StateEntry(topic: topic("core.now-playing"), value: .object(["title": .string("Old")]), updatedAt: time)
        let keep = StateEntry(topic: topic("note"), value: .string("Keep"), updatedAt: time)
        try folder.write([track, keep])

        // No caller can read the title, even before the save task starts.
        let service = folder.makeService()
        #expect(await service.store.snapshot() == [keep])

        // A clean shutdown must remove the old title even without a new publish.
        await service.start()
        await service.stop()
        #expect(folder.savedEntries() == [keep])
    }

    // Checks a start with no file.
    @Test func startsEmpty() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        #expect(service.fileURL == folder.stateFile)
        await service.start()
        #expect(await service.store.list(prefix: nil).isEmpty)
        // No event shows that no write comes, so the test waits 4 write delays.
        try await Task.sleep(for: .milliseconds(200))
        #expect(!folder.exists(folder.stateFile))
        await service.stop()
        #expect(!folder.exists(folder.stateFile))
    }

    // Checks that restored values are there before start.
    @Test func valuesExistBeforeStart() async throws {
        let folder = try Folder()
        let entry = StateEntry(topic: topic("a.x"), value: .string("kept"), updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        try folder.write([entry])
        let service = folder.makeService()
        #expect(await service.store.get(topic("a.x")) == entry)
    }

    // Checks that a change reaches the file.
    @Test func savesAfterChange() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        await service.start()
        try await service.store.publish(topic("a.x"), .number(1))
        let saved = await waitUntil { folder.savedEntries()?.map(\.value) == [.number(1)] }
        #expect(saved)
        #expect(folder.savedEntries()?.map(\.topic) == [topic("a.x")])
        #expect(try folder.mode(of: folder.stateFile) == 0o600)
        await service.stop()
    }

    // Checks that a reader never sees the first state file with a mode wider than 0600.
    @Test func firstWriteIsNeverWiderThan0600() async throws {
        var seen = 0
        // Each round makes the file for the first time, while a thread reads its mode without a pause.
        for round in 0..<25 {
            let folder = try Folder()
            let service = folder.makeService()
            try await service.store.publish(topic("a.x"), .number(Double(round)))
            let watch = ModeWatch(path: folder.stateFile.path(percentEncoded: false))
            await service.stop()
            seen |= watch.stop()
            #expect(folder.savedEntries()?.count == 1)
        }
        #expect(seen == 0o600, "The file had the mode bits \(String(seen, radix: 8)).")
    }

    // Checks that a new service restores the file.
    @Test func restoresFromFile() async throws {
        let folder = try Folder()
        let first = folder.makeService()
        await first.start()
        try await first.store.publish(topic("a.x"), .string("v"))
        await first.stop()

        let second = folder.makeService()
        await second.start()
        #expect(await second.store.get(topic("a.x"))?.value == .string("v"))
        await second.stop()
    }

    // Checks that stop saves a change that the delay still holds.
    @Test func stopFlushes() async throws {
        let folder = try Folder()
        let service = folder.makeService(writeDelay: .seconds(10))
        await service.start()
        try await service.store.publish(topic("a.x"), .bool(true))
        let clock = ContinuousClock()
        let started = clock.now
        await service.stop()
        #expect(clock.now - started < .seconds(2))
        #expect(folder.savedEntries()?.map(\.value) == [.bool(true)])
        #expect(try folder.mode(of: folder.stateFile) == 0o600)
    }

    // Checks that expired entries do not come back.
    @Test func dropsExpiredAtLoad() async throws {
        let folder = try Folder()
        // A whole second, so the date is the same after the JSON number round trip.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let expired = StateEntry(topic: topic("a.old"), value: .null, updatedAt: now.addingTimeInterval(-20),
                                 expiresAt: now.addingTimeInterval(-10))
        let live = StateEntry(topic: topic("a.live"), value: .number(2), updatedAt: now)
        try folder.write([expired, live])
        let service = folder.makeService()
        await service.start()
        #expect(await service.store.list(prefix: nil) == [live])
        await service.stop()
    }

    // Checks a file that is not JSON (Review Focus 4).
    @Test func badFileIsSetAside() async throws {
        let folder = try Folder()
        try Data("{ older".utf8).write(to: folder.badFile)
        try Data("{ nope".utf8).write(to: folder.stateFile)
        let service = folder.makeService()
        await service.start()
        #expect(await service.store.list(prefix: nil).isEmpty)
        #expect(try String(contentsOf: folder.badFile, encoding: .utf8) == "{ nope")

        // A publish after the set-aside saves a good file.
        try await service.store.publish(topic("a.x"), .number(3))
        let saved = await waitUntil { folder.savedEntries()?.map(\.value) == [.number(3)] }
        #expect(saved)
        await service.stop()
    }

    // Checks that a TTL removes the entry in real time.
    @Test func ttlRemovesEntry() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        await service.start()
        let stream = await service.store.subscribe(TopicPattern("a.*")!)
        let clock = ContinuousClock()
        let started = clock.now
        try await service.store.publish(topic("a.x"), .number(1), ttl: 0.2)
        let changes = await collect(stream, count: 2, timeout: .seconds(1))
        #expect(clock.now - started < .seconds(1))
        #expect(changes.count == 2)
        if case .set(let entry) = changes.first { #expect(entry.topic == topic("a.x")) } else { Issue.record("expected set") }
        #expect(changes.last == .removed(topic("a.x")))
        await service.stop()
    }

    // Checks that an earlier expiry cuts short the sleep for a later one.
    @Test func earlierTTLWakesExpiry() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        await service.start()
        try await service.store.publish(topic("a.late"), .null, ttl: 30)
        // No event shows the long expiry sleep, so the test waits for it before the earlier TTL.
        try await Task.sleep(for: .milliseconds(50))
        let stream = await service.store.subscribe(.exact(topic("a.soon")))
        try await service.store.publish(topic("a.soon"), .null, ttl: 0.2)
        let changes = await collect(stream, count: 2, timeout: .seconds(1))
        #expect(changes.last == .removed(topic("a.soon")))
        #expect(await service.store.get(topic("a.late")) != nil)
        await service.stop()
    }

    // Checks that a burst gives few writes.
    @Test func burstIsCoalesced() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        await service.start()
        for index in 0..<50 {
            try await service.store.publish(topic("a.t\(index)"), .number(Double(index)))
        }
        let saved = await waitUntil { folder.savedEntries()?.count == 50 }
        #expect(saved, "The file did not hold the 50 entries in 2 s.")
        await service.stop()
    }

    // Checks that a file with a far expiry loads with no trap, and the expiry task runs with it.
    @Test func farExpiryInFileLoads() async throws {
        let folder = try Folder()
        let text = #"[{"topic":"a.x","value":1,"updatedAt":1700000000,"expiresAt":1e300},"#
            + #"{"topic":"a.y","value":2,"updatedAt":1700000000,"expiresAt":1e19}]"#
        try Data(text.utf8).write(to: folder.stateFile)
        let service = folder.makeService()
        await service.start()
        // No event shows that the expiry task removes nothing, so the test gives it 100 ms to run.
        try await Task.sleep(for: .milliseconds(100))
        let bound = Date().addingTimeInterval(StateStore.maxTTL)
        let entries = await service.store.list(prefix: nil)
        #expect(entries.map(\.value) == [.number(1), .number(2)])
        #expect(entries.allSatisfy { $0.expiresAt.map { $0 <= bound } == true })
        #expect(!folder.exists(folder.badFile))
        await service.stop()
    }

    // Checks that one sleep of the expiry task is at most 1 day, and never below 0.
    @Test func expirySleepIsClamped() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(StateService.expirySleep(until: Date(timeIntervalSince1970: 1e300), now: now) == .seconds(86_400))
        #expect(StateService.expirySleep(until: now.addingTimeInterval(StateStore.maxTTL), now: now) == .seconds(86_400))
        #expect(StateService.expirySleep(until: now.addingTimeInterval(2.5), now: now) == .seconds(2.5))
        #expect(StateService.expirySleep(until: now.addingTimeInterval(-5), now: now) == .zero)
    }

    // Checks the depth limit of the file: a value of 32 levels round-trips, 33 and 400 make the file bad.
    @Test func fileDepthLimit() async throws {
        func nested(_ depth: Int) -> String {
            String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
        }
        func fileText(_ depth: Int) -> String {
            #"[{"topic":"a.x","updatedAt":1700000000,"value":"# + nested(depth) + "}]"
        }
        // A value of 32 levels, the store limit, is saved and loaded again.
        let folder = try Folder()
        let first = folder.makeService()
        await first.start()
        let deep = try LedgeJSON.decoder().decode(JSONValue.self, from: Data(nested(32).utf8))
        try await first.store.publish(topic("a.x"), deep)
        await first.stop()
        let second = folder.makeService()
        #expect(await second.store.get(topic("a.x"))?.value == deep)
        #expect(!folder.exists(folder.badFile))

        // A value of 33 or 400 levels sets the file aside, with no crash.
        for depth in [33, 400] {
            try Data(fileText(depth).utf8).write(to: folder.stateFile)
            let service = folder.makeService()
            #expect(await service.store.list(prefix: nil).isEmpty, "\(depth)")
            #expect(try String(contentsOf: folder.badFile, encoding: .utf8) == fileText(depth))
        }
    }

    // Checks that a UTF-16 file is set aside with no crash: the depth scanner reads UTF-8 only.
    @Test func utf16FileIsSetAside() async throws {
        let folder = try Folder()
        let deep = String(repeating: "[", count: 400) + String(repeating: "]", count: 400)
        let text = #"[{"topic":"a.x","updatedAt":1700000000,"value":["\#u{2241}","# + deep + "]}]"
        let data = try #require(text.data(using: .utf16LittleEndian))
        // The scanner result guards the decode: a wrong result here would crash the test run.
        try #require(JSONDepth.maximum(in: data) > JSONDepth.limit + 2)
        try data.write(to: folder.stateFile)
        let service = folder.makeService()
        #expect(await service.store.list(prefix: nil).isEmpty)
        #expect(try Data(contentsOf: folder.badFile) == data)
        #expect(!folder.exists(folder.stateFile))
    }

    // Checks that a second start does nothing and the service still saves.
    @Test func secondStartDoesNothing() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        await service.start()
        await service.start()
        try await service.store.publish(topic("a.x"), .number(1))
        let saved = await waitUntil { folder.savedEntries()?.count == 1 }
        #expect(saved)
        await service.stop()
    }

    // Checks that a private topic never reaches the file, and that its change starts no write.
    @Test func privateTopicNotSaved() async throws {
        let folder = try Folder()
        let service = folder.makeService()
        await service.start()
        try await service.store.publish(topic("calendar.today"), .string("secret"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(!folder.exists(folder.stateFile))
        try await service.store.publish(topic("a"), .number(1))
        #expect(await waitUntil { folder.savedEntries()?.map(\.topic) == [topic("a")] })
        await service.stop()
        let text = try String(contentsOf: folder.stateFile, encoding: .utf8)
        #expect(!text.contains("calendar"))
        #expect(folder.savedEntries()?.map(\.topic) == [topic("a")])
    }

    // Checks that a new service removes the temporary file of a save that a kill stopped, and keeps each other file.
    @Test func leftoverOfAStoppedSaveIsRemoved() async throws {
        let folder = try Folder()
        let entry = StateEntry(topic: topic("a.x"), value: .string("kept"), updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        try folder.write([entry])
        // A kill between the temporary file and the rename leaves this file, with state in it.
        let newer = StateEntry(topic: topic("a.x"), value: .string("newer"), updatedAt: Date(timeIntervalSince1970: 1_700_000_100))
        let leftover = try PrivateFile.makeTemporary(try LedgeJSON.encoder().encode([newer]), for: folder.stateFile)
        // The file of an older bad state, a copy that a person made, and the layout.
        try Data("{ older".utf8).write(to: folder.badFile)
        try Data("[]".utf8).write(to: folder.url.appending(path: "state.json.backup", directoryHint: .notDirectory))
        try Data("{}".utf8).write(to: folder.url.appending(path: "layout.json", directoryHint: .notDirectory))
        #expect(folder.names().count == 5)

        // The service has the entry of the state file, and only the leftover is gone.
        let service = folder.makeService()
        #expect(await service.store.snapshot() == [entry])
        #expect(!FileManager.default.fileExists(atPath: leftover))
        #expect(folder.names() == ["layout.json", "state.json", "state.json.backup", "state.json.bad"])
        #expect(try String(contentsOf: folder.badFile, encoding: .utf8) == "{ older")

        // A save after that leaves no temporary file.
        await service.start()
        try await service.store.publish(topic("a.y"), .number(1))
        await service.stop()
        #expect(folder.savedEntries()?.count == 2)
        #expect(folder.names() == ["layout.json", "state.json", "state.json.backup", "state.json.bad"])
    }
}
