import Foundation

public struct Topic: Sendable, Hashable, Codable, CustomStringConvertible {
    public let name: String

    public init?(_ name: String) {
        guard Topic.isValid(name) else { return nil }
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let topic = Topic(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid topic name"))
        }
        self = topic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }

    public var description: String { name }

    private static func isValid(_ name: String) -> Bool {
        guard (1...128).contains(name.count) else { return false }
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { segment in
            !segment.isEmpty && segment.unicodeScalars.allSatisfy { scalar in
                (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "_" || scalar == "-"
            }
        }
    }
}

public enum TopicPattern: Sendable, Hashable {
    case exact(Topic)
    case prefix(String)
    case all

    public init?(_ text: String) {
        if text == "*" {
            self = .all
        } else if text.hasSuffix(".*") {
            guard Topic(String(text.dropLast(2))) != nil else { return nil }
            self = .prefix(String(text.dropLast()))
        } else if let topic = Topic(text) {
            self = .exact(topic)
        } else {
            return nil
        }
    }

    public func matches(_ topic: Topic) -> Bool {
        switch self {
        case .exact(let expected): return topic == expected
        case .prefix(let prefix): return topic.name.hasPrefix(prefix)
        case .all: return true
        }
    }
}

public struct StateEntry: Sendable, Equatable, Codable {
    public var topic: Topic
    public var value: JSONValue
    public var updatedAt: Date
    public var expiresAt: Date?

