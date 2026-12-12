import LedgeCore
import Foundation
import Synchronization

public enum BackendResult: Sendable, Equatable {
    case notRunning
    /// The app runs, and it shows nothing that plays.
    case nothingPlays
    case info(NowPlayingInfo)
    case permissionDenied
    /// The user did not answer the Automation prompt yet. The backend ran no script.
    case permissionNotDetermined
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
    /// A media key goes out only while the last query gave an info no older than this.
    static let freshness: TimeInterval = 15

    private let store: StateStore
    private let backends: [any NowPlayingBackend]
    private let interval: Duration
    private let limit: Duration
    private let sleep: Sleep
    private let now: @Sendable () -> Date
    private let accessibility: any AccessibilityChecking

    private var table: [MusicSource: NowPlayingInfo] = [:]
    /// The sources whose last query was denied or not decided: a toggle asks for the permission first.
    private var denied: Set<MusicSource> = []
    /// The time of the last query of each source, only while that query gave an info.
    private var infoAt: [MusicSource: Date] = [:]
    /// The time of the last query of each source, only while that query was denied or not decided.
    private var deniedAt: [MusicSource: Date] = [:]
    /// Set by `stop`, cleared by `start`. A refresh that ends after a stop writes nothing.
    private var stopped = false
    private var lastChanged: MusicSource?
    /// True while the last command that reached a backend failed for the Accessibility permission, until a refresh
    /// reads the permission as present. Only then does a refresh read the permission.
    private var accessibilityFailed = false
    private var lastPublished: NowPlayingInfo?
    private var refreshing = false
    /// Callers that wait for the refresh in flight to end.
    private var refreshWaiters: [CheckedContinuation<Void, Never>] = []
    private var sending = false
    private var pollTask: Task<Void, Never>?

    /// `sleep` measures the time limit; tests give a short one. `accessibility` is read with no prompt.
    public init(
        store: StateStore, backends: [any NowPlayingBackend], interval: Duration = .seconds(5),
        limit: Duration = .seconds(3), accessibility: any AccessibilityChecking = SystemAccessibility(),
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.backends = backends
        self.interval = interval
        self.limit = limit
        self.sleep = sleep
        self.now = now
        self.accessibility = accessibility
    }

    /// Starts the poll task. A second call while the task runs does nothing. A topic from an earlier run goes
    /// before the first refresh.
    public func start() {
        guard pollTask == nil else { return }
        stopped = false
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
        stopped = true
        task.cancel()
        await task.value
        await clear()
    }

    private func clear() async {
        table = [:]
        denied = []
        infoAt = [:]
        deniedAt = [:]
        lastChanged = nil
        accessibilityFailed = false
        lastPublished = nil
        await store.delete(Self.topic)
    }

    /// One query round and one publish or delete. Returns at once while another refresh runs.
    ///
    /// A failed or timed-out query keeps the earlier info or denied entry of its source while that entry is at
    /// most `freshness` old, so one bad poll does not turn the controls off. Every other result replaces it at
    /// once. After `stop`, a refresh writes nothing. After a command failed for the Accessibility permission, the
    /// refresh reads the permission: while it is absent, the published info carries `"controls": "accessibility"`.
    public func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer {
            refreshing = false
            let waiters = refreshWaiters
            refreshWaiters = []
            waiters.forEach { $0.resume() }
        }

        var results: [(MusicSource, BackendResult)] = []
        for backend in backends {
            let result = await Self.withLimit(limit, sleep: sleep) { await backend.query() }
            results.append((backend.source, result ?? .failed))
        }

