import Foundation
import Synchronization
import Testing
import EdgeCore
@testable import EdgeServices

/// A backend with a settable result. It records each command, counts each query and each permission request,
/// and can hang until `release` with no answer to cancellation, as a script that waits for the prompt does.
private final class FakeBackend: NowPlayingBackend {
    private struct State {
        var result: BackendResult
        var commands: [MediaCommand] = []
        var queries = 0
        var requests = 0
        var resultAfterRequest: BackendResult?
        var queryHangs = false
        var hung: [CheckedContinuation<Void, Never>] = []
    }

    let source: MusicSource = .chrome
    private let state: Mutex<State>
    private let sendError: (any Error)?
    private let queryDelay: Duration?
    private let sendHangs: Bool

    init(
        _ result: BackendResult = .notRunning, sendError: (any Error)? = nil, queryDelay: Duration? = nil,
        queryHangs: Bool = false, sendHangs: Bool = false
    ) {
        var initial = State(result: result)
        initial.queryHangs = queryHangs
        state = Mutex(initial)
        self.sendError = sendError
        self.queryDelay = queryDelay
        self.sendHangs = sendHangs
    }

    var result: BackendResult {
        get { state.withLock { $0.result } }
        set { state.withLock { $0.result = newValue } }
    }

    var commands: [MediaCommand] { state.withLock { $0.commands } }
    var queries: Int { state.withLock { $0.queries } }
    var requests: Int { state.withLock { $0.requests } }

    var queryHangs: Bool {
        get { state.withLock { $0.queryHangs } }
        set { state.withLock { $0.queryHangs = newValue } }
    }
    /// The calls that hang now.
    var hanging: Int { state.withLock { $0.hung.count } }

    func query() async -> BackendResult {
        state.withLock { $0.queries += 1 }
        if state.withLock({ $0.queryHangs }) { await hang() }
        if let queryDelay { try? await Task.sleep(for: queryDelay) }
        return result
    }

    func send(_ command: MediaCommand) async throws {
        state.withLock { $0.commands.append(command) }
        if sendHangs { await hang() }
        if let sendError { throw sendError }
    }

    /// A request sets `resultAfterRequest` as the result, as a user who allows the prompt does.
    var resultAfterRequest: BackendResult? {
        get { state.withLock { $0.resultAfterRequest } }
        set { state.withLock { $0.resultAfterRequest = newValue } }
    }

    func requestPermission() async {
        state.withLock { state in
            state.requests += 1
            if let next = state.resultAfterRequest { state.result = next }
        }
    }

    /// Ends each hung call.
    func release() {
        let hung = state.withLock { state in
            defer { state.hung = [] }
            return state.hung
        }
        hung.forEach { $0.resume() }
    }

    private func hang() async {
        await withCheckedContinuation { continuation in
            state.withLock { $0.hung.append(continuation) }
        }
    }
}

private struct OtherError: Error {}

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private let shortSleep: NowPlayingService.Sleep = { _ in try await Task.sleep(for: .milliseconds(50)) }

private func track(_ title: String, playing: Bool? = nil, position: Double? = nil, at: Date? = t0) -> BackendResult {
    .info(NowPlayingInfo(
        source: .chrome, playing: playing, title: title, artist: "Artist", duration: 215, position: position,
        positionAt: position == nil ? nil : at))
}

private func current(_ store: StateStore) async throws -> NowPlayingInfo? {
    guard let entry = await store.get(NowPlayingService.topic) else { return nil }
    return try entry.value.decode(NowPlayingInfo.self)
}

/// Starts the poll and waits until the first refresh published the topic.
private func startAndWaitForTopic(_ service: NowPlayingService, _ store: StateStore) async throws {
    await service.start()
    let start = ContinuousClock.now
    while await store.get(NowPlayingService.topic) == nil, ContinuousClock.now - start < .seconds(2) {
        try await Task.sleep(for: .milliseconds(5))
    }
}

private func cause(_ body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch {
        return (error as? any FixedCauseError)?.cause ?? "not a fixed cause"
    }
}

