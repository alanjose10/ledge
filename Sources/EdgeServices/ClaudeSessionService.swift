import EdgeCore
import Foundation
import Synchronization

/// The end of one session, which a late event must not undo.
struct Tombstone: Sendable, Equatable {
    /// The `at` of the `SessionEnd`.
    var end: Date
    /// When the service recorded the end, by its own clock.
    var recorded: Date
}

/// The sessions that ended in the last 60 s. The store update body reads and writes it, so the check and the
/// record happen in the same step as the write of the topic.
final class TombstoneTable: Sendable {
    let table = Mutex<[Topic: Tombstone]>([:])
}

/// Turns Claude Code hook events into one `claude.session.<id>` topic for each session.
///
/// Hooks run in parallel and in no fixed order, so `handle` reads, decides and writes a topic in one
/// `StateStore.update`: no other event can change the topic or its tombstone between the read and the write.
public actor ClaudeSessionService {
    /// The most that an event time can be ahead of the clock. A later time is clamped to this.
    static let maxFutureSkew: TimeInterval = 5
    static let tombstoneLifetime: TimeInterval = 60
    static let maxTombstones = 1000

    private let store: StateStore
    private let now: @Sendable () -> Date
    private let tombstones = TombstoneTable()

    public init(store: StateStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    var tombstoneCount: Int { tombstones.table.withLock { $0.count } }

    /// Applies one event. Errors are logged and never reach the caller: a hook has no use for an error.
    public func handle(_ event: ClaudeHookEvent, at: Date, terminal: String?, tmux: String? = nil) async {
        guard let topic = ClaudeSessionMapper.topic(forSessionID: event.sessionID) else { return }
        let current = now()
        let at = min(at, current.addingTimeInterval(Self.maxFutureSkew))
        let tombstones = self.tombstones
        do {
            try await store.update(topic) { entry in
                // The lock never calls the store, and the store never takes the lock except here.
                tombstones.table.withLock { table in
                    Self.decide(event, topic: topic, at: at, terminal: terminal, tmux: tmux, now: current, entry: entry, tombstones: &table)
                }
            }
        } catch let error as StateError {
            EdgeLog.claude.error("Cannot store a Claude Code session: \(Self.cause(of: error), privacy: .public)")
        } catch {
            EdgeLog.claude.error("Cannot store a Claude Code session: the value does not encode")
        }
    }

    /// The decision for one event. `at` is already clamped. Runs inside the store with the tombstone lock held.
    static func decide(
        _ event: ClaudeHookEvent, topic: Topic, at: Date, terminal: String?, tmux: String? = nil, now: Date, entry: StateEntry?,
        tombstones: inout [Topic: Tombstone]
    ) -> StateUpdate {
        let oldest = now.addingTimeInterval(-tombstoneLifetime)
        tombstones = tombstones.filter { $0.value.recorded > oldest }
        if let tombstone = tombstones[topic], at <= tombstone.end { return .keep }

        // A value that does not decode, or with a time far ahead (a clock change, or a value from another
        // writer), counts as absent.
        let latest = now.addingTimeInterval(maxFutureSkew)
        let stored = entry.flatMap { try? $0.value.decode(ClaudeSession.self) }.flatMap { $0.at > latest ? nil : $0 }
        switch ClaudeSessionMapper.apply(event, at: at, terminal: terminal, tmux: tmux, to: stored) {
        case .publish(let session):
            guard let data = try? EdgeJSON.encoder().encode(session),
                  let value = try? EdgeJSON.decoder().decode(JSONValue.self, from: data) else {
                EdgeLog.claude.error("Cannot store a Claude Code session: the session does not encode")
                return .keep
            }
            return .set(value, ttl: ClaudeSessionMapper.ttl)
        case .delete:
            // The mapper deletes only a row of this session, or no row; the row of another id keeps no tombstone.
            record(topic, end: at, now: now, in: &tombstones)
            return .remove
        case .ignore:
            return .keep
        }
    }

    private static func record(_ topic: Topic, end: Date, now: Date, in tombstones: inout [Topic: Tombstone]) {
        if tombstones[topic] == nil, tombstones.count >= maxTombstones,
           let oldest = tombstones.min(by: { $0.value.recorded < $1.value.recorded })?.key {
            tombstones.removeValue(forKey: oldest)
        }
        // The check above already returned for an end that is not later than the one recorded.
        tombstones[topic] = Tombstone(end: end, recorded: now)
    }

    private static func cause(of error: StateError) -> String {
        switch error {
        case .tooLarge: "the value is too large"
        case .tooManyTopics: "the store holds too many topics"
        case .invalidTTL: "the TTL is not valid"
        }
    }
}
