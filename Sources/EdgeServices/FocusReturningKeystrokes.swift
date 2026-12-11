import EdgeCore

/// Gives the keyboard back to the front app before each key, so a keystroke button never types into the dashboard.
public struct FocusReturningKeystrokes: KeystrokePosting {
    private let inner: any KeystrokePosting
    private let returnFocus: @Sendable () async -> Void

    public init(inner: any KeystrokePosting, returnFocus: @escaping @Sendable () async -> Void) {
        self.inner = inner
        self.returnFocus = returnFocus
    }

    public func post(_ chord: KeyChord) async throws {
        await returnFocus()
        try await inner.post(chord)
    }
}
