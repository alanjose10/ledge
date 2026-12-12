import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

/// The default limit of a wait in a test.
let waitLimit: Duration = .seconds(2)

/// Checks `condition` each `poll` until it is true or `timeout` ends. Returns the last result.
/// It runs on the actor of the caller, so a `@MainActor` test can pass a condition that reads main-actor state.
func waitUntil(
    isolation: isolated (any Actor)? = #isolation,
    timeout: Duration = waitLimit, poll: Duration = .milliseconds(10), _ condition: () async throws -> Bool
) async rethrows -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if try await condition() { return true }
        try? await Task.sleep(for: poll)
    }
    return try await condition()
}

/// Checks `condition` each `poll` until it is true or `timeout` ends, for a test that cannot await.
/// Returns the last result.
func waitUntilBlocking(
    timeout: Duration = waitLimit, poll: Duration = .milliseconds(10), _ condition: () throws -> Bool
) rethrows -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    let pause = Double(poll.components.seconds) + Double(poll.components.attoseconds) / 1e18
    while clock.now < deadline {
        if try condition() { return true }
        Thread.sleep(forTimeInterval: pause)
    }
    return try condition()
}

/// Starts the poll and waits until the first refresh published the topic. Fails the test after `waitLimit`.
func startAndWaitForTopic(
    _ service: NowPlayingService, _ store: StateStore, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    await service.start()
    let published = await waitUntil(poll: .milliseconds(5)) { await store.get(NowPlayingService.topic) != nil }
    try #require(published, "The first refresh did not publish the topic in 2 s.", sourceLocation: sourceLocation)
}
