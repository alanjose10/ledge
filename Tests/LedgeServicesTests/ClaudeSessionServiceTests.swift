import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

private final class ServiceClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date) { current = Mutex(start) }

    var now: Date { current.withLock { $0 } }

    func advance(_ seconds: TimeInterval) { current.withLock { $0.addTimeInterval(seconds) } }
}

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func event(_ name: String, id: String = "S1", tool: String? = nil, source: String? = nil) -> ClaudeHookEvent {
    ClaudeHookEvent(sessionID: id, cwd: "/Users/example/code/proj", eventName: name, toolName: tool, source: source)
}

/// A store and a service on one clock that starts at `t(100)`.
private func makeService() -> (ServiceClock, StateStore, ClaudeSessionService) {
    let clock = ServiceClock(t(100))
    let store = StateStore(now: { clock.now })
    return (clock, store, ClaudeSessionService(store: store, now: { clock.now }))
}

private func topic(_ id: String) -> Topic { Topic("claude.session.\(id)")! }

/// The session in the store for the id, or nil if the topic is absent or does not decode.
private func session(_ store: StateStore, _ id: String = "s1") async -> ClaudeSession? {
    try? await store.get(topic(id))?.value.decode(ClaudeSession.self)
}

private func json(_ session: ClaudeSession) throws -> JSONValue {
    try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(session))
}

@Suite struct ClaudeSessionServiceTests {
    // A single hook feeds the pet and the local inbox without a separate sessions tile.
    @Test func hookFeedsPetAndInbox() async throws {
        let (clock, store, service) = makeService()
        let request = ClaudeHookEvent(sessionID: "s5", eventName: "Notification",
                                      notificationType: "permission_prompt", message: "Allow?")
        await service.handle(request, at: t(95), terminal: "com.apple.Terminal", tmux: nil)

        // The pet can alert the user and activate the terminal.
        let entries = await store.list(prefix: "claude.session.")
        let pet = SessionPetState(entries: entries)
        #expect(pet.states == [.needsYou])
        #expect(pet.terminal == "com.apple.Terminal")

        // The inbox matches the same hook to a local session and shows the request age.
        let record = LocalSessions.Record(pid: 5, sessionId: "s5", cwd: "/demo", name: "Test",
                                          status: "idle", statusUpdatedAt: nil, entrypoint: "cli")
        let hooks = try entries.map { try $0.value.decode(ClaudeSession.self) }
        var inbox = Attention()
        inbox.addLocal(LocalSessions.rows(processes: "5 1 ttys001 00:59 claude", panes: "", clients: "",
                                          records: [record], hooks: hooks, now: clock.now))
        let row = try #require(inbox.rows.first)
        #expect(row.title == "Allow?")
        #expect(row.elapsedText(now: clock.now) == "5s")

        // SessionEnd removes the hook from the store.
        await service.handle(event("SessionEnd", id: "s5"), at: t(99), terminal: nil, tmux: nil)
        #expect(await store.list(prefix: "claude.session.").isEmpty)
    }

    // Checks that the events of one session become one topic with the session TTL.
    @Test func eventsBecomeOneTopic() async {
        let (_, store, service) = makeService()
        await service.handle(event("SessionStart", source: "startup"), at: t(1), terminal: "com.example.term", tmux: nil)
        #expect(await session(store)?.state == .idle)
        await service.handle(event("UserPromptSubmit"), at: t(2), terminal: nil, tmux: nil)

        let current = await session(store)
        #expect(current?.state == .working)
        #expect(current?.at == t(2))
        #expect(current?.since == t(2))
        #expect(current?.project == "proj")
        #expect(current?.terminal == "com.example.term")
        #expect(await store.list(prefix: "claude.").map(\.topic) == [topic("s1")])
        #expect(await store.get(topic("s1"))?.expiresAt == t(100).addingTimeInterval(21_600))
    }

