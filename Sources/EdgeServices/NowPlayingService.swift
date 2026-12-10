import EdgeCore
import Foundation
import Synchronization

public enum BackendResult: Sendable, Equatable {
    case notRunning
    /// The app runs, and it shows nothing that plays.
    case nothingPlays
    case info(NowPlayingInfo)
    case permissionDenied
    case failed
}

public protocol MediaControlling: Sendable {
    /// Errors have fixed causes.
    func send(_ command: MediaCommand) async throws
    /// Shows the Automation prompt when the user did not answer it yet. Does nothing in all other cases.
    func requestPermission() async
}

/// One music source. The backend decides by itself that its app does not run; the service never asks the system.
public protocol NowPlayingBackend: MediaControlling {
    var source: MusicSource { get }
    func query() async -> BackendResult
}

struct NothingPlays: FixedCauseError {
    var cause: String { "nothing plays" }
}

struct MediaFailed: FixedCauseError {
    var cause: String { "media failed" }
}

struct TimedOut: FixedCauseError {
    var cause: String { "timed out" }
}

struct Busy: FixedCauseError {
    var cause: String { "busy" }
}

/// Polls the music backends and publishes the info of the active source to `core.now-playing`.
///
/// `refresh` and `send` await the backends, so the actor is reentrant there. A flag lets one refresh run at a
/// time, another flag lets one send run at a time, and the table changes only in one synchronous section after
/// the awaits ended. Each backend call has the time limit `limit`, so a backend that hangs cannot stall the
/// poll, `stop` or a socket connection.
public actor NowPlayingService: MediaControlling {
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    public static let topic = Topic("core.now-playing")!
    /// A position further than this from the expected position is a seek, and is published.
    static let seekTolerance: TimeInterval = 2
    static let settle: Duration = .milliseconds(300)

    private let store: StateStore
    private let backends: [any NowPlayingBackend]
    private let interval: Duration
    private let limit: Duration
    private let sleep: Sleep
    private let now: @Sendable () -> Date

    private var table: [MusicSource: NowPlayingInfo] = [:]
    private var denied: Set<MusicSource> = []
    private var lastChanged: MusicSource?
    private var lastPublished: NowPlayingInfo?
    private var refreshing = false
    private var sending = false
    private var pollTask: Task<Void, Never>?

    /// `sleep` measures the time limit; tests give a short one.
    public init(
        store: StateStore, backends: [any NowPlayingBackend], interval: Duration = .seconds(5),
        limit: Duration = .seconds(3), sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.backends = backends
        self.interval = interval
        self.limit = limit
        self.sleep = sleep
        self.now = now
    }

    /// Starts the poll task. A second call while the task runs does nothing. A topic from an earlier run goes
    /// before the first refresh.
    public func start() {
        guard pollTask == nil else { return }
        let interval = self.interval
        pollTask = Task { [weak self] in
            await self?.clear()
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
            }
        }
    }

    /// Stops the poll task, waits for its end, and deletes the topic.
    public func stop() async {
        guard let task = pollTask else { return }
        pollTask = nil
        task.cancel()
        await task.value
        await clear()
    }

    private func clear() async {
        table = [:]
        denied = []
        lastChanged = nil
        lastPublished = nil
        await store.delete(Self.topic)
    }

    /// One query round and one publish or delete. Returns at once while another refresh runs.
    public func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }

        var results: [(MusicSource, BackendResult)] = []
        for backend in backends {
            let result = await Self.withLimit(limit, sleep: sleep) { await backend.query() }
            results.append((backend.source, result ?? .failed))
        }

        // The synchronous section: no await between the read and the write of the table.
        let previous = table
        let time = now()
        var next: [MusicSource: NowPlayingInfo] = [:]
        var nextDenied: Set<MusicSource> = []
        for (source, result) in results {
            switch result {
            case .notRunning, .nothingPlays, .failed:
                continue
            case .permissionDenied:
                nextDenied.insert(source)
                next[source] = NowPlayingInfo(source: source, permission: "denied")
            case .info(var info):
                info.source = source
                if info.position != nil, info.positionAt == nil { info.positionAt = time }
                next[source] = info.bounded()
            }
        }
        denied = nextDenied
        let changed = MusicSource.allCases.filter { source in
            guard let info = next[source] else { return false }
            return previous[source].map { !Self.sameExceptPosition($0, info) } ?? true
        }
        if let first = changed.first { lastChanged = first }
        table = next
        let active = NowPlayingSelector.active(next, lastChanged: lastChanged).flatMap { next[$0] }

        guard let active else {
            lastPublished = nil
            await store.delete(Self.topic)
            return
        }
        guard shouldPublish(active) else { return }
        do {
            try await store.publish(Self.topic, Self.value(of: active))
            lastPublished = active
        } catch let error as StateError {
            EdgeLog.media.error("Cannot store the now-playing info: \(Self.cause(of: error), privacy: .public)")
        } catch {
            EdgeLog.media.error("Cannot store the now-playing info: the info does not encode")
        }
    }

    /// Sends the command to the active source, then refreshes. Errors have fixed causes. A second send while
    /// one runs throws "busy". When the last query of the source was denied, a toggle first asks for the
    /// permission, so the first tap on play/pause shows the prompt.
    public func send(_ command: MediaCommand) async throws {
        guard !sending else { throw Busy() }
        sending = true
        defer { sending = false }

        guard let source = NowPlayingSelector.active(table, lastChanged: lastChanged),
              let backend = backends.first(where: { $0.source == source }) else {
            throw NothingPlays()
        }
        if command == .toggle, denied.contains(source) {
            // The prompt waits for the user; the limit lets the command go on without that answer.
            _ = await Self.withLimit(limit, sleep: sleep) { await backend.requestPermission() }
        }
        let outcome = await Self.withLimit(limit, sleep: sleep) { () -> Result<Void, any Error> in
            do {
                try await backend.send(command)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case nil:
            throw TimedOut()
        case .failure(let error as any FixedCauseError):
            throw error
        case .failure:
            throw MediaFailed()
        case .success:
            break
        }
        // The app needs a moment before a query shows the new state.
        try? await Task.sleep(for: Self.settle)
        await refresh()
    }

    /// Forwards to each backend, each with the time limit.
    public func requestPermission() async {
        for backend in backends {
            _ = await Self.withLimit(limit, sleep: sleep) { await backend.requestPermission() }
        }
    }

    /// The value of `work`, or nil when `limit` ends first or the caller is cancelled.
    ///
    /// Not a task group: a group waits for each child, and a script that waits for the Automation prompt
    /// ignores cancellation. So the work runs in its own task, and nobody waits for it after the limit.
    static func withLimit<T: Sendable>(
        _ limit: Duration, sleep: @escaping Sleep, _ work: @escaping @Sendable () async -> T
    ) async -> T? {
        let race = Race<T>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                race.begin(continuation)
                race.add(Task { race.finish(await work()) })
                race.add(Task {
                    do { try await sleep(limit) } catch { return }
                    race.finish(nil)
                })
            }
        } onCancel: {
            race.finish(nil)
        }
    }

    private func shouldPublish(_ info: NowPlayingInfo) -> Bool {
        guard let last = lastPublished, Self.sameExceptPosition(last, info) else { return true }
        switch (last.position, info.position) {
        case (nil, nil):
            return false
        case (.some, .some(let position)):
            guard let expected = last.position(at: info.positionAt ?? now()) else { return true }
            return abs(position - expected) > Self.seekTolerance
        default:
            return true
        }
    }

    static func sameExceptPosition(_ a: NowPlayingInfo, _ b: NowPlayingInfo) -> Bool {
        var a = a
        var b = b
        a.position = nil
        a.positionAt = nil
        b.position = nil
        b.positionAt = nil
        return a == b
    }

    private static func value(of info: NowPlayingInfo) throws -> JSONValue {
        try EdgeJSON.decoder().decode(JSONValue.self, from: EdgeJSON.encoder().encode(info))
    }

    private static func cause(of error: StateError) -> String {
        switch error {
        case .tooLarge: "the value is too large"
        case .tooManyTopics: "the store holds too many topics"
        case .invalidTTL: "the TTL is not valid"
        }
    }
}

/// The first `finish` resumes the continuation and cancels both tasks. Later calls do nothing.
private final class Race<T: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<T?, Never>?
        var finished = false
        var tasks: [Task<Void, Never>] = []
    }

    private let state = Mutex(State())

    func begin(_ continuation: CheckedContinuation<T?, Never>) {
        let finished = state.withLock { state in
            if !state.finished { state.continuation = continuation }
            return state.finished
        }
        // A cancel before the begin.
        if finished { continuation.resume(returning: nil) }
    }

    func add(_ task: Task<Void, Never>) {
        let finished = state.withLock { state in
            if !state.finished { state.tasks.append(task) }
            return state.finished
        }
        if finished { task.cancel() }
    }

    func finish(_ value: T?) {
        let (continuation, tasks) = state.withLock { state -> (CheckedContinuation<T?, Never>?, [Task<Void, Never>]) in
            guard !state.finished else { return (nil, []) }
            state.finished = true
            defer {
                state.continuation = nil
                state.tasks = []
            }
            return (state.continuation, state.tasks)
        }
        tasks.forEach { $0.cancel() }
        continuation?.resume(returning: value)
    }
}
