import EdgeCore

public protocol KeystrokePosting: Sendable {
    func post(_ chord: KeyChord) async throws
}

/// A placeholder until the event posting exists.
public struct SystemKeystrokes: KeystrokePosting {
    public init() {}

    public func post(_ chord: KeyChord) async throws {
        throw NotImplemented()
    }
}
