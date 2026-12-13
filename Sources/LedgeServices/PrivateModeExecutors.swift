import LedgeCore
import Foundation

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

/// The workspace of private mode. It opens no app and no URL: they would act on the owner's session.
public struct PrivateModeWorkspace: WorkspaceOpening {
    public init() {}

    public func openApp(bundleID: String?, path: String?) async throws {
        throw OffInPrivateMode()
    }

    public func openURL(_ url: URL) async throws {
        throw OffInPrivateMode()
    }
}

/// The command runner of private mode. It starts no process, so no `shell` or `shortcut` action runs.
public struct PrivateModeCommands: CommandRunning {
    public init() {}

    public func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult {
        throw OffInPrivateMode()
    }
}

/// The timer notifier of private mode. It shows no prompt and no notification; the timers still run.
public struct SilentTimerNotifier: TimerNotifying {
    public init() {}

    public func prepare() async {}

    public func notify(label: String) async {}
}
