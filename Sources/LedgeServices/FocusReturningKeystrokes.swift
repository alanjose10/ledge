import LedgeCore

/// Gives the keyboard back to the front app before each key, so a keystroke button never types into the dashboard.
/// When the return fails, the key does not post.
public struct FocusReturningKeystrokes: KeystrokePosting {
    private let inner: any KeystrokePosting
    private let returnFocus: @Sendable () async throws -> Void

    public init(inner: any KeystrokePosting, returnFocus: @escaping @Sendable () async throws -> Void) {
        self.inner = inner
        self.returnFocus = returnFocus
    }

    public func post(_ chord: KeyChord) async throws {
        try await returnFocus()
        try await inner.post(chord)
    }
}

/// A dashboard window still has the keyboard, so a key would go into a web tile.
public struct DashboardHasKeyboard: FixedCauseError {
    public init() {}
    var cause: String { "dashboard has the keyboard" }
}
