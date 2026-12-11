import Foundation

/// Limits the reloads after a crash of the web content process to one in each 10 s for each view. A page that
/// crashes at each load then stays on the crashed page and does not load in a loop. Times are seconds of a
/// monotonic clock that the caller gives.
public struct ReloadLimiter<View: Hashable & Sendable>: Sendable {
    public static var interval: TimeInterval { 10 }

    private var lastReload: [View: TimeInterval] = [:]

    public init() {}

    /// True when `view` can reload now. A true answer counts as a reload.
    public mutating func allowsReload(of view: View, at time: TimeInterval) -> Bool {
        if let last = lastReload[view] {
            let age = time - last
            guard age >= Self.interval else { return false }
        }
        lastReload[view] = time
        return true
    }
}
