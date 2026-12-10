import EdgeCore

struct OffInPrivateMode: FixedCauseError {
    var cause: String { "off in private mode" }
}

/// The keystroke poster of private mode. It refuses each key, and it never shows the Accessibility prompt.
public struct PrivateModeKeystrokes: KeystrokePosting {
    public init() {}

    public func post(_ chord: KeyChord) async throws {
        throw OffInPrivateMode()
    }
}

/// The media control of private mode. It refuses each command, and it never shows a prompt or posts a key.
public struct PrivateModeMedia: MediaControlling {
    public init() {}

    public func send(_ command: MediaCommand) async throws {
        throw OffInPrivateMode()
    }

    public func requestPermission() async {}
}
