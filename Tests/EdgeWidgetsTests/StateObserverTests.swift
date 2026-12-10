import Foundation
import Testing
import EdgeCore
@testable import EdgeWidgets

private func topic(_ name: String) -> Topic { Topic(name)! }

/// Checks the condition on the main actor each 10 ms, and gives false after the timeout.
@MainActor private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor private final class Flag {
    var isSet = false
}

@MainActor @Suite struct StateObserverTests {
    // The observer follows publish, a second publish and delete of its topic.
    @Test func topicObserverFollowsTopic() async throws {
        let store = StateStore()
        let observer = TopicObserver(store: store, topic: topic("a.b"))
        let task = Task { await observer.run() }
        defer { task.cancel() }

        #expect(observer.entry == nil)
        try await store.publish(topic("a.b"), .string("one"))
        #expect(await waitUntil { observer.entry?.value == .string("one") })
        try await store.publish(topic("a.b"), .string("two"))
        #expect(await waitUntil { observer.entry?.value == .string("two") })
        await store.delete(topic("a.b"))
        #expect(await waitUntil { observer.entry == nil })
    }

    // A value published before the observer exists arrives when the observer runs.
    @Test func topicObserverSeesExistingValue() async throws {
        let store = StateStore()
        try await store.publish(topic("a.b"), .number(5))
        let observer = TopicObserver(store: store, topic: topic("a.b"))
        let task = Task { await observer.run() }
        defer { task.cancel() }

        #expect(await waitUntil { observer.entry?.value == .number(5) })
    }

    // The group observer keeps only the matching topics, sorted by name, and drops a deleted topic.
    @Test func groupObserverFollowsPrefix() async throws {
        let store = StateStore()
        let observer = TopicGroupObserver(store: store, pattern: TopicPattern("a.*")!)
        let task = Task { await observer.run() }
        defer { task.cancel() }

        try await store.publish(topic("a.y"), .number(1))
        try await store.publish(topic("a.x"), .number(2))
        try await store.publish(topic("b.z"), .number(3))
        #expect(await waitUntil { observer.entries.map(\.topic.name) == ["a.x", "a.y"] })
        await store.delete(topic("a.x"))
        #expect(await waitUntil { observer.entries.map(\.topic.name) == ["a.y"] })
    }

    // A cancel ends run in less than 1 s; later publishes do not change the entry, and run does not keep the observer.
    @Test func runEndsOnCancel() async throws {
        let store = StateStore()
        var observer: TopicObserver? = TopicObserver(store: store, topic: topic("a.b"))
        weak let weakObserver = observer
        let finished = Flag()
        let task = Task { [observer] in
            await observer?.run()
            finished.isSet = true
        }
        try await store.publish(topic("a.b"), .number(0))
        #expect(await waitUntil { observer?.entry?.value == .number(0) })

        task.cancel()
        #expect(await waitUntil(timeout: .seconds(1)) { finished.isSet })

        for index in 1...10 {
            try await store.publish(topic("a.b"), .number(Double(index)))
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(observer?.entry?.value == .number(0))

        observer = nil
        #expect(await waitUntil { weakObserver == nil })
    }
}