    // Checks that two sessions write two topics and do not change each other.
    @Test func parallelSessionsDoNotOverwrite() async {
        let (_, store, service) = makeService()
        await service.handle(event("UserPromptSubmit", id: "S1"), at: t(1), terminal: nil, tmux: nil)
        await service.handle(event("Stop", id: "S2"), at: t(2), terminal: nil, tmux: nil)
        await service.handle(event("PreToolUse", id: "S1", tool: "Bash"), at: t(3), terminal: nil, tmux: nil)

        #expect(await store.list(prefix: "claude.session.").map(\.topic) == [topic("s1"), topic("s2")])
        #expect(await session(store, "s1")?.state == .working)
        #expect(await session(store, "s1")?.at == t(3))
        #expect(await session(store, "s2")?.state == .done)
        #expect(await session(store, "s2")?.at == t(2))
    }

    // Checks that SessionEnd deletes the topic.
    @Test func sessionEndDeletes() async {
        let (_, store, service) = makeService()
        await service.handle(event("UserPromptSubmit"), at: t(1), terminal: nil, tmux: nil)
        #expect(await session(store) != nil)
        await service.handle(event("SessionEnd"), at: t(2), terminal: nil, tmux: nil)
        #expect(await store.get(topic("s1")) == nil)
    }

    // Checks that an event older than the end does not bring a session back, and a newer one does (Review Focus 2).
    @Test func lateEventAfterEndIsIgnored() async {
        let (_, store, service) = makeService()
        await service.handle(event("UserPromptSubmit"), at: t(1), terminal: nil, tmux: nil)
        await service.handle(event("SessionEnd"), at: t(10), terminal: nil, tmux: nil)

        // The late event and an event at the same time as the end are ignored.
        await service.handle(event("PostToolUse", tool: "Bash"), at: t(9), terminal: nil, tmux: nil)
        #expect(await store.get(topic("s1")) == nil)
        await service.handle(event("Stop"), at: t(10), terminal: nil, tmux: nil)
        #expect(await store.get(topic("s1")) == nil)

        // A later event means that the session continued.
        await service.handle(event("UserPromptSubmit"), at: t(11), terminal: nil, tmux: nil)
        #expect(await session(store)?.state == .working)
        #expect(await session(store)?.at == t(11))
    }

