import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

/// The fake world of the DDC tests: one clock, one ordered log of the connector and transport calls, and a queue of replies.
private final class FakeDDC: DDCConnecting, DDCTransport, @unchecked Sendable {
    enum Event: Equatable {
        case connect
        case write(time: TimeInterval, bytes: [UInt8])
        case read(count: Int)
        /// A read of the EDID header.
        case probe
    }

    private struct State {
        var now: TimeInterval = 1000
        var events: [Event] = []
        var replies: [[UInt8]] = []
        var sleeps: [Duration] = []
        var connects = true
        var alive = true
        var screen: EdgeDisplay? = edgeScreen
        var gateOpen = true
        var gateWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    init(replies: [[UInt8]] = [], connects: Bool = true) {
        state.withLock {
            $0.replies = replies
            $0.connects = connects
        }
    }

    var events: [Event] { state.withLock { $0.events } }
    var sleeps: [Duration] { state.withLock { $0.sleeps } }
    var writes: [[UInt8]] {
        events.compactMap { if case .write(_, let bytes) = $0 { bytes } else { nil } }
    }
    var gateWaiting: Int { state.withLock { $0.gateWaiters.count } }
    var screen: EdgeDisplay? { state.withLock { $0.screen } }
    func setScreen(_ screen: EdgeDisplay?) { state.withLock { $0.screen = screen } }
    /// The transport stops its answers, as after an unplug of the Edge. The next connect gives a live one.
    func killTransport() { state.withLock { $0.alive = false } }
    func now() -> TimeInterval { state.withLock { $0.now } }
    func advance(_ seconds: TimeInterval) { state.withLock { $0.now += seconds } }
    func addReplies(_ replies: [[UInt8]]) { state.withLock { $0.replies += replies } }
    func closeGate() { state.withLock { $0.gateOpen = false } }
    func openGate() {
        let waiters = state.withLock {
            $0.gateOpen = true
            defer { $0.gateWaiters = [] }
            return $0.gateWaiters
        }
        for waiter in waiters { waiter.resume() }
    }

    /// Records the duration and moves the clock by it. A closed gate holds the sleep until the test opens it.
    func sleep(_ duration: Duration) async {
        let open = state.withLock {
            $0.sleeps.append(duration)
            $0.now += Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
            return $0.gateOpen
        }
        if !open {
            await withCheckedContinuation { continuation in
                let resumeNow = state.withLock {
                    if $0.gateOpen { return true }
                    $0.gateWaiters.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }
        await Task.yield()
    }

    func connect(ids: DisplayIDs) -> (any DDCTransport)? {
        state.withLock {
            $0.events.append(.connect)
            guard $0.connects else { return nil }
            $0.alive = true
            return self
        }
    }

    func write(address: UInt32, offset: UInt32, bytes: [UInt8]) -> Int32 {
        state.withLock {
            $0.events.append(.write(time: $0.now, bytes: bytes))
            return $0.alive ? 0 : Self.failure
        }
    }

    func read(address: UInt32, offset: UInt32, count: Int) -> (result: Int32, bytes: [UInt8]) {
        state.withLock {
            if address == DDCPacket.edidAddress {
                $0.events.append(.probe)
                return $0.alive ? (0, edgeEDIDHeader) : (Self.failure, [])
            }
            $0.events.append(.read(count: count))
            guard $0.alive, !$0.replies.isEmpty else { return (Self.failure, []) }
            return (0, $0.replies.removeFirst())
        }
    }

    private static let failure = Int32(bitPattern: 0xE00002BC)
}

/// A reply of the Edge to a get of VCP 0x10.
private func reply(current: Int, max: Int) -> [UInt8] {
    let head: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, UInt8(max >> 8), UInt8(max & 0xFF),
                         UInt8(current >> 8), UInt8(current & 0xFF)]
    return head + [head.reduce(0x50, ^)]
}

private let badReply: [UInt8] = [0x6E, 0x80, 0xBE]
private let topic = LevelControl.edgeBrightness.topic
private let getPacket = DDCPacket.get(vcp: DDCPacket.brightness)!
private func setPacket(_ value: Int) -> [UInt8] { DDCPacket.set(vcp: DDCPacket.brightness, value: value)! }
private let edgeScreen = EdgeDisplay(displayID: 4, ids: DisplayIDs(vendor: 0x0E58, product: 0xED00))
/// The first 12 bytes of the EDID of the Edge: the fixed header, the vendor and the product.
private let edgeEDIDHeader: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x0E, 0x58, 0x00, 0xED]

private func makeService(
    _ fake: FakeDDC, store: StateStore = StateStore(), screen: EdgeDisplay? = edgeScreen
) -> EdgeBrightnessService {
    fake.setScreen(screen)
    return EdgeBrightnessService(
        store: store, connector: fake, edge: { fake.screen }, sleep: { await fake.sleep($0) }, now: { fake.now() })
}

private func names(_ events: [FakeDDC.Event]) -> [String] {
    events.map { event in
        switch event {
        case .connect: "connect"
        case .write: "write"
        case .read: "read"
        case .probe: "probe"
        }
    }
}

private func published(_ store: StateStore) async -> JSONValue? { await store.get(topic)?.value }

private func level(_ current: Int, of max: Int) -> JSONValue {
    LevelTopicValue.edgeBrightness(VCPReading(current: current, max: max))
}

/// The values of the brightness topic during `body`, in order. The first one is the value before `body`.
private func values(of store: StateStore, during body: () async -> Void) async -> [JSONValue] {
    let stream = await store.subscribe(.exact(topic))
    await body()
    // The marker is in the stream before the loop starts, so the loop always ends.
    let marker = JSONValue.string("end")
    try? await store.publish(topic, marker)
    var seen: [JSONValue] = []
    for await change in stream {
        guard case .set(let entry) = change else { continue }
        if entry.value == marker { break }
        seen.append(entry.value)
    }
    return seen
}

private func cause(of body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch let error as any FixedCauseError {
        return error.cause
    } catch {
        return "not a FixedCauseError"
    }
}

@Suite struct EdgeBrightnessServiceTests {
    // Checks that start sends one get, waits 40 ms, and publishes the reply of 95 of 100.
    @Test func startReads() async {
        let store = StateStore()
        let fake = FakeDDC(replies: [reply(current: 95, max: 100)])
        let service = makeService(fake, store: store)
        await service.start()
        #expect(await published(store) == .object(["level": .number(0.95), "raw": .number(95), "max": .number(100)]))
        #expect(fake.writes == [getPacket])
        #expect(fake.sleeps == [.milliseconds(40)])
    }

