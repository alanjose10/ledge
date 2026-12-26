import Foundation

/// The default limit of a wait in a test. A wait that succeeds returns at once, so only a failure takes this long.
/// A CI runner with a few cores is much slower than a desk Mac: with 2 s, tests of hosted views failed there at random.
let waitLimit: Duration = .seconds(10)

/// Checks the condition on the main actor each 10 ms, and gives false after the timeout.
@MainActor func waitUntil(timeout: Duration = waitLimit, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
