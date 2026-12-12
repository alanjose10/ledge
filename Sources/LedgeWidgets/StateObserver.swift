import LedgeCore
import Observation

/// Follows one topic. A view keeps it in `@State` and calls `run` from `.task`, so the subscription ends with the view.
@MainActor @Observable public final class TopicObserver {
    public private(set) var entry: StateEntry?

    @ObservationIgnored private let store: StateStore
    @ObservationIgnored private let topic: Topic

    /// Does not subscribe: SwiftUI can call a view `init` many times and keeps only the first `@State` value.
    public init(store: StateStore, topic: Topic) {
        self.store = store
        self.topic = topic
    }

    /// Follows the topic until the task is cancelled.
    public func run() async {
        let changes = await store.subscribe(.exact(topic))
        // The subscription replays only present values, so a second run must clear a value removed in between.
        entry = await store.get(topic)
        for await change in changes {
            switch change {
            case .set(let new): entry = new
            case .removed: entry = nil
            }
        }
    }
}

/// Follows all topics that match a pattern.
@MainActor @Observable public final class TopicGroupObserver {
    /// Sorted by topic name.
    public private(set) var entries: [StateEntry] = []

    @ObservationIgnored private let store: StateStore
    @ObservationIgnored private let pattern: TopicPattern
    @ObservationIgnored private var byTopic: [Topic: StateEntry] = [:]

    public init(store: StateStore, pattern: TopicPattern) {
        self.store = store
        self.pattern = pattern
    }

    /// Follows the pattern until the task is cancelled.
    public func run() async {
        let changes = await store.subscribe(pattern)
        // The subscription replays only present values, so a second run must drop values removed in between.
        let pattern = pattern
        let current = await store.snapshot().filter { pattern.matches($0.topic) }
        byTopic = Dictionary(uniqueKeysWithValues: current.map { ($0.topic, $0) })
        publish()
        for await change in changes {
            switch change {
            case .set(let new): byTopic[new.topic] = new
            case .removed(let topic): byTopic[topic] = nil
            }
            publish()
        }
    }

    private func publish() {
        entries = byTopic.values.sorted { $0.topic.name < $1.topic.name }
    }
}

/// The config of each generic topic widget.
public struct TopicWidgetConfig: Decodable, Sendable, Equatable {
    public var topic: Topic
    /// Shown dimmed while the topic has no usable value.
    public var placeholder: String?

    public init(topic: Topic, placeholder: String? = nil) {
        self.topic = topic
        self.placeholder = placeholder
    }

    private enum Key: String, CodingKey { case topic, placeholder }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        topic = try c.decode(Topic.self, forKey: .topic)
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder)
    }
}

extension JSONValue {
    var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    var numberValue: Double? {
        if case .number(let number) = self { return number }
        return nil
    }
}
