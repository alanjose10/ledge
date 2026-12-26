import Foundation
import Synchronization
import LedgeCore

/// Keeps the state store in `state.json` and removes each entry when its TTL ends.
public final class StateService: Sendable {
    public let store: StateStore
    public let fileURL: URL
    private let badFileURL: URL
    private let directory: URL
    private let writeDelay: Duration
    private let tasks = Mutex(Tasks())
    /// The revision that the file holds. A write occurs only for a newer revision, so writes stay in order.
    private let savedRevision = Mutex(0)

    private struct Tasks {
        var started = false
        var stopped = false
        var save: Task<Void, Never>?
        var expiry: Task<Void, Never>?
    }

    /// Loads `state.json` now, so the store has the restored entries before any subscriber exists.
    public init(directory: URL, writeDelay: Duration = .seconds(1)) {
        self.directory = directory
        self.writeDelay = writeDelay
        fileURL = directory.appending(path: "state.json", directoryHint: .notDirectory)
        badFileURL = directory.appending(path: "state.json.bad", directoryHint: .notDirectory)
        // A kill or a power loss in the middle of a save leaves a temporary file, and no later save removes it.
        let leftovers = PrivateFile.removeLeftovers(of: fileURL)
        if leftovers > 0 {
            LedgeLog.state.info("Removed \(leftovers, privacy: .public) temporary files of a save that did not end")
        }
        let saved = Self.load(fileURL, badFileURL: badFileURL)
        let current = saved.filter { $0.topic.name != "core.now-playing" }
        store = StateStore(initial: current)
        // A prior crash can leave a tab title. Save revision zero even if no other topic changes.
        if current.count != saved.count { savedRevision.withLock { $0 = -1 } }
    }

    /// Starts the save task and the expiry task. A second call does nothing.
    public func start() async {
        let isFirst = tasks.withLock { tasks in
            defer { tasks.started = true }
            return !tasks.started
        }
        guard isFirst else { return }
        // A change of a private topic is not saved, so it must not start a write.
        let saveWakeUps = await store.subscribe(.all, includePrivate: false)
        let expiryWakeUps = await store.subscribe(.all)
        let save = Task { await self.runSave(saveWakeUps) }
        let expiry = Task { await self.runExpiry(expiryWakeUps) }
        tasks.withLock { tasks in
            if tasks.stopped {
                save.cancel()
                expiry.cancel()
            } else {
                tasks.save = save
                tasks.expiry = expiry
            }
        }
    }

    /// Stops the tasks, then writes the file one time if the store changed after the last write.
    public func stop() async {
        let (save, expiry) = tasks.withLock { tasks in
            defer {
                tasks.stopped = true
                tasks.save = nil
                tasks.expiry = nil
            }
            return (tasks.save, tasks.expiry)
        }
        save?.cancel()
        expiry?.cancel()
        await save?.value
        await expiry?.value
        await writeIfChanged()
    }

    // MARK: - Save

    private func runSave(_ wakeUps: AsyncStream<StateChange>) async {
        // A delete before the subscription sends no event, so the start is also a wake-up.
        await writeAfterDelayIfChanged()
        for await _ in wakeUps {
            await writeAfterDelayIfChanged()
        }
    }

    /// Events that arrive during the delay find the revision saved, so one write covers a burst.
    private func writeAfterDelayIfChanged() async {
        guard await store.publicRevision != savedRevision.withLock({ $0 }) else { return }
        do {
            try await Task.sleep(for: writeDelay)
        } catch {
            return
        }
        await writeIfChanged()
    }

    private func writeIfChanged() async {
        let (revision, entries) = await store.revisionAndSnapshot()
        savedRevision.withLock { saved in
            guard revision > saved else { return }
            do {
                try write(entries)
                saved = revision
            } catch {
                LedgeLog.state.error("Cannot save the state file: \(Self.code(of: error), privacy: .public)")
            }
        }
    }

    private func write(_ entries: [StateEntry]) throws {
        let data = try LedgeJSON.encoder().encode(entries)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Not `Data.write(options: .atomic)`: it gives the file the mode of the umask, wider than 0600, at first.
        try PrivateFile.write(data, to: fileURL)
    }

    // MARK: - Expiry

    private func runExpiry(_ wakeUps: AsyncStream<StateChange>) async {
        var sleeper = expireWhenDue()
        for await _ in wakeUps {
            // A change can bring an earlier expiry, so the sleep starts again from the new next date.
            sleeper.cancel()
            sleeper = expireWhenDue()
        }
        sleeper.cancel()
        await sleeper.value
    }

    /// Removes due entries, then sleeps until the next expiry. Ends when no entry has an expiry.
    private func expireWhenDue() -> Task<Void, Never> {
        Task { [store] in
            while !Task.isCancelled, let next = await store.expireDue() {
                do {
                    try await Task.sleep(for: Self.expirySleep(until: next, now: Date()), tolerance: .milliseconds(10))
                } catch {
                    return
                }
            }
        }
    }

    /// At most 1 day, so a far date never overflows the duration. The loop then checks again.
    static func expirySleep(until next: Date, now: Date) -> Duration {
        .seconds(min(max(0, next.timeIntervalSince(now)), 86_400))
    }

    // MARK: - Load

    private static func load(_ fileURL: URL, badFileURL: URL) -> [StateEntry] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            setAside(fileURL, as: badFileURL, cause: "the file is unreadable (\(code(of: error)))")
            return []
        }
        // Before the decode, which recurses once for each level. The array and the entry object add two levels.
        guard JSONDepth.maximum(in: data) <= JSONDepth.limit + 2 else {
            setAside(fileURL, as: badFileURL, cause: "the file nests too deep")
            return []
        }
        do {
            return try LedgeJSON.decoder().decode([StateEntry].self, from: data)
        } catch {
            // Decoder messages can quote the file, so the log names only the cause.
            setAside(fileURL, as: badFileURL, cause: "the file is not valid")
            return []
        }
    }

    /// rename(2) replaces an older bad file in one step.
    private static func setAside(_ fileURL: URL, as badFileURL: URL, cause: String) {
        LedgeLog.state.error("Cannot load the state file: \(cause, privacy: .public). The store starts empty.")
        if rename(fileURL.path(percentEncoded: false), badFileURL.path(percentEncoded: false)) != 0 {
            LedgeLog.state.error("Cannot set aside the state file: errno \(errno, privacy: .public)")
        }
    }

    private static func code(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}

private extension StateStore {
    /// The snapshot and its revision, read in one step of the actor. The snapshot can remove due entries first.
    func revisionAndSnapshot() -> (revision: Int, entries: [StateEntry]) {
        let entries = snapshot(includePrivate: false)
        return (publicRevision, entries)
    }
}
