import Foundation
import Testing
import EdgeCore
@testable import EdgeServices

/// A backend with a settable result. It records each command and counts each query.
private final class FakeBackend: NowPlayingBackend, @unchecked Sendable {
    let source: MusicSource
    private let lock = NSLock()
    private var _result: BackendResult
    private var _commands: [MediaCommand] = []
    private var _queries = 0
    private let sendSucceeds: Bool
    private let queryDelay: Duration?

    init(_ source: MusicSource, _ result: BackendResult = .notRunning, sendSucceeds: Bool = true, queryDelay: Duration? = nil) {
        self.source = source
        _result = result
        self.sendSucceeds = sendSucceeds
        self.queryDelay = queryDelay
    }

    var result: BackendResult {
        get { lock.withLock { _result } }
        set { lock.withLock { _result = newValue } }
    }

    var commands: [MediaCommand] { lock.withLock { _commands } }
    var queries: Int { lock.withLock { _queries } }

    func query() async -> BackendResult {
        lock.withLock { _queries += 1 }
        if let queryDelay { try? await Task.sleep(for: queryDelay) }
        return result
    }

    func send(_ command: MediaCommand) async -> Bool {
        lock.withLock { _commands.append(command) }
        return sendSucceeds
    }
}

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func track(
    _ source: MusicSource, _ title: String, playing: Bool = true, position: Double? = nil, at: Date = t0
) -> BackendResult {
    .info(NowPlayingInfo(
        source: source, playing: playing, title: title, artist: "Artist", duration: 215, position: position,
        positionAt: position == nil ? nil : at))
}

private func current(_ store: StateStore) async throws -> NowPlayingInfo? {
    guard let entry = await store.get(NowPlayingService.topic) else { return nil }
    return try entry.value.decode(NowPlayingInfo.self)
}