    public init(topic: Topic, value: JSONValue, updatedAt: Date, expiresAt: Date? = nil) {
        self.topic = topic
        self.value = value
        self.updatedAt = updatedAt
        self.expiresAt = expiresAt
    }
}

public enum StateChange: Sendable, Equatable {
    case set(StateEntry)
    case removed(Topic)
}

public enum StateError: Error, Sendable, Equatable {
    case tooLarge, tooManyTopics, invalidTTL
}

/// The decision of an `update` body.
public enum StateUpdate: Sendable, Equatable {
    case keep
    case set(JSONValue, ttl: TimeInterval?)
    case remove
}

public actor StateStore {
    public static let maxValueBytes = 262_144
    public static let maxTopics = 1000
    /// 10 years. A larger TTL can overflow a date or a sleep duration.
    public static let maxTTL: TimeInterval = 315_360_000

    private struct Subscriber {
        let pattern: TopicPattern
        let includePrivate: Bool
        let continuation: AsyncStream<StateChange>.Continuation
    }

    private let now: @Sendable () -> Date
    private var entries: [Topic: StateEntry] = [:]
    private var subscribers: [UUID: Subscriber] = [:]
    public private(set) var revision = 0
    /// Like `revision`, but it ignores private topics. The state file holds no private topic.
    public private(set) var publicRevision = 0

    /// Calendar, GitHub and attention topics hold personal data. The socket never sees them, and they never
    /// reach `state.json`.
    public static func isPrivate(_ topic: Topic) -> Bool {
        topic == GitHubInbox.topic || topic.name == "core.attention" || topic.name == "calendar" || topic.name.hasPrefix("calendar.")
    }

    /// A pattern is private when it can match only private topics.
    public static func isPrivate(_ pattern: TopicPattern) -> Bool {
        switch pattern {
        case .exact(let topic): isPrivate(topic)
        case .prefix(let prefix): prefix.hasPrefix("calendar.")
        case .all: false
        }
    }

    /// An `expiresAt` further than `maxTTL` from now is clamped to now plus `maxTTL`.
    public init(now: @escaping @Sendable () -> Date = { Date() }, initial: [StateEntry] = []) {
        self.now = now
        let current = now()
        let latest = current.addingTimeInterval(Self.maxTTL)
        for var entry in initial where !Self.isDue(entry, at: current) && !Self.isPrivate(entry.topic) {
            if let expiresAt = entry.expiresAt, expiresAt > latest { entry.expiresAt = latest }
            entries[entry.topic] = entry
        }
    }

    /// A TTL is above 0 and at most `maxTTL`. A value deeper than `JSONDepth.limit` is too large.
    public func publish(_ topic: Topic, _ value: JSONValue, ttl: TimeInterval? = nil) throws {
        expireDue()
        try write(topic, value, ttl: ttl)
    }

    @discardableResult
    public func delete(_ topic: Topic) -> Bool {
        remove(topic)
    }

    /// Reads, decides and writes one topic with no suspension point between, so no other call can change the
    /// topic in between. The body gets the current entry after due entries are removed. `.set` has the limits
    /// and errors of `publish`; `.remove` of an absent topic and `.keep` change nothing and send no event.
    @discardableResult
    public func update(_ topic: Topic, _ body: @Sendable (StateEntry?) -> StateUpdate) throws -> StateUpdate {
        expireDue()
        let decision = body(entries[topic])
        switch decision {
        case .keep: break
        case .set(let value, let ttl): try write(topic, value, ttl: ttl)
        case .remove: remove(topic)
        }
        return decision
    }

    public func get(_ topic: Topic) -> StateEntry? {
        expireDue()
        return entries[topic]
    }

    public func list(prefix: String?, includePrivate: Bool = true) -> [StateEntry] {
        expireDue()
        let sorted = sortedEntries(includePrivate: includePrivate)
        guard let prefix else { return sorted }
        return sorted.filter { $0.topic.name.hasPrefix(prefix) }
    }

    public func subscribe(_ pattern: TopicPattern, includePrivate: Bool = true) -> AsyncStream<StateChange> {
        expireDue()
        // Above `maxTopics`, so a new subscriber to all topics gets each current entry.
        let (stream, continuation) = AsyncStream<StateChange>.makeStream(bufferingPolicy: .bufferingNewest(4096))
        for entry in sortedEntries(includePrivate: includePrivate) where pattern.matches(entry.topic) {
            continuation.yield(.set(entry))
        }
        let id = UUID()
        subscribers[id] = Subscriber(pattern: pattern, includePrivate: includePrivate, continuation: continuation)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    @discardableResult
    public func expireDue() -> Date? {
        let current = now()
        let due = entries.values.filter { Self.isDue($0, at: current) }.sorted { $0.topic.name < $1.topic.name }
        for entry in due {
            entries.removeValue(forKey: entry.topic)
            bumpRevision(for: entry.topic)
            broadcast(.removed(entry.topic))
        }
        return entries.values.compactMap(\.expiresAt).min()
    }

    public func snapshot(includePrivate: Bool = true) -> [StateEntry] {
        expireDue()
        return sortedEntries(includePrivate: includePrivate)
    }

    private func write(_ topic: Topic, _ value: JSONValue, ttl: TimeInterval?) throws {
        // The comparisons are false for NaN, and infinity is above `maxTTL`.
        if let ttl, !(ttl > 0 && ttl <= Self.maxTTL) { throw StateError.invalidTTL }
        // Before the encode: the encoder recurses once for each level.
        guard JSONDepth.maximum(of: value) <= JSONDepth.limit else { throw StateError.tooLarge }
        guard try LedgeJSON.encoder().encode(value).count <= Self.maxValueBytes else { throw StateError.tooLarge }
        if entries[topic] == nil, entries.count >= Self.maxTopics { throw StateError.tooManyTopics }
        let current = now()
        let entry = StateEntry(topic: topic, value: value, updatedAt: current, expiresAt: ttl.map { current.addingTimeInterval($0) })
        entries[topic] = entry
        bumpRevision(for: topic)
        broadcast(.set(entry))
    }

    @discardableResult
    private func remove(_ topic: Topic) -> Bool {
        guard entries.removeValue(forKey: topic) != nil else { return false }
        bumpRevision(for: topic)
        broadcast(.removed(topic))
        return true
    }

    private func bumpRevision(for topic: Topic) {
        revision += 1
        if !Self.isPrivate(topic) { publicRevision += 1 }
    }

    private static func isDue(_ entry: StateEntry, at date: Date) -> Bool {
        guard let expiresAt = entry.expiresAt else { return false }
        return expiresAt <= date
    }

    private func sortedEntries(includePrivate: Bool = true) -> [StateEntry] {
        entries.values.filter { includePrivate || !Self.isPrivate($0.topic) }.sorted { $0.topic.name < $1.topic.name }
    }

    private func broadcast(_ change: StateChange) {
        let topic: Topic
        switch change {
        case .set(let entry): topic = entry.topic
        case .removed(let removed): topic = removed
        }
        let isPrivate = Self.isPrivate(topic)
        for subscriber in subscribers.values where subscriber.pattern.matches(topic) && (subscriber.includePrivate || !isPrivate) {
            subscriber.continuation.yield(change)
        }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }
}
