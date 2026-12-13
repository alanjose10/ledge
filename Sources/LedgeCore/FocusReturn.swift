import Foundation

/// Remembers the app that gets the keyboard back at the end of typing mode, for a short time after the end.
/// A keystroke button in that time waits for the app. A second tile that starts typing mode in that time keeps the
/// app, because the dashboard can still be in front then. Times are seconds of a monotonic clock that the caller gives.
public struct FocusReturn<App: Equatable & Sendable>: Sendable {
    /// The time that a return stays pending after the end. It covers a keystroke button 1 s after the end, and the
    /// tap window of a second tile.
    public static var pendingLimit: TimeInterval { 2 }

    private struct Pending: Sendable {
        let app: App
        let since: TimeInterval
    }

    private var pending: Pending?

    public init() {}

    /// Typing mode ended. `app` is the noted app, or nil when there is no app to go back to.
    public mutating func ended(returningTo app: App?, at time: TimeInterval) {
        pending = app.map { Pending(app: $0, since: time) }
    }

    /// An app became active. Any app other than the dashboard ends the return: the keys then go to that app.
    public mutating func activated(_ app: App, dashboard: App) {
        if app != dashboard { pending = nil }
    }

    /// The app to note when typing mode starts. Use the front app, unless it is the dashboard or unknown: then use
    /// the app that an earlier end still gives the keyboard back to.
    public mutating func noteAtStart(front: App?, dashboard: App, at time: TimeInterval) -> App? {
        let earlier = pendingApp(at: time)
        pending = nil
        if let front, front != dashboard { return front }
        return earlier
    }

    /// The app that a keystroke button at `time` must wait for. One button uses up the return.
    public mutating func takeKeystrokeTarget(at time: TimeInterval) -> App? {
        defer { pending = nil }
        return pendingApp(at: time)
    }

    private func pendingApp(at time: TimeInterval) -> App? {
        guard let pending else { return nil }
        let age = time - pending.since
        return age >= 0 && age <= Self.pendingLimit ? pending.app : nil
    }
}