    // Checks that three bad replies publish no-answer after exactly three gets.
    @Test func readFailureNoAnswer() async {
        let store = StateStore()
        let fake = FakeDDC(replies: [badReply, badReply, badReply, reply(current: 95, max: 100)])
        let service = makeService(fake, store: store)
        await service.start()
        #expect(await published(store) == .object(["problem": .string("no-answer")]))
        #expect(fake.writes == [getPacket, getPacket, getPacket])
        #expect(fake.sleeps == [.milliseconds(40), .milliseconds(30), .milliseconds(40), .milliseconds(30), .milliseconds(40)])
    }

    // Checks that a start with no Edge replaces an old level in the store with no-answer.
    @Test func noEdgeReplacesStaleValue() async {
        let old = StateEntry(topic: topic, value: level(50, of: 100), updatedAt: Date())
        let store = StateStore(initial: [old])
        let fake = FakeDDC(connects: false)
        let service = makeService(fake, store: store)
        await service.start()
        #expect(await published(store) == LevelTopicValue.noAnswer)
        #expect(fake.writes.isEmpty)
    }

    // Checks that a start with no Edge screen publishes no-answer and does not connect.
    @Test func noScreenNoAnswer() async {
        let store = StateStore()
        let fake = FakeDDC(replies: [reply(current: 95, max: 100)])
        let service = makeService(fake, store: store, screen: nil)
        await service.start()
        #expect(await published(store) == LevelTopicValue.noAnswer)
        #expect(fake.events.isEmpty)
    }