        // The synchronous section: no await between the read and the write of the table.
        // A refresh that a stop overtook (a send's refresh, or one that outlived its time limit) writes nothing.
        guard !stopped else { return }
        let previous = table
        let time = now()
        var next: [MusicSource: NowPlayingInfo] = [:]
        var nextDenied: Set<MusicSource> = []
        var nextInfoAt: [MusicSource: Date] = [:]
        var nextDeniedAt: [MusicSource: Date] = [:]
        for (source, result) in results {
            switch result {
            case .notRunning, .nothingPlays:
                continue
            case .failed:
                guard let entry = previous[source] else { continue }
                if let at = infoAt[source], Self.isFresh(at, now: time) {
                    next[source] = entry
                    nextInfoAt[source] = at
                } else if let at = deniedAt[source], Self.isFresh(at, now: time) {
                    next[source] = entry
                    nextDenied.insert(source)
                    nextDeniedAt[source] = at
                }
            case .permissionDenied, .permissionNotDetermined:
                // Both states block the key, and a toggle in either first asks for the permission.
                nextDenied.insert(source)
                let permission = result == .permissionDenied ? "denied" : "ask"
                next[source] = NowPlayingInfo(source: source, permission: permission)
                nextDeniedAt[source] = time
            case .info(var info):
                info.source = source
                if info.position != nil, info.positionAt == nil { info.positionAt = time }
                next[source] = info.bounded()
                nextInfoAt[source] = time
            }
        }
        denied = nextDenied
        infoAt = nextInfoAt
        deniedAt = nextDeniedAt
        let changed = MusicSource.allCases.filter { source in
            guard let info = next[source] else { return false }
            return previous[source].map { !Self.sameExceptPosition($0, info) } ?? true
        }
        if let first = changed.first { lastChanged = first }
        table = next
        var active = NowPlayingSelector.active(next, lastChanged: lastChanged).flatMap { next[$0] }
        if accessibilityFailed {
            if accessibility.isGranted() {
                accessibilityFailed = false
            } else {
                active?.controls = "accessibility"
            }
        }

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
            LedgeLog.media.error("Cannot store the now-playing info: \(Self.cause(of: error), privacy: .public)")
        } catch {
            LedgeLog.media.error("Cannot store the now-playing info: the info does not encode")
        }
    }

    /// Sends the command to the active source, then refreshes while the poll runs. Errors have fixed causes.
    /// A second send while one runs throws "busy".
    ///
    /// The command goes out only while the last query of the source gave an info that is at most `freshness`
    /// old; else it throws "nothing plays". The reason: a media key goes to the app that owns Now Playing, and
    /// with no owner macOS starts Music. When the last query of the source was denied or not decided, a toggle
    /// first asks for the permission and refreshes, so the first tap on play/pause shows the prompt.
    /// A command that fails for the Accessibility permission refreshes at once while the poll runs, so the widget
    /// shows the hint before the next poll.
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
            // After stop, nothing publishes.
            if pollTask != nil {
                _ = await Self.withLimit(limit, sleep: sleep) { await self.refreshAfterCurrent() }
            }
        }
        guard hasFreshInfo(source) else { throw NothingPlays() }
        let outcome = await Self.withLimit(limit, sleep: sleep) { () -> Result<Void, any Error> in
            do {
                try await backend.send(command)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        if case .failure(let error)? = outcome {
            accessibilityFailed = error is AccessibilityNecessary
        } else {
            accessibilityFailed = false
        }
        switch outcome {
        case nil:
            throw TimedOut()
        case .failure(let error as AccessibilityNecessary):
            // A refresh now shows the hint in the widget at once. After stop, nothing publishes.
            if pollTask != nil { await refresh() }
            throw error
        case .failure(let error as any FixedCauseError):
            throw error
        case .failure:
            throw MediaFailed()
        case .success:
            break
        }
        // After stop, nothing publishes. A stop can come during the settle wait, so check again after it.
        guard pollTask != nil else { return }
        // The app needs a moment before a query shows the new state.
        try? await Task.sleep(for: Self.settle)
        guard pollTask != nil else { return }
        await refresh()
    }

    /// Waits for the refresh in flight to end, then runs one refresh of its own.
    private func refreshAfterCurrent() async {
        while refreshing {
            await withCheckedContinuation { refreshWaiters.append($0) }
        }
        await refresh()
    }

    private func hasFreshInfo(_ source: MusicSource) -> Bool {
        infoAt[source].map { Self.isFresh($0, now: now()) } ?? false
    }

    private static func isFresh(_ at: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        return age >= 0 && age <= freshness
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
                    // Also after a sleep error, so the caller never waits for ever. A finished race ignores
                    // this call, so a sleep that the race cancelled needs no check.
                    try? await sleep(limit)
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
        try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(info))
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