@Suite struct NowPlayingServiceTests {
    // Checks that the info of the one source that plays goes to core.now-playing.
    @Test func publishesActiveSource() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify, track(.spotify, "Song"))
        let service = NowPlayingService(store: store, backends: [spotify, FakeBackend(.music)])
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(NowPlayingService.topic.name == "core.now-playing")
        #expect(info.source == .spotify)
        #expect(info.title == "Song")
        #expect(info.playing)
    }

    // Checks that no topic exists when nothing runs, and that the topic goes when the last source stops (Review Focus 5).
    @Test func nothingRunsMeansNoTopic() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify)
        let service = NowPlayingService(store: store, backends: [spotify, FakeBackend(.music)])
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)
        #expect(await store.revision == 0)

        spotify.result = track(.spotify, "Song")
        await service.refresh()
        #expect(try await current(store)?.title == "Song")

        spotify.result = .notRunning
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)

        // A failed query also removes the source.
        spotify.result = track(.spotify, "Song")
        await service.refresh()
        spotify.result = .failed
        await service.refresh()
        #expect(await store.get(NowPlayingService.topic) == nil)
    }

    // Checks that a denied permission shows as a paused info with the permission field.
    @Test func permissionDeniedIsShown() async throws {
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [FakeBackend(.spotify), FakeBackend(.music, .permissionDenied)])
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(info.source == .music)
        #expect(info.permission == "denied")
        #expect(info.playing == false)
        #expect(info.title == nil)
    }

    // Checks that the same info with a position that advanced by the real time is not published again.
    @Test func unchangedInfoIsNotPublishedAgain() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify, track(.spotify, "Song", position: 42.5, at: t0))
        let service = NowPlayingService(store: store, backends: [spotify])
        await service.refresh()
        let revision = await store.revision
        #expect(revision == 1)

        spotify.result = track(.spotify, "Song", position: 47.5, at: t0.addingTimeInterval(5))
        await service.refresh()
        #expect(await store.revision == revision)
        // A drift of less than 2 s is not a seek.
        spotify.result = track(.spotify, "Song", position: 53.9, at: t0.addingTimeInterval(10))
        await service.refresh()
        #expect(await store.revision == revision)
    }

    // Checks that a position jump of 30 s is published.
    @Test func seekIsPublished() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify, track(.spotify, "Song", position: 42.5, at: t0))
        let service = NowPlayingService(store: store, backends: [spotify])
        await service.refresh()
        let revision = await store.revision

        spotify.result = track(.spotify, "Song", position: 77.5, at: t0.addingTimeInterval(5))
        await service.refresh()
        #expect(await store.revision == revision + 1)
        #expect(try await current(store)?.position == 77.5)
    }

    // Checks that the last changed source wins when both play.
    @Test func lastChangedWinsWhenBothPlay() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify, track(.spotify, "Spotify song"))
        let music = FakeBackend(.music, track(.music, "Music song"))
        let service = NowPlayingService(store: store, backends: [spotify, music])
        await service.refresh()
        #expect(try await current(store)?.source == .spotify)

        music.result = track(.music, "Next music song")
        await service.refresh()
        let info = try #require(try await current(store))
        #expect(info.source == .music)
        #expect(info.title == "Next music song")
    }

    // Checks that a command goes to the active source only, and that a refresh follows.
    @Test func sendGoesToActiveSource() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify, track(.spotify, "Song"))
        let music = FakeBackend(.music, track(.music, "Other", playing: false))
        let service = NowPlayingService(store: store, backends: [spotify, music])
        await service.refresh()
        let queries = spotify.queries

        try await service.send(.next)
        #expect(spotify.commands == [.next])
        #expect(music.commands.isEmpty)
        #expect(spotify.queries == queries + 1)
    }

    // Checks that a command with no active source throws the fixed cause, and that no backend gets it.
    @Test func sendWithNothingActiveThrows() async throws {
        let spotify = FakeBackend(.spotify)
        let music = FakeBackend(.music)
        let service = NowPlayingService(store: StateStore(), backends: [spotify, music])
        await service.refresh()
        let error = await #expect(throws: (any Error).self) { try await service.send(.toggle) }
        #expect((error as? any FixedCauseError)?.cause == "nothing plays")
        #expect(spotify.commands.isEmpty)
        #expect(music.commands.isEmpty)
    }

    // Checks that a backend that fails the command gives the fixed cause.
    @Test func sendFailureIsFixedCause() async throws {
        let spotify = FakeBackend(.spotify, track(.spotify, "Song"), sendSucceeds: false)
        let service = NowPlayingService(store: StateStore(), backends: [spotify])
        await service.refresh()
        let error = await #expect(throws: (any Error).self) { try await service.send(.toggle) }
        #expect((error as? any FixedCauseError)?.cause == "media failed")
        #expect(spotify.commands == [.toggle])
    }

    // Checks that the poll follows a change in less than 1 s, that a second start makes no second loop, and that stop ends the loop.
    @Test func pollRefreshes() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify)
        let service = NowPlayingService(store: store, backends: [spotify], interval: .milliseconds(50))
        await service.start()
        await service.start()
        spotify.result = track(.spotify, "Song")
        let start = ContinuousClock.now
        while await store.get(NowPlayingService.topic) == nil, ContinuousClock.now - start < .seconds(1) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await current(store)?.title == "Song")

        // One loop queries about once each 50 ms; two loops would query about twice as often.
        let before = spotify.queries
        try await Task.sleep(for: .milliseconds(500))
        #expect(spotify.queries - before <= 13)

        await service.stop()
        let stopped = spotify.queries
        try await Task.sleep(for: .milliseconds(200))
        #expect(spotify.queries == stopped)
    }

    // Checks that a title of 1000 characters is 300 in the store.
    @Test func longTextIsCut() async throws {
        let store = StateStore()
        let spotify = FakeBackend(.spotify, track(.spotify, String(repeating: "x", count: 1000)))
        let service = NowPlayingService(store: store, backends: [spotify])
        await service.refresh()
        #expect(try await current(store)?.title?.count == 300)
    }

    // Checks that a refresh while one is in flight returns at once and queries nothing.
    @Test func overlappingRefreshesDoNotInterleave() async throws {
        let spotify = FakeBackend(.spotify, track(.spotify, "Song"), queryDelay: .milliseconds(100))
        let service = NowPlayingService(store: StateStore(), backends: [spotify])
        async let first: Void = service.refresh()
        async let second: Void = service.refresh()
        _ = await (first, second)
        #expect(spotify.queries == 1)
    }
}