    // Checks that a final set writes the value, waits 70 ms, reads back and publishes the reply.
    @Test func finalReadsBack() async throws {
        let store = StateStore()
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 30, max: 100)])
        let service = makeService(fake, store: store)
        await service.start()
        try await service.perform(.set(value: 0.3, final: true))
        #expect(await waitUntil { await published(store) == level(30, of: 100) })
        #expect(fake.writes == [getPacket, setPacket(30), getPacket])
        #expect(Array(fake.sleeps.suffix(2)) == [.milliseconds(70), .milliseconds(40)])
    }

    // Checks that a read-back that differs gives one more set and one more read, and no third set.
    @Test func mismatchSetsOnce() async throws {
        let store = StateStore()
        let fake = FakeDDC(replies: [
            reply(current: 95, max: 100), reply(current: 50, max: 100), reply(current: 40, max: 100),
            reply(current: 40, max: 100),
        ])
        let service = makeService(fake, store: store)
        await service.start()
        try await service.perform(.set(value: 0.3, final: true))
        #expect(await waitUntil { await published(store) == level(40, of: 100) })
        // The refresh joins the job chain after the read-back, so a third set would show before its get.
        await service.refresh()
        #expect(fake.writes == [getPacket, setPacket(30), getPacket, setPacket(30), getPacket, getPacket])
    }

    // Checks that each write of many sets is a VCP 0x10 set or get packet.
    @Test func onlyVCP10() async throws {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100)] + Array(repeating: reply(current: 7, max: 100), count: 4))
        let service = makeService(fake)
        await service.start()
        for step in 0..<20 {
            try await service.perform(.set(value: Double(step) / 19, final: step == 19))
            fake.advance(0.005)
        }
        await service.refresh()
        #expect(fake.writes.count > 3)
        for bytes in fake.writes {
            #expect(bytes.count > 2 && bytes[2] == 0x10)
            #expect(bytes.first == 0x84 || bytes.first == 0x82)
        }
    }

    // Checks that sets 5 ms apart reach the Edge at least 50 ms apart, and the last value arrives.
    @Test func dragThrottled() async throws {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 95, max: 100)])
        let service = makeService(fake)
        await service.start()
        for step in 0..<20 {
            try await service.perform(.set(value: Double(step) / 20, final: false))
            fake.advance(0.005)
        }
        await service.refresh()
        #expect(fake.writes.filter { $0.first == 0x84 }.last == setPacket(95))
        let times: [TimeInterval] = fake.events.compactMap {
            if case .write(let time, let bytes) = $0, bytes.first == 0x84 { time } else { nil }
        }
        #expect(times.count > 1)
        for (earlier, later) in zip(times, times.dropFirst()) {
            #expect(later - earlier >= 0.05 - 1e-9)
        }
    }

    // Checks that a set offered while a read waits for its reply writes only after that read.
    @Test func serialI2C() async throws {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 95, max: 100)])
        let service = makeService(fake)
        await service.start()
        fake.closeGate()
        let refresh = Task { await service.refresh() }
        #expect(await waitUntil { fake.gateWaiting == 1 })
        try await service.perform(.set(value: 0.3, final: false))
        fake.openGate()
        await refresh.value
        #expect(await waitUntil { fake.writes.last == setPacket(30) })
        let events = fake.events
        let secondRead = try #require(events.indices.filter { events[$0] == .read(count: 11) }.dropFirst().first)
        let set = try #require(events.firstIndex { if case .write(_, let bytes) = $0 { bytes == setPacket(30) } else { false } })
        #expect(set > secondRead)
    }

    // Checks that a set before any reading throws "no answer" and writes nothing.
    @Test func setBeforeReadFails() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100)])
        let service = makeService(fake)
        #expect(await cause { try await service.perform(.set(value: 0.5, final: true)) } == "no answer")
        #expect(fake.writes.isEmpty)
    }

    // Checks that a set after a failed read throws "no answer" and writes nothing more.
    @Test func setAfterFailureFails() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), badReply, badReply, badReply])
        let service = makeService(fake)
        await service.start()
        await service.refresh()
        let count = fake.writes.count
        #expect(await cause { try await service.perform(.set(value: 0.5, final: true)) } == "no answer")
        #expect(fake.writes.count == count)
    }

    // Checks that the read after a failed read connects again before its get and publishes the level.
    @Test func failureReconnects() async {
        let store = StateStore()
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), badReply, badReply, badReply])
        let service = makeService(fake, store: store)
        await service.start()
        await service.refresh()
        #expect(await published(store) == LevelTopicValue.noAnswer)
        let failedCount = fake.events.count
        fake.addReplies([reply(current: 70, max: 100)])
        await service.refresh()
        let after = Array(fake.events.dropFirst(failedCount))
        #expect(after.first == .connect)
        let isGet: Bool = if case .write(_, let bytes)? = after.dropFirst().first { bytes == getPacket } else { false }
        #expect(isGet)
        #expect(await published(store) == level(70, of: 100))
    }

    // Checks that toggle mute throws "no mute" and writes nothing.
    @Test func toggleMuteRefused() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100)])
        let service = makeService(fake)
        await service.start()
        #expect(await cause { try await service.perform(.toggleMute) } == "no mute")
        #expect(fake.writes == [getPacket])
    }

    // Checks that a change of a different display keeps the connection and sends no DDC command to the Edge.
    @Test func otherDisplayChangeKeepsConnection() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 60, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        let seen = await values(of: store) {
            await service.displayChanged()
            await service.displayChanged()
        }
        #expect(names(fake.events) == ["connect", "write", "read", "probe", "probe"])
        #expect(fake.writes == [getPacket])
        #expect(seen == [level(95, of: 100)])
    }

    // Checks that an Edge with a different display ID gets a new connection before the next get.
    @Test func newDisplayIDReconnects() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 60, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        fake.setScreen(EdgeDisplay(displayID: 5, ids: edgeScreen.ids))
        await service.displayChanged()
        #expect(names(fake.events) == ["connect", "write", "read", "connect", "write", "read"])
        #expect(await published(store) == level(60, of: 100))
        // The new display ID is now the known one, so the next change keeps the connection.
        await service.displayChanged()
        #expect(fake.events.filter { $0 == .connect }.count == 2)
    }

    // Checks that an Edge that is gone publishes no-answer with no connect, and that a set then fails.
    @Test func edgeGoneDropsConnection() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 60, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        fake.setScreen(nil)
        await service.displayChanged()
        #expect(await published(store) == LevelTopicValue.noAnswer)
        #expect(names(fake.events) == ["connect", "write", "read"])
        #expect(await cause { try await service.perform(.set(value: 0.5, final: true)) } == "no answer")
    }

    // Checks that an Edge that comes back with the same display ID gets a new connection and publishes its level.
    @Test func edgeBackReconnects() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 60, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        fake.setScreen(nil)
        await service.displayChanged()
        fake.setScreen(edgeScreen)
        await service.displayChanged()
        #expect(names(fake.events) == ["connect", "write", "read", "connect", "write", "read"])
        #expect(await published(store) == level(60, of: 100))
    }

    // Checks an unplug and a plug between two changes: the display ID is the same, but the old connection is dead.
    // The service connects again, and the topic never shows no-answer.
    @Test func deadConnectionReconnects() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 60, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        fake.killTransport()
        let seen = await values(of: store) { await service.displayChanged() }
        #expect(names(fake.events) == ["connect", "write", "read", "probe", "connect", "write", "read"])
        #expect(seen == [level(95, of: 100), level(60, of: 100)])
    }

    // Checks that a change after a failed read connects again, although the Edge is the same.
    @Test func changeAfterFailureReconnects() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), badReply, badReply, badReply])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        await service.refresh()
        #expect(await published(store) == LevelTopicValue.noAnswer)
        let failedCount = fake.events.count
        fake.addReplies([reply(current: 70, max: 100)])
        await service.displayChanged()
        #expect(names(Array(fake.events.dropFirst(failedCount))) == ["connect", "write", "read"])
        #expect(await published(store) == level(70, of: 100))
    }

    // Checks that a wake with a live connection reads the level again and does not connect again.
    @Test func wakeReadsAgain() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 40, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        await service.didWake()
        #expect(names(fake.events) == ["connect", "write", "read", "probe", "write", "read"])
        #expect(await published(store) == level(40, of: 100))
    }

    // Checks that a wake with a dead connection connects again at once, with no change of the screens.
    @Test func wakeWithDeadConnectionReconnects() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 40, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        fake.killTransport()
        let seen = await values(of: store) { await service.didWake() }
        #expect(names(fake.events) == ["connect", "write", "read", "probe", "connect", "write", "read"])
        #expect(seen == [level(95, of: 100), level(40, of: 100)])
    }

    // Checks that a refresh with a live connection reads again and does not connect again.
    @Test func refreshKeepsConnection() async {
        let fake = FakeDDC(replies: [reply(current: 95, max: 100), reply(current: 20, max: 100)])
        let store = StateStore()
        let service = makeService(fake, store: store)
        await service.start()
        await service.refresh()
        #expect(fake.events.filter { $0 == .connect }.count == 1)
        #expect(await published(store) == level(20, of: 100))
    }
}
