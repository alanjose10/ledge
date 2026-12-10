import EdgeCore
import Foundation

public enum BackendResult: Sendable, Equatable {
    case notRunning
    case info(NowPlayingInfo)
    case permissionDenied
    case failed
}

/// One music app. The backend decides by itself that its app does not run; the service never asks the system.
public protocol NowPlayingBackend: Sendable {
    var source: MusicSource { get }
    func query() async -> BackendResult
    /// false when the app does not run or the command failed.
    func send(_ command: MediaCommand) async -> Bool
}

public protocol MediaControlling: Sendable {
    func send(_ command: MediaCommand) async throws
}

struct NothingPlays: FixedCauseError {
    var cause: String { "nothing plays" }
}

struct MediaFailed: FixedCauseError {
    var cause: String { "media failed" }
}

/// Polls the music backends and publishes the info of the active source to `core.now-playing`.
///
/// `refresh` awaits the backends, so the actor is reentrant there. A flag lets one refresh run at a time, and
/// the table changes only in one synchronous section after the awaits ended.
public actor NowPlayingService: MediaControlling {
    public static let topic = Topic("core.now-playing")!
    /// A position further than this from the expected position is a seek, and is published.
    static let seekTolerance: TimeInterval = 2
    static let settle: Duration = .milliseconds(300)

    private let store: StateStore
    private let backends: [any NowPlayingBackend]
    private let interval: Duration
    private let now: @Sendable () -> Date

    private var table: [MusicSource: NowPlayingInfo] = [:]
    private var lastChanged: MusicSource?
    private var lastPublished: NowPlayingInfo?
    private var refreshing = false
    private var pollTask: Task<Void, Never>?

    public init(
        store: StateStore, backends: [any NowPlayingBackend], interval: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.backends = backends
        self.interval = interval
        self.now = now
    }

    /// Starts the poll task. A second call while the task runs does nothing.
    public func start() {
        guard pollTask == nil else { return }
        let interval = self.interval
        pollTask = Task { [weak self] in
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

    /// Stops the poll task and waits for its end.
    public func stop() async {
        guard let task = pollTask else { return }
        pollTask = nil
        task.cancel()
        await task.value
    }

    /// One query round and one publish or delete. Returns at once while another refresh runs.
    public func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }

        var results: [(MusicSource, BackendResult)] = []
        for backend in backends {
            results.append((backend.source, await backend.query()))
        }

        // The synchronous section: no await between the read and the write of the table.
        let previous = table
        var next: [MusicSource: NowPlayingInfo] = [:]
        for (source, result) in results {
            switch result {
            case .notRunning, .failed:
                continue
            case .permissionDenied:
                next[source] = NowPlayingInfo(source: source, playing: false, permission: "denied")
            case .info(var info):
                info.source = source
                next[source] = info.bounded()
            }
        }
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

    /// Sends the command to the active source, then refreshes. Errors have fixed causes.
    public func send(_ command: MediaCommand) async throws {
        guard let source = NowPlayingSelector.active(table, lastChanged: lastChanged),
              let backend = backends.first(where: { $0.source == source }) else {
            throw NothingPlays()
        }
        guard await backend.send(command) else { throw MediaFailed() }
        // The app needs a moment before a query shows the new state.
        try? await Task.sleep(for: Self.settle)
        await refresh()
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
