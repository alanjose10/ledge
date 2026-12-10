import EdgeCore
import Foundation

/// Turns Claude Code hook events into one `claude.session.<id>` topic for each session.
///
/// Hooks run in parallel and in no fixed order, so `handle` reads, decides and writes a topic in one
/// `StateStore.update`: no other event can change the topic between the read and the write.
public actor ClaudeSessionService {
    /// The most that an event time can be ahead of the clock. A later time is clamped to this.
    static let maxFutureSkew: TimeInterval = 5
    static let tombstoneLifetime: TimeInterval = 60
    static let maxTombstones = 1000

    private struct Tombstone {
        /// The `at` of the `SessionEnd`.
        var end: Date
        /// When the service recorded the end, by its own clock.
        var recorded: Date
    }

    private let store: StateStore
    private let now: @Sendable () -> Date
    /// The sessions that ended in the last 60 s, so a late event cannot bring a session back.
    private var tombstones: [Topic: Tombstone] = [:]

    public init(store: StateStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    var tombstoneCount: Int { tombstones.count }

    /// Applies one event. Errors are logged and never reach the caller: a hook has no use for an error.
    public func handle(_ event: ClaudeHookEvent, at: Date, terminal: String?) async {
        guard let topic = ClaudeSessionMapper.topic(forSessionID: event.sessionID) else { return }
        let current = now()
        let latest = current.addingTimeInterval(Self.maxFutureSkew)
        let at = min(at, latest)

        dropOldTombstones(at: current)
        if let tombstone = tombstones[topic], at <= tombstone.end { return }
        // Before the update: an older event that runs while this one waits for the store must see the end.
        if event.eventName == "SessionEnd" { recordTombstone(topic, end: at, at: current) }

        do {
            try await store.update(topic) { entry in
                Self.decide(event, at: at, terminal: terminal, latest: latest, entry: entry)
            }
        } catch let error as StateError {
            EdgeLog.claude.error("Cannot store a Claude Code session: \(Self.cause(of: error), privacy: .public)")
        } catch {
            EdgeLog.claude.error("Cannot store a Claude Code session: the value does not encode")
        }
    }

    /// Runs inside the store, so it uses only the values it gets.
    private static func decide(
        _ event: ClaudeHookEvent, at: Date, terminal: String?, latest: Date, entry: StateEntry?
    ) -> StateUpdate {
        // A value that does not decode, or with a time far ahead (a clock change, or a value from another
        // socket client), counts as absent.
        let stored = entry.flatMap { try? $0.value.decode(ClaudeSession.self) }.flatMap { $0.at > latest ? nil : $0 }
        switch ClaudeSessionMapper.apply(event, at: at, terminal: terminal, to: stored) {
        case .publish(let session):
            guard let data = try? EdgeJSON.encoder().encode(session),
                  let value = try? EdgeJSON.decoder().decode(JSONValue.self, from: data) else {
                EdgeLog.claude.error("Cannot store a Claude Code session: the session does not encode")
                return .keep
            }
            return .set(value, ttl: ClaudeSessionMapper.ttl)
        case .delete:
            return .remove
        case .ignore:
            return .keep
        }
    }

    private func dropOldTombstones(at current: Date) {
        let oldest = current.addingTimeInterval(-Self.tombstoneLifetime)
        tombstones = tombstones.filter { $0.value.recorded > oldest }
    }

    private func recordTombstone(_ topic: Topic, end: Date, at current: Date) {
        if tombstones[topic] == nil, tombstones.count >= Self.maxTombstones,
           let oldest = tombstones.min(by: { $0.value.recorded < $1.value.recorded })?.key {
            tombstones.removeValue(forKey: oldest)
        }
        // The check in `handle` already ignored an end that is not later than the one recorded.
        tombstones[topic] = Tombstone(end: end, recorded: current)
    }

    private static func cause(of error: StateError) -> String {
        switch error {
        case .tooLarge: "the value is too large"
        case .tooManyTopics: "the store holds too many topics"
        case .invalidTTL: "the TTL is not valid"
        }
    }
}
