import Foundation
import Testing
@testable import LedgeCore

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

private func collect(_ stream: AsyncStream<StateChange>, count: Int) async -> [StateChange] {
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
            try? await Task.sleep(for: .seconds(2))
            return []
        }
        let first = await group.next() ?? []
        group.cancelAll()
        return first
    }
}

private func topic(_ name: String) -> Topic { Topic(name)! }

@Suite struct StateStoreTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeStore(_ clock: TestClock, initial: [StateEntry] = []) -> StateStore {
        StateStore(now: { clock.now }, initial: initial)
    }

    // Checks which topic names are valid.
    @Test func topicNames() {
        #expect(Topic("a") != nil)
        #expect(Topic("build.status") != nil)
        #expect(Topic("claude.session.3f9a_x-1") != nil)
        for bad in ["", ".a", "a.", "a..b", "A.b", "a b", "a.*", String(repeating: "a", count: 129)] {
            #expect(Topic(bad) == nil, "\(bad)")
        }
        #expect(Topic(String(repeating: "a", count: 128)) != nil)
    }

    // Checks which text forms a pattern accepts and what each pattern matches.
    @Test func patterns() {
        let exact = TopicPattern("a.b")!
        #expect(exact.matches(topic("a.b")))
        #expect(!exact.matches(topic("a.b.c")))
        let prefix = TopicPattern("a.b.*")!
        #expect(prefix == .prefix("a.b."))
        #expect(prefix.matches(topic("a.b.c")))
        #expect(prefix.matches(topic("a.b.c.d")))
        #expect(!prefix.matches(topic("a.b")))
        #expect(!prefix.matches(topic("a.bc")))
        let all = TopicPattern("*")!
        #expect(all == .all)
        #expect(all.matches(topic("x.y")))
        for bad in ["", "a.*.b", "*.a", "a.b*"] {
            #expect(TopicPattern(bad) == nil, "\(bad)")
        }
    }

    // Checks publish, get, and delete results.
    @Test func publishGetDelete() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        try await store.publish(topic("a.b"), .string("v"))
        let entry = await store.get(topic("a.b"))
        #expect(entry?.value == .string("v"))
        #expect(entry?.updatedAt == t0)
        #expect(entry?.expiresAt == nil)
        #expect(await store.delete(topic("a.b")) == true)
        #expect(await store.delete(topic("a.b")) == false)
        #expect(await store.get(topic("a.b")) == nil)
    }

    // Checks that list sorts by topic name and filters by prefix.
    @Test func listIsSortedAndFiltered() async throws {
        let store = makeStore(TestClock(t0))
        try await store.publish(topic("b.x"), .null)
        try await store.publish(topic("a.y"), .null)
        try await store.publish(topic("a.x"), .null)
        #expect(await store.list(prefix: nil).map(\.topic.name) == ["a.x", "a.y", "b.x"])
        #expect(await store.list(prefix: "a.").map(\.topic.name) == ["a.x", "a.y"])
        #expect(await store.snapshot().map(\.topic.name) == ["a.x", "a.y", "b.x"])
    }

    // Checks that an entry expires at its TTL and that expireDue returns the next expiry.
    @Test func ttlExpiry() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        try await store.publish(topic("a"), .null, ttl: 10)
        clock.now = t0.addingTimeInterval(9)
        #expect(await store.get(topic("a")) != nil)
        clock.now = t0.addingTimeInterval(10)
        #expect(await store.get(topic("a")) == nil)
        clock.now = t0
        try await store.publish(topic("a"), .null, ttl: 10)
        try await store.publish(topic("b"), .null, ttl: 30)
        clock.now = t0.addingTimeInterval(10)
        #expect(await store.expireDue() == t0.addingTimeInterval(30))
        clock.now = t0.addingTimeInterval(30)
        #expect(await store.expireDue() == nil)
    }

    // Checks that a publish without TTL clears an earlier TTL.
    @Test func republishClearsTTL() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        try await store.publish(topic("a"), .null, ttl: 10)
        try await store.publish(topic("a"), .null)
        clock.now = t0.addingTimeInterval(60)
        #expect(await store.get(topic("a")) != nil)
    }

    // Checks the size, topic count, and TTL limits.
    @Test func limits() async throws {
        let store = makeStore(TestClock(t0))
        await #expect(throws: StateError.tooLarge) {
            try await store.publish(topic("big"), .string(String(repeating: "x", count: 262_200)))
        }
        for index in 0..<1000 {
            try await store.publish(topic("t\(index)"), .number(Double(index)))
        }
        await #expect(throws: StateError.tooManyTopics) {
            try await store.publish(topic("extra"), .null)
        }
        try await store.publish(topic("t5"), .string("again"))
        await #expect(throws: StateError.invalidTTL) {
            try await store.publish(topic("t5"), .null, ttl: 0)
        }
        await #expect(throws: StateError.invalidTTL) {
            try await store.publish(topic("t5"), .null, ttl: -1)
        }
    }

    // Checks that a subscriber gets current matches first, then later matching changes.
    @Test func subscribeSendsCurrentThenChanges() async throws {
        let store = makeStore(TestClock(t0))
        try await store.publish(topic("a.x"), .number(1))
        let stream = await store.subscribe(TopicPattern("a.*")!)
        try await store.publish(topic("a.y"), .number(2))
        try await store.publish(topic("b.z"), .number(3))
        await store.delete(topic("a.x"))
        let changes = await collect(stream, count: 3)
        #expect(changes.count == 3)
        guard changes.count == 3 else { return }
        #expect(changes[0] == .set(StateEntry(topic: topic("a.x"), value: .number(1), updatedAt: t0, expiresAt: nil)))
        #expect(changes[1] == .set(StateEntry(topic: topic("a.y"), value: .number(2), updatedAt: t0, expiresAt: nil)))
        #expect(changes[2] == .removed(topic("a.x")))
    }

    // Checks that an expiry sends a removed change.
    @Test func expirySendsRemoved() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        try await store.publish(topic("a"), .null, ttl: 5)
        let stream = await store.subscribe(.all)
        clock.now = t0.addingTimeInterval(5)
        await store.expireDue()
        let changes = await collect(stream, count: 2)
        #expect(changes.count == 2)
        guard changes.count == 2 else { return }
        if case .set(let entry) = changes[0] { #expect(entry.topic == topic("a")) } else { Issue.record("expected set") }
        #expect(changes[1] == .removed(topic("a")))
    }

    // Checks that initial entries drop expired ones without a revision change.
    @Test func initialEntriesDropExpired() async throws {
        let clock = TestClock(t0)
        let expired = StateEntry(topic: topic("old"), value: .null, updatedAt: t0.addingTimeInterval(-20), expiresAt: t0.addingTimeInterval(-10))
        let live = StateEntry(topic: topic("live"), value: .bool(true), updatedAt: t0, expiresAt: t0.addingTimeInterval(100))
        let store = makeStore(clock, initial: [expired, live])
        #expect(await store.snapshot() == [live])
        #expect(await store.revision == 0)
        let changes = await collect(await store.subscribe(.all), count: 1)
        #expect(changes == [.set(live)])
    }

    // Checks that each publish and delete adds one to the revision.
    @Test func revisionCounts() async throws {
        let store = makeStore(TestClock(t0))
        #expect(await store.revision == 0)
        try await store.publish(topic("a"), .null)
        #expect(await store.revision == 1)
        await store.delete(topic("a"))
        #expect(await store.revision == 2)
        await store.delete(topic("a"))
        #expect(await store.revision == 2)
    }

    // Checks that a publish that fails still removes due entries.
    @Test func failedPublishExpiresDue() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        try await store.publish(topic("a"), .null, ttl: 5)
        let stream = await store.subscribe(.all)
        clock.now = t0.addingTimeInterval(5)
        await #expect(throws: StateError.invalidTTL) {
            try await store.publish(topic("b"), .null, ttl: 0)
        }
        #expect(await store.revision == 2)
        let changes = await collect(stream, count: 2)
        #expect(changes.last == .removed(topic("a")))
    }

    // Checks that a TTL that is not finite is not valid.
    @Test func nonFiniteTTLIsInvalid() async throws {
        let store = makeStore(TestClock(t0))
        for ttl in [TimeInterval.infinity, -TimeInterval.infinity, TimeInterval.nan] {
            await #expect(throws: StateError.invalidTTL) {
                try await store.publish(topic("a"), .null, ttl: ttl)
            }
        }
        #expect(await store.get(topic("a")) == nil)
    }

    // Checks the TTL bound: 10 years is valid, more is not, and a large TTL never traps.
    @Test func ttlAboveTenYearsIsInvalid() async throws {
        let store = makeStore(TestClock(t0))
        #expect(StateStore.maxTTL == 315_360_000)
        try await store.publish(topic("a"), .null, ttl: 315_360_000)
        #expect(await store.get(topic("a"))?.expiresAt == t0.addingTimeInterval(315_360_000))
        for ttl in [315_360_001, 1e19, 1e300] {
            await #expect(throws: StateError.invalidTTL, "\(ttl)") {
                try await store.publish(topic("b"), .null, ttl: ttl)
            }
        }
        #expect(await store.get(topic("b")) == nil)
    }

    // Checks that an initial expiry further than the TTL bound is clamped to the bound.
    @Test func initialFarExpiryIsClamped() async throws {
        let clock = TestClock(t0)
        let far = [1e19, 1e300].enumerated().map { index, seconds in
            StateEntry(topic: topic("far\(index)"), value: .null, updatedAt: t0, expiresAt: Date(timeIntervalSince1970: seconds))
        }
        let near = StateEntry(topic: topic("near"), value: .null, updatedAt: t0, expiresAt: t0.addingTimeInterval(60))
        let store = makeStore(clock, initial: far + [near])
        let bound = t0.addingTimeInterval(StateStore.maxTTL)
        #expect(await store.get(topic("far0"))?.expiresAt == bound)
        #expect(await store.get(topic("far1"))?.expiresAt == bound)
        #expect(await store.get(topic("near")) == near)
        #expect(await store.expireDue() == t0.addingTimeInterval(60))
    }

    // Checks the depth limit of a value: 32 levels pass, 33 and 400 are too large.
    @Test func valueDepthLimit() async throws {
        func nested(_ depth: Int) -> JSONValue {
            var value = JSONValue.number(1)
            for _ in 0..<depth { value = .array([value]) }
            return value
        }
        let store = makeStore(TestClock(t0))
        try await store.publish(topic("a"), nested(32))
        #expect(await store.get(topic("a"))?.value == nested(32))
        for depth in [33, 400] {
            await #expect(throws: StateError.tooLarge, "\(depth)") {
                try await store.publish(topic("b"), nested(depth))
            }
        }
        #expect(await store.get(topic("b")) == nil)
    }

    // Checks that a new subscriber to all topics gets each current entry when many topics exist.
    @Test func subscriberGetsManyCurrentEntries() async throws {
        let store = makeStore(TestClock(t0))
        for index in 0..<600 {
            try await store.publish(topic("t\(index)"), .number(Double(index)))
        }
        let changes = await collect(await store.subscribe(.all), count: 600)
        #expect(changes.count == 600)
        let topics = changes.compactMap { change -> String? in
            if case .set(let entry) = change { return entry.topic.name } else { return nil }
        }
        #expect(Set(topics).count == 600)
    }

    // Checks the atomic update: set, keep and remove, the limits of publish, and the events and revisions.
    @Test func updateIsAtomicAndSendsEvents() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        let stream = await store.subscribe(.all)

        // Set: the body sees no entry, and the store writes the value with its TTL.
        let set = try await store.update(topic("a")) { entry in entry == nil ? .set(.number(1), ttl: 10) : .keep }
        #expect(set == .set(.number(1), ttl: 10))
        let written = StateEntry(topic: topic("a"), value: .number(1), updatedAt: t0, expiresAt: t0.addingTimeInterval(10))
        #expect(await store.get(topic("a")) == written)
        #expect(await store.revision == 1)

        // Keep: the body sees the entry, and nothing changes.
        let kept = try await store.update(topic("a")) { entry in entry?.value == .number(1) ? .keep : .remove }
        #expect(kept == .keep)
        #expect(await store.get(topic("a")) == written)
        #expect(await store.revision == 1)

        // Remove deletes the entry; a remove of an absent topic does nothing.
        #expect(try await store.update(topic("a")) { _ in .remove } == .remove)
        #expect(await store.get(topic("a")) == nil)
        #expect(await store.revision == 2)
        try await store.update(topic("a")) { _ in .remove }
        #expect(await store.revision == 2)

        // A subscriber gets one set and one removed; the keep and the second remove send nothing.
        #expect(await collect(stream, count: 2) == [.set(written), .removed(topic("a"))])

        // The update removes due entries before the body runs.
        try await store.publish(topic("due"), .null, ttl: 5)
        clock.now = t0.addingTimeInterval(5)
        try await store.update(topic("due")) { entry in
            #expect(entry == nil)
            return .keep
        }

        // The limits of publish apply, with the same errors.
        await #expect(throws: StateError.tooLarge) {
            try await store.update(topic("big")) { _ in .set(.string(String(repeating: "x", count: 262_200)), ttl: nil) }
        }
        var deep = JSONValue.null
        for _ in 0..<33 { deep = .array([deep]) }
        await #expect(throws: StateError.tooLarge) {
            try await store.update(topic("deep")) { [deep] _ in .set(deep, ttl: nil) }
        }
        for ttl in [0, -1, TimeInterval.nan, StateStore.maxTTL + 1] {
            await #expect(throws: StateError.invalidTTL, "\(ttl)") {
                try await store.update(topic("ttl")) { _ in .set(.null, ttl: ttl) }
            }
        }
        for index in 0..<1000 {
            try await store.publish(topic("t\(index)"), .null)
        }
        await #expect(throws: StateError.tooManyTopics) {
            try await store.update(topic("extra")) { _ in .set(.null, ttl: nil) }
        }
        try await store.update(topic("t5")) { _ in .set(.string("again"), ttl: nil) }
        #expect(await store.get(topic("t5"))?.value == .string("again"))
        #expect(await store.get(topic("big")) == nil)
        #expect(await store.get(topic("deep")) == nil)
        #expect(await store.get(topic("ttl")) == nil)
    }

    // Checks that concurrent updates never lose a write: each body reads the value of the update before it.
    @Test func concurrentUpdatesDoNotLoseWrites() async throws {
        let store = makeStore(TestClock(t0))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<200 {
                group.addTask {
                    _ = try? await store.update(topic("n")) { entry in
                        guard case .number(let count)? = entry?.value else { return .set(.number(1), ttl: nil) }
                        return .set(.number(count + 1), ttl: nil)
                    }
                }
            }
        }
        #expect(await store.get(topic("n"))?.value == .number(200))
    }

    // Checks that entry dates encode as seconds and survive JSONValue.decode.
    @Test func entryJSONUsesSeconds() throws {
        let entry = StateEntry(topic: topic("a.b"), value: .object(["k": .number(1)]),
                               updatedAt: t0.addingTimeInterval(0.5), expiresAt: nil)
        let data = try LedgeJSON.encoder().encode(entry)
        let object = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(object["updatedAt"] == .number(t0.timeIntervalSince1970 + 0.5))
        #expect(object["topic"] == .string("a.b"))
        #expect(object["expiresAt"] == nil)
        #expect(try LedgeJSON.decoder().decode(StateEntry.self, from: data) == entry)
        #expect(try object.decode(StateEntry.self) == entry)
    }

    // Checks that snapshot and list leave private entries out when asked.
    @Test func privateTopicsLeaveSnapshot() async throws {
        let store = StateStore()
        try await store.publish(topic("calendar.today"), .number(1))
        try await store.publish(topic("a"), .number(2))
        #expect(await store.snapshot(includePrivate: false).map(\.topic) == [topic("a")])
        #expect(await store.list(prefix: nil, includePrivate: false).map(\.topic) == [topic("a")])
        #expect(await store.snapshot().count == 2)
    }

    // Checks that a subscription with includePrivate false never yields a private change.
    @Test func privateSubscriptionSkips() async throws {
        let store = StateStore()
        let stream = await store.subscribe(.all, includePrivate: false)
        try await store.publish(topic("calendar.today"), .number(1))
        try await store.publish(topic("a"), .number(2))
        let first = await collect(stream, count: 1)
        guard case .set(let entry)? = first.first else {
            Issue.record("no event")
            return
        }
        #expect(entry.topic == topic("a"))
    }

    // Checks that the removal and the expiry of a private topic never reach a subscription with includePrivate false.
    @Test func privateRemovalAndExpirySkip() async throws {
        let clock = TestClock(t0)
        let store = makeStore(clock)
        try await store.publish(topic("calendar.today"), .number(1), ttl: 5)
        try await store.publish(topic("calendar.x"), .number(2))
        let stream = await store.subscribe(.all, includePrivate: false)
        await store.delete(topic("calendar.x"))
        clock.now = t0.addingTimeInterval(5)
        await store.expireDue()
        #expect(await store.get(topic("calendar.today")) == nil)
        try await store.publish(topic("a"), .number(3))
        let first = await collect(stream, count: 1)
        guard case .set(let entry)? = first.first else {
            Issue.record("expected the set of a, got \(first)")
            return
        }
        #expect(entry.topic == topic("a"))
    }

    // Checks that a private entry in the initial list is dropped.
    @Test func privateInitialDropped() async {
        let entry = StateEntry(topic: topic("calendar.today"), value: .null, updatedAt: t0)
        let store = StateStore(now: { t0 }, initial: [entry])
        #expect(await store.get(topic("calendar.today")) == nil)
    }

    // Checks which topics and patterns count as private.
    @Test func privatePatternRule() {
        for name in ["calendar", "calendar.today", "calendar.x.y"] {
            #expect(StateStore.isPrivate(topic(name)))
        }
        for name in ["calendars", "cal.x", "weather.london", "a.calendar"] {
            #expect(!StateStore.isPrivate(topic(name)))
        }
        for text in ["calendar.today", "calendar.*", "calendar.x.*"] {
            #expect(StateStore.isPrivate(TopicPattern(text)!))
        }
        for text in ["*", "cal.*", "weather.*", "calendars.*"] {
            #expect(!StateStore.isPrivate(TopicPattern(text)!))
        }
    }
}