@Suite struct NowPlayingServiceTests {
    // Checks that the info of the source goes to core.now-playing.
    @Test func publishesActiveSource() async throws {
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [FakeBackend(track("Song", playing: true))])
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(NowPlayingService.topic.name == "core.now-playing")
        #expect(info.source == .chrome)
        #expect(info.title == "Song")
        #expect(info.playing == true)
    }

    // Checks that no topic exists when nothing runs, and that the topic goes when the source stops (Review Focus 5).
    @Test func nothingRunsMeansNoTopic() async throws {
        let store = StateStore()
        let backend = FakeBackend()
        let service = NowPlayingService(store: store, backends: [backend])
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)
        #expect(await store.revision == 0)

        backend.result = track("Song")
        await service.refresh()
        #expect(try await current(store)?.title == "Song")

        backend.result = .notRunning
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)

        // A failed query and a source that plays nothing also remove the topic.
        // A source that plays nothing or that is denied replaces the info at once. A failed query does not (see
        // failedPollKeepsTheInfo).
        for result in [BackendResult.nothingPlays] {
            backend.result = track("Song")
            await service.refresh()
            backend.result = result
            await service.refresh()
            #expect(await store.get(NowPlayingService.topic) == nil)
        }
    }

    // Checks that a denied permission shows as an info with the permission field and no playing field.
    @Test func permissionDeniedIsShown() async throws {
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [FakeBackend(.permissionDenied)])
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(info.source == .chrome)
        #expect(info.permission == "denied")
        #expect(info.playing == nil)
        #expect(info.title == nil)
    }

    // Checks that a permission with no answer yet shows as "ask", and that a real denial replaces it with "denied".
    @Test func permissionNotDeterminedIsShownAsAsk() async throws {
        let store = StateStore()
        let backend = FakeBackend(.permissionNotDetermined)
        let service = NowPlayingService(store: store, backends: [backend])
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(info.source == .chrome)
        #expect(info.permission == "ask")
        #expect(info.playing == nil)
        #expect(info.title == nil)
        backend.result = .permissionDenied
        await service.refresh()
        #expect(try await current(store)?.permission == "denied")
        backend.result = .permissionNotDetermined
        await service.refresh()
        #expect(try await current(store)?.permission == "ask")
    }

    // Checks that a toggle with no answer yet asks for the permission first, and that no command goes out (F4).
    @Test func toggleBeforeAnswerRequestsPermission() async throws {
        let backend = FakeBackend(.permissionNotDetermined)
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        try await startAndWaitForTopic(service, store)
        // Next and previous do not ask, and nothing goes out.
        #expect(await cause { try await service.send(.next) } == "nothing plays")
        #expect(await cause { try await service.send(.previous) } == "nothing plays")
        #expect(backend.requests == 0)
        // The user does not answer: no command goes out.
        #expect(await cause { try await service.send(.toggle) } == "nothing plays")
        #expect(backend.requests == 1)
        #expect(backend.commands.isEmpty)
        // The user allows it: the refresh after the request shows the tab, and the command goes out.
        backend.resultAfterRequest = track("Song")
        try await service.send(.toggle)
        #expect(backend.requests == 2)
        #expect(backend.commands == [.toggle])
        await service.stop()
    }

    // Checks that the same info with a position that advanced by the real time is not published again.
    @Test func unchangedInfoIsNotPublishedAgain() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song", playing: true, position: 42.5, at: t0))
        let service = NowPlayingService(store: store, backends: [backend])
        await service.refresh()
        let revision = await store.revision
        #expect(revision == 1)

        backend.result = track("Song", playing: true, position: 47.5, at: t0.addingTimeInterval(5))
        await service.refresh()
        #expect(await store.revision == revision)
        // A drift of less than 2 s is not a seek.
        backend.result = track("Song", playing: true, position: 53.9, at: t0.addingTimeInterval(10))
        await service.refresh()
        #expect(await store.revision == revision)
    }

    // Checks that a position jump of 30 s is published.
    @Test func seekIsPublished() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song", playing: true, position: 42.5, at: t0))
        let service = NowPlayingService(store: store, backends: [backend])
        await service.refresh()
        let revision = await store.revision

        backend.result = track("Song", playing: true, position: 77.5, at: t0.addingTimeInterval(5))
        await service.refresh()
        #expect(await store.revision == revision + 1)
        #expect(try await current(store)?.position == 77.5)
    }

    // Checks that a position with no time gets the time of the refresh.
    @Test func positionGetsATime() async throws {
        let store = StateStore()
        let t1 = t0.addingTimeInterval(60)
        let backend = FakeBackend(track("Song", position: 10, at: nil))
        let service = NowPlayingService(store: store, backends: [backend], now: { t1 })
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(info.position == 10)
        #expect(info.positionAt == t1)
    }

    // Checks that an artwork URL above the limit is dropped before the publish.
    @Test func longArtworkIsDropped() async throws {
        let store = StateStore()
        let url = "https://example.com/" + String(repeating: "a", count: 3000)
        let backend = FakeBackend(.info(NowPlayingInfo(source: .chrome, title: "Song", artworkUrl: url)))
        let service = NowPlayingService(store: store, backends: [backend])
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(info.title == "Song")
        #expect(info.artworkUrl == nil)
    }

    // Checks that a command goes to the source, and that a refresh follows.
    @Test func sendGoesToActiveSource() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song"))
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        await service.start()
        let start = ContinuousClock.now
        while await store.get(NowPlayingService.topic) == nil, ContinuousClock.now - start < .seconds(1) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let queries = backend.queries

        try await service.send(.next)
        #expect(backend.commands == [.next])
        #expect(backend.queries == queries + 1)
        // A query that was not denied asks for no permission.
        #expect(backend.requests == 0)
        await service.stop()
    }

    // Checks that a send on a service that does not poll refreshes nothing, so nothing publishes after stop.
    @Test func sendWithNoPollDoesNotRefresh() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song"))
        let service = NowPlayingService(store: store, backends: [backend])
        await service.refresh()
        await store.delete(NowPlayingService.topic)
        try await service.send(.next)
        #expect(backend.commands == [.next])
        #expect(backend.queries == 1)
        #expect(await store.get(NowPlayingService.topic) == nil)
    }

    // Checks that a command with no active source throws the fixed cause, and that the backend does not get it.
    @Test func sendWithNothingActiveThrows() async throws {
        let backend = FakeBackend()
        let service = NowPlayingService(store: StateStore(), backends: [backend])
        await service.refresh()
        #expect(await cause { try await service.send(.toggle) } == "nothing plays")
        #expect(backend.commands.isEmpty)
    }

    // Checks that the fixed cause of a backend error passes through, and that another error becomes "media failed".
    @Test func sendFailureIsFixedCause() async throws {
        let fixed = FakeBackend(track("Song"), sendError: MediaKeyNotSent())
        let fixedService = NowPlayingService(store: StateStore(), backends: [fixed])
        await fixedService.refresh()
        #expect(await cause { try await fixedService.send(.toggle) } == "media key not sent")
        #expect(fixed.commands == [.toggle])

        let other = FakeBackend(track("Song"), sendError: OtherError())
        let otherService = NowPlayingService(store: StateStore(), backends: [other])
        await otherService.refresh()
        #expect(await cause { try await otherService.send(.toggle) } == "media failed")
    }

    // Checks that a toggle after a denied query asks the backend for the permission first, and other commands do not.
    @Test func toggleAfterDenialRequestsPermission() async throws {
        let backend = FakeBackend(.permissionDenied)
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        try await startAndWaitForTopic(service, store)
        #expect(await cause { try await service.send(.next) } == "nothing plays")
        #expect(backend.requests == 0)
        // The user does not allow it: the refresh is still denied, so the command does not go out.
        #expect(await cause { try await service.send(.toggle) } == "nothing plays")
        #expect(backend.requests == 1)
        #expect(backend.commands.isEmpty)

        // The user allows it: the refresh after the request shows the tab, and the command goes out.
        backend.resultAfterRequest = track("Song")
        let queries = backend.queries
        try await service.send(.toggle)
        #expect(backend.requests == 2)
        // The refresh before the command, and the refresh after it.
        #expect(backend.queries == queries + 2)
        #expect(backend.commands == [.toggle])
        // The service forwards a direct request to each backend.
        await service.requestPermission()
        #expect(backend.requests == 3)
        await service.stop()
    }

    // Checks that a stopped service does not refresh in the denied path, so the command does not go out.
    @Test func deniedToggleOnStoppedServiceDoesNotRefresh() async throws {
        let backend = FakeBackend(.permissionDenied)
        backend.resultAfterRequest = track("Song")
        let service = NowPlayingService(store: StateStore(), backends: [backend])
        await service.refresh()
        #expect(await cause { try await service.send(.toggle) } == "nothing plays")
        #expect(backend.requests == 1)
        #expect(backend.queries == 1)
        #expect(backend.commands.isEmpty)
    }

    // Checks that the denied path waits for a refresh in flight, then runs one refresh of its own (M1).
    @Test func deniedToggleWaitsForRefreshInFlight() async throws {
        let backend = FakeBackend(.permissionDenied, queryDelay: .milliseconds(150))
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        try await startAndWaitForTopic(service, store)
        let before = backend.queries
        let inFlight = Task { await service.refresh() }
        while backend.queries == before { try await Task.sleep(for: .milliseconds(2)) }
        // The query in flight reads the result after its delay; only a refresh after the request is sure to see the tab.
        backend.resultAfterRequest = track("Song")
        try await service.send(.toggle)
        await inFlight.value
        #expect(backend.commands == [.toggle])
        // The query in flight, the own refresh, and the refresh after the command.
        #expect(backend.queries == before + 3)
        await service.stop()
    }

    // Checks that a stop during the settle wait ends the send with no refresh after it (M2).
    @Test func stopDuringSettleSkipsTheRefresh() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song"))
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        try await startAndWaitForTopic(service, store)
        let queries = backend.queries
        let send = Task { try await service.send(.next) }
        while backend.commands.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        await service.stop()
        try await send.value
        #expect(backend.queries == queries)
        #expect(await store.get(NowPlayingService.topic) == nil)
    }

    // Checks that a failed poll keeps the earlier info while it is at most 15 s old (I1).
    @Test func failedPollKeepsTheInfo() async throws {
        let store = StateStore()
        let clock = FakeClock()
        let t0 = clock.now
        let backend = FakeBackend(track("Song"))
        let service = NowPlayingService(store: store, backends: [backend], now: { clock.now })
        await service.refresh()

        // A failed poll at t5, and a toggle at t6: the key goes out and the topic keeps the title.
        backend.result = .failed
        clock.now = t0 + 5
        await service.refresh()
        clock.now = t0 + 6
        try await service.send(.toggle)
        #expect(backend.commands == [.toggle])
        #expect(try await current(store)?.title == "Song")

        // Failed polls at t10 and t15 keep it too; at t16 the info is too old for a key.
        for time in [10.0, 15] {
            clock.now = t0 + time
            await service.refresh()
            #expect(try await current(store)?.title == "Song")
        }
        clock.now = t0 + 16
        #expect(await cause { try await service.send(.toggle) } == "nothing plays")
        #expect(backend.commands == [.toggle])
        // The first refresh after the info is older than 15 s removes the topic.
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)
    }

    // Checks that a failed poll keeps a denied entry for up to 15 s, so the first toggle still asks (round 3).
    @Test func failedPollKeepsTheDenial() async throws {
        let store = StateStore()
        let clock = FakeClock()
        let t0 = clock.now
        let backend = FakeBackend(.permissionDenied)
        let service = NowPlayingService(store: store, backends: [backend], now: { clock.now })
        await service.refresh()

        backend.result = .failed
        clock.now = t0 + 5
        await service.refresh()
        #expect(try await current(store)?.permission == "denied")
        // The denial is still known, so a toggle asks for the permission (no poll runs, so no key goes out).
        #expect(await cause { try await service.send(.toggle) } == "nothing plays")
        #expect(backend.requests == 1)

        clock.now = t0 + 15
        await service.refresh()
        #expect(try await current(store)?.permission == "denied")
        // The first refresh after the entry is older than 15 s removes the topic.
        clock.now = t0 + 16
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)
    }

    // Checks that a refresh that ends after stop writes nothing, so no stale topic stays (round 3).
    @Test func refreshAfterStopWritesNothing() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song"), queryDelay: .milliseconds(150))
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        try await startAndWaitForTopic(service, store)
        let before = backend.queries
        let inFlight = Task { await service.refresh() }
        while backend.queries == before { try await Task.sleep(for: .milliseconds(2)) }
        await service.stop()
        #expect(await store.get(NowPlayingService.topic) == nil)
        await inFlight.value
        #expect(backend.queries == before + 1)
        #expect(await store.get(NowPlayingService.topic) == nil)
        #expect(await store.revision == 2)

        // A new start writes again.
        try await startAndWaitForTopic(service, store)
        #expect(try await current(store)?.title == "Song")
        await service.stop()
    }

    // Checks that a timed-out poll also keeps the earlier info, and that a denied query replaces it at once.
    @Test func timeoutKeepsTheInfoAndDenialDoesNot() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song"))
        let service = NowPlayingService(store: store, backends: [backend], sleep: shortSleep)
        await service.refresh()

        // The next query hangs past the limit: the info and the controls stay.
        backend.queryHangs = true
        await service.refresh()
        #expect(try await current(store)?.title == "Song")
        backend.queryHangs = false
        try await service.send(.toggle)
        #expect(backend.commands == [.toggle])
        while backend.hanging == 0 { try await Task.sleep(for: .milliseconds(5)) }
        backend.release()

        // A denied query replaces the info at once.
        backend.result = .permissionDenied
        await service.refresh()
        let denied = try #require(try await current(store))
        #expect(denied.permission == "denied")
        #expect(denied.title == nil)
        #expect(await cause { try await service.send(.next) } == "nothing plays")
    }

    // Checks that a second send while one runs throws "busy" and does not reach the backend.
    @Test func secondSendIsBusy() async throws {
        let backend = FakeBackend(track("Song"), sendHangs: true)
        let service = NowPlayingService(store: StateStore(), backends: [backend], limit: .seconds(30))
        await service.refresh()

        let first = Task { try await service.send(.toggle) }
        while backend.hanging == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await cause { try await service.send(.next) } == "busy")
        #expect(backend.commands == [.toggle])

        backend.release()
        try await first.value
        // The flag cleared after the first send.
        let second = Task { try await service.send(.next) }
        while backend.hanging == 0 { try await Task.sleep(for: .milliseconds(5)) }
        backend.release()
        try await second.value
        #expect(backend.commands == [.toggle, .next])
    }

    // Checks that a backend that never answers cannot stall the refresh or the send.
    @Test func hungBackendTimesOut() async throws {
        let store = StateStore()
        let queryHangs = FakeBackend(track("Song"), queryHangs: true)
        let service = NowPlayingService(store: store, backends: [queryHangs], sleep: shortSleep)
        await service.refresh()
        #expect(queryHangs.queries == 1)
        #expect(await store.get(NowPlayingService.topic) == nil)
        // The flag cleared, so a second refresh queries again.
        await service.refresh()
        #expect(queryHangs.queries == 2)

        let sendHangs = FakeBackend(track("Song"), sendHangs: true)
        let sendService = NowPlayingService(store: StateStore(), backends: [sendHangs], sleep: shortSleep)
        await sendService.refresh()
        #expect(await cause { try await sendService.send(.toggle) } == "timed out")
        // The busy flag cleared after the timeout.
        #expect(await cause { try await sendService.send(.next) } == "timed out")
        #expect(sendHangs.commands == [.toggle, .next])

        while queryHangs.hanging < 2 || sendHangs.hanging < 2 { try await Task.sleep(for: .milliseconds(5)) }
        queryHangs.release()
        sendHangs.release()
    }

    // Checks that stop returns at once while a backend query hangs.
    @Test func stopReturnsWhileBackendHangs() async throws {
        let backend = FakeBackend(track("Song"), queryHangs: true)
        let service = NowPlayingService(store: StateStore(), backends: [backend], limit: .seconds(30))
        await service.start()
        while backend.hanging == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let start = ContinuousClock.now
        await service.stop()
        #expect(ContinuousClock.now - start < .seconds(1))
        backend.release()
    }

    // Checks that a time limit whose sleep fails ends the wait, and does not wait for the work.
    @Test func sleepErrorEndsTheWait() async throws {
        let backend = FakeBackend(queryHangs: true)
        let value = await NowPlayingService.withLimit(.seconds(30), sleep: { _ in throw OtherError() }) {
            await backend.query()
        }
        #expect(value == nil)
        while backend.hanging == 0 { try await Task.sleep(for: .milliseconds(5)) }
        backend.release()
    }

    // Checks that stop deletes the topic, and that start deletes an old topic before the first refresh.
    @Test func stopDeletesTheTopic() async throws {
        let store = StateStore()
        try await store.publish(NowPlayingService.topic, .string("old"))
        let backend = FakeBackend(.notRunning)
        let service = NowPlayingService(store: store, backends: [backend], interval: .milliseconds(20))
        await service.start()
        let start = ContinuousClock.now
        while backend.queries == 0, ContinuousClock.now - start < .seconds(1) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await store.get(NowPlayingService.topic) == nil)

        backend.result = track("Song")
        while await store.get(NowPlayingService.topic) == nil, ContinuousClock.now - start < .seconds(2) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(try await current(store)?.title == "Song")
        await service.stop()
        #expect(await store.get(NowPlayingService.topic) == nil)
    }

    // Checks that the poll follows a change in less than 1 s, that a second start makes no second loop, and that stop ends the loop.
    @Test func pollRefreshes() async throws {
        let store = StateStore()
        let backend = FakeBackend()
        let service = NowPlayingService(store: store, backends: [backend], interval: .milliseconds(50))
        await service.start()
        await service.start()
        backend.result = track("Song")
        let start = ContinuousClock.now
        while await store.get(NowPlayingService.topic) == nil, ContinuousClock.now - start < .seconds(1) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await current(store)?.title == "Song")

        // One loop queries about once each 50 ms; two loops would query about twice as often.
        let before = backend.queries
        try await Task.sleep(for: .milliseconds(500))
        #expect(backend.queries - before <= 13)

        await service.stop()
        let stopped = backend.queries
        try await Task.sleep(for: .milliseconds(200))
        #expect(backend.queries == stopped)
    }

    // Checks that a title of 1000 characters is 300 in the store.
    @Test func longTextIsCut() async throws {
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [FakeBackend(track(String(repeating: "x", count: 1000)))])
        await service.refresh()
        #expect(try await current(store)?.title?.count == 300)
    }

    // Checks that the topic carries "controls": "accessibility" after a command failed for the Accessibility
    // permission, while the permission stays absent at each refresh.
    @Test func accessibilityFailureShowsInTopic() async throws {
        let store = StateStore()
        let accessibility = FakeAccessibility(granted: false)
        let backend = FakeBackend(track("Song"), sendError: AccessibilityNecessary())
        let service = NowPlayingService(store: store, backends: [backend], accessibility: accessibility)

        // With no failed command, a refresh reads no permission and the field is absent.
        await service.refresh()
        #expect(try await current(store)?.controls == nil)
        #expect(accessibility.reads == 0)

        // The command fails with the fixed cause. The next refresh reads the permission and sets the field.
        #expect(await cause { try await service.send(.toggle) } == "accessibility permission necessary")
        await service.refresh()
        let blocked = try #require(try await current(store))
        #expect(blocked.controls == "accessibility")
        #expect(blocked.title == "Song")
        #expect(accessibility.reads == 1)

        // The permission is still absent at the next refresh: the field stays.
        await service.refresh()
        #expect(try await current(store)?.controls == "accessibility")

        // The permission is present at a refresh: the field goes away and stays away.
        accessibility.granted = true
        await service.refresh()
        #expect(try await current(store)?.controls == nil)
        accessibility.granted = false
        let reads = accessibility.reads
        await service.refresh()
        #expect(try await current(store)?.controls == nil)
        #expect(accessibility.reads == reads)
    }

    // Checks that a command failed for another cause, or a command that worked, sets no field.
    @Test func otherOutcomesSetNoAccessibilityField() async throws {
        let store = StateStore()
        let accessibility = FakeAccessibility(granted: false)
        let failing = FakeBackend(track("Song"), sendError: MediaKeyNotSent())
        let service = NowPlayingService(store: store, backends: [failing], accessibility: accessibility)
        await service.refresh()
        #expect(await cause { try await service.send(.next) } == "media key not sent")
        await service.refresh()
        #expect(try await current(store)?.controls == nil)

        let working = FakeBackend(track("Song"))
        let workingService = NowPlayingService(store: store, backends: [working], accessibility: accessibility)
        await workingService.refresh()
        try await workingService.send(.next)
        await workingService.refresh()
        #expect(try await current(store)?.controls == nil)
        #expect(accessibility.reads == 0)
    }

    // Checks that while the poll runs, the failed command refreshes at once, so the widget shows the hint.
    @Test func accessibilityFailureRefreshesWhilePolling() async throws {
        let store = StateStore()
        let backend = FakeBackend(track("Song"), sendError: AccessibilityNecessary())
        let service = NowPlayingService(
            store: store, backends: [backend], interval: .seconds(3600), accessibility: FakeAccessibility(granted: false))
        try await startAndWaitForTopic(service, store)
        let queries = backend.queries
        #expect(await cause { try await service.send(.toggle) } == "accessibility permission necessary")
        #expect(backend.queries == queries + 1)
        #expect(try await current(store)?.controls == "accessibility")
        await service.stop()
    }

    // Checks that a refresh while one is in flight returns at once and queries nothing.
    @Test func overlappingRefreshesDoNotInterleave() async throws {
        let backend = FakeBackend(track("Song"), queryDelay: .milliseconds(100))
        let service = NowPlayingService(store: StateStore(), backends: [backend])
        async let first: Void = service.refresh()
        async let second: Void = service.refresh()
        _ = await (first, second)
        #expect(backend.queries == 1)
    }
}
