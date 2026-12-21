import Foundation
import Testing
import LedgeCore

@Suite struct SessionPetStateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ id: String, _ state: ClaudeSessionState, _ age: TimeInterval, _ terminal: String? = nil) throws -> StateEntry {
        let record = ClaudeSession(sessionId: id, project: "Demo", state: state,
                                   since: now.addingTimeInterval(-age), at: now, terminal: terminal)
        let topic = try #require(ClaudeSessionMapper.topic(forSessionID: id))
        let value = try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(record))
        return StateEntry(topic: topic, value: value, updatedAt: now)
    }

    // The pet counts all valid sessions. Only the most recent request sets its tap target.
    @Test func latestRequest() throws {
        let entries = try [
            session("a", .needsYou, 60, "com.example.first"),
            session("b", .working, 5, "com.example.work"),
            session("c", .needsYou, 10, "com.example.last"),
            session("d", .done, 4),
            session("e", .idle, 1),
        ]
        let pet = SessionPetState(entries: entries)
        #expect(pet.states.count == 5)
        #expect(pet.states.count { $0 == .needsYou } == 2)
        #expect(pet.states.contains(.working))
        #expect(pet.terminal == "com.example.last")
        #expect(SessionPetState(entries: entries.reversed()).terminal == pet.terminal)
    }

    // The topic name breaks a tie in the request time.
    @Test func sameTime() throws {
        let a = try session("a", .needsYou, 5, "com.example.a")
        let b = try session("b", .needsYou, 5, "com.example.b")
        #expect(SessionPetState(entries: [a, b]).terminal == "com.example.a")
        #expect(SessionPetState(entries: [b, a]).terminal == "com.example.a")
    }

    // A missing or invalid terminal cannot send a tap to a different session.
    @Test func noTerminal() throws {
        let old = try session("old", .needsYou, 30, "com.example.old")
        for invalid in [nil, "", "/Applications/Calculator.app", "com.example.term;open", String(repeating: "a", count: 256)] {
            let latest = try session("new", .needsYou, 10, invalid)
            #expect(SessionPetState(entries: [old, latest]).terminal == nil)
        }
        let active = try session("active", .working, 0, "com.example.active")
        #expect(SessionPetState(entries: [active]).terminal == nil)
        #expect(SessionPetState(entries: []).states.isEmpty)
    }

    // Ignore invalid values and topics outside the hook namespace.
    @Test func badData() throws {
        var bad = try session("bad", .needsYou, 1)
        bad.value = .string("invalid")
        var foreign = try session("other", .needsYou, 1)
        foreign.topic = try #require(Topic("claude.other"))
        let valid = try session("ok", .done, 2)
        #expect(SessionPetState(entries: [bad, foreign, valid]).states == [.done])
    }
}