    // Checks the order rules when two events of one session run at the same time (Review Focus 1 and 2).
    @Test func interleavedEventsKeepTheNewestState() async {
        let (_, store, service) = makeService()

        // Stop at t5 and PreToolUse at t4 at one time: the state is done in every round.
        for round in 0..<200 {
            let id = "r\(round)"
            await service.handle(event("UserPromptSubmit", id: id), at: t(1), terminal: nil, tmux: nil)
            let stop = event("Stop", id: id)
            let preToolUse = event("PreToolUse", id: id, tool: "Bash")
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await service.handle(stop, at: t(5), terminal: nil, tmux: nil) }
                group.addTask { await service.handle(preToolUse, at: t(4), terminal: nil, tmux: nil) }
            }
            let current = await session(store, id)
            #expect(current?.state == .done, "round \(round)")
            #expect(current?.at == t(5), "round \(round)")
        }

        // SessionEnd at t5 and PostToolUse at t4 at one time: no topic in every round.
        for round in 0..<200 {
            let id = "e\(round)"
            await service.handle(event("UserPromptSubmit", id: id), at: t(1), terminal: nil, tmux: nil)
            let end = event("SessionEnd", id: id)
            let postToolUse = event("PostToolUse", id: id, tool: "Bash")
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await service.handle(end, at: t(5), terminal: nil, tmux: nil) }
                group.addTask { await service.handle(postToolUse, at: t(4), terminal: nil, tmux: nil) }
            }
            #expect(await store.get(topic(id)) == nil, "round \(round)")
        }
    }

    // Checks the order that the earlier design got wrong: the SessionEnd update runs fully before the older update.
    @Test func sessionEndBeforeOlderUpdate() async {
        let (_, store, service) = makeService()
        await service.handle(event("UserPromptSubmit"), at: t(1), terminal: nil, tmux: nil)
        await service.handle(event("SessionEnd"), at: t(5), terminal: nil, tmux: nil)
        #expect(await store.get(topic("s1")) == nil)
        #expect(await service.tombstoneCount == 1)

        await service.handle(event("PostToolUse", tool: "Bash"), at: t(4), terminal: nil, tmux: nil)
        #expect(await store.get(topic("s1")) == nil)
    }

    // Checks the decision with a tombstone and no stored row: an event not later than the end is refused.
    @Test func decisionRefusesEventsBeforeTheEnd() {
        let end = Tombstone(end: t(5), recorded: t(100))
        var tombstones = [topic("s1"): end]
        for seconds in [4.0, 5.0] {
            let decision = ClaudeSessionService.decide(
                event("PostToolUse", tool: "Bash"), topic: topic("s1"), at: t(seconds), terminal: nil, tmux: nil, now: t(100),
                entry: nil, tombstones: &tombstones)
            #expect(decision == .keep, "\(seconds)")
        }
        #expect(tombstones == [topic("s1"): end])

        // A later event is applied; the tombstone stays for the rest of its 60 s.
        let later = ClaudeSessionService.decide(
            event("UserPromptSubmit"), topic: topic("s1"), at: t(6), terminal: nil, tmux: nil, now: t(100), entry: nil, tombstones: &tombstones)
        guard case .set(let value, let ttl) = later else {
            Issue.record("a later event was not applied")
            return
        }
        #expect(ttl == ClaudeSessionMapper.ttl)
        #expect((try? value.decode(ClaudeSession.self))?.state == .working)
        #expect(tombstones == [topic("s1"): end])

        // After 60 s the tombstone is gone, and the older event is applied.
        let expired = ClaudeSessionService.decide(
            event("PostToolUse", tool: "Bash"), topic: topic("s1"), at: t(4), terminal: nil, tmux: nil, now: t(161), entry: nil,
            tombstones: &tombstones)
        #expect(tombstones.isEmpty)
        guard case .set = expired else {
            Issue.record("an event after the tombstone expired was not applied")
            return
        }
    }

    // Checks when a SessionEnd records a tombstone: on a delete, or with no row; not for the row of another id.
    @Test func decisionRecordsTombstoneOnDeleteOnly() throws {
        let end = event("SessionEnd")

        // No row: the delete records the end.
        var tombstones: [Topic: Tombstone] = [:]
        #expect(ClaudeSessionService.decide(end, topic: topic("s1"), at: t(5), terminal: nil, tmux: nil, now: t(100), entry: nil, tombstones: &tombstones) == .remove)
        #expect(tombstones == [topic("s1"): Tombstone(end: t(5), recorded: t(100))])

        // A row of this session: the delete records the end.
        let own = ClaudeSession(sessionId: "S1", project: "proj", state: .working, since: t(1), at: t(1))
        let ownEntry = StateEntry(topic: topic("s1"), value: try json(own), updatedAt: t(1))
        tombstones = [:]
        #expect(ClaudeSessionService.decide(end, topic: topic("s1"), at: t(5), terminal: nil, tmux: nil, now: t(100), entry: ownEntry, tombstones: &tombstones) == .remove)
        #expect(tombstones[topic("s1")]?.end == t(5))

        // A row of another id on the same topic: no delete and no tombstone.
        let other = ClaudeSession(sessionId: "s1", project: "proj", state: .working, since: t(1), at: t(1))
        let otherEntry = StateEntry(topic: topic("s1"), value: try json(other), updatedAt: t(1))
        tombstones = [:]
        #expect(ClaudeSessionService.decide(end, topic: topic("s1"), at: t(5), terminal: nil, tmux: nil, now: t(100), entry: otherEntry, tombstones: &tombstones) == .keep)
        #expect(tombstones.isEmpty)

        // A SessionEnd older than the row of this session: the session continued, so no tombstone.
        let newer = ClaudeSession(sessionId: "S1", project: "proj", state: .working, since: t(9), at: t(9))
        let newerEntry = StateEntry(topic: topic("s1"), value: try json(newer), updatedAt: t(9))
        #expect(ClaudeSessionService.decide(end, topic: topic("s1"), at: t(5), terminal: nil, tmux: nil, now: t(100), entry: newerEntry, tombstones: &tombstones) == .keep)
        #expect(tombstones.isEmpty)
    }

    // Checks that a stored session with an `at` far in the future counts as absent.
    @Test func storedFutureAtCountsAsAbsent() async throws {
        let (_, store, service) = makeService()
        let future = ClaudeSession(sessionId: "S1", project: "proj", state: .working, since: t(100 + 86_400), at: t(100 + 86_400))
        try await store.publish(topic("s1"), try json(future), ttl: 60)

        await service.handle(event("Stop"), at: t(100), terminal: nil, tmux: nil)
        let current = await session(store)
        #expect(current?.state == .done)
        #expect(current?.at == t(100))
        #expect(current?.since == t(100))
    }

    // Checks that the service forgets an end after 60 s.
    @Test func tombstoneExpires() async {
        let (clock, store, service) = makeService()
        await service.handle(event("SessionEnd"), at: t(10), terminal: nil, tmux: nil)
        clock.advance(61)
        await service.handle(event("PostToolUse", tool: "Bash"), at: t(9), terminal: nil, tmux: nil)
        #expect(await session(store)?.state == .working)
        #expect(await service.tombstoneCount == 0)
    }

    // Checks that the service holds at most 1000 ends, and drops the oldest first.
    @Test func tombstonesAreBounded() async {
        let (clock, store, service) = makeService()
        for index in 0..<1100 {
            await service.handle(event("SessionEnd", id: "x\(index)"), at: t(10), terminal: nil, tmux: nil)
            clock.advance(0.01)
        }
        #expect(await service.tombstoneCount == 1000)
        // The end of x0 is gone, so a late event for it applies; the end of x1099 still holds.
        await service.handle(event("Stop", id: "x0"), at: t(9), terminal: nil, tmux: nil)
        await service.handle(event("Stop", id: "x1099"), at: t(9), terminal: nil, tmux: nil)
        #expect(await session(store, "x0")?.state == .done)
        #expect(await store.get(topic("x1099")) == nil)
    }

    // Checks that an `at` in the future is clamped to now + 5 s, so it cannot block later events.
    @Test func futureAtIsClamped() async {
        let (clock, store, service) = makeService()
        await service.handle(event("UserPromptSubmit"), at: t(100 + 3_600), terminal: nil, tmux: nil)
        #expect(await session(store)?.at == t(105))

        clock.advance(6)
        await service.handle(event("Stop"), at: t(106), terminal: nil, tmux: nil)
        #expect(await session(store)?.state == .done)
        #expect(await session(store)?.at == t(106))
    }

    // Checks that a stored value that is not a session counts as absent.
    @Test func badStoredValueCountsAsAbsent() async throws {
        let (_, store, service) = makeService()
        try await store.publish(topic("s1"), .string("junk"))
        await service.handle(event("Stop"), at: t(1), terminal: nil, tmux: nil)
        let current = await session(store)
        #expect(current?.state == .done)
        #expect(current?.sessionId == "S1")
        #expect(current?.at == t(1))
    }

    // Checks that a session id that gives no valid topic changes nothing.
    @Test func badSessionIDIsIgnored() async {
        let (_, store, service) = makeService()
        await service.handle(event("UserPromptSubmit", id: String(repeating: "a", count: 200)), at: t(1), terminal: nil, tmux: nil)
        await service.handle(event("UserPromptSubmit", id: ""), at: t(1), terminal: nil, tmux: nil)
        #expect(await store.snapshot().isEmpty)
        #expect(await store.revision == 0)
    }

    // Checks that a store error does not reach the caller and writes nothing.
    @Test func storeErrorIsSwallowed() async throws {
        let (_, store, service) = makeService()
        for index in 0..<StateStore.maxTopics {
            try await store.publish(Topic("t\(index)")!, .null)
        }
        await service.handle(event("UserPromptSubmit"), at: t(1), terminal: nil, tmux: nil)
        #expect(await store.get(topic("s1")) == nil)
        #expect(await store.snapshot().count == StateStore.maxTopics)
    }
}
