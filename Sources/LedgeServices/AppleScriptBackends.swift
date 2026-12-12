import AppKit
import LedgeCore

public enum ScriptResult: Sendable, Equatable {
    case text(String)
    /// `code` is the AppleScript error number, or `SystemScriptRunner.noResult`.
    case failed(code: Int)
}

public protocol ScriptRunning: Sendable {
    func run(_ source: String) async -> ScriptResult
}

public protocol RunningAppChecking: Sendable {
    func isRunning(bundleID: String) async -> Bool
}

public enum AutomationPermission: Sendable, Equatable {
    case granted, denied, notDetermined, notRunning, unknown
}

public protocol AutomationChecking: Sendable {
    /// Never shows the Automation prompt.
    func permission(bundleID: String) async -> AutomationPermission
}

extension AutomationPermission {
    init(status: OSStatus) {
        switch status {
        case 0: self = .granted
        case -1743: self = .denied
        case -1744: self = .notDetermined
        case -600: self = .notRunning
        default: self = .unknown
        }
    }
}

/// Runs each script with `NSAppleScript`, one at a time, on a serial queue. Never on the main thread: the first
/// Apple Event to an app shows the Automation prompt and blocks until the user answers.
public struct SystemScriptRunner: ScriptRunning {
    // One queue for all runners: NSAppleScript is not documented as safe to use from two threads at once.
    private static let queue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.applescript")
    /// One compiled script for each source, so the poll does not compile its script each 5 s. Only `queue` reads
    /// or writes it, which is why the unchecked access is safe. The sources are fixed texts, so it stays small.
    nonisolated(unsafe) private static var compiled: [String: NSAppleScript] = [:]

    private struct Outcome: Sendable {
        var text: String?
        var errorNumber: Int?
    }

    /// The code of a script that does not compile with no error number, or that gives no text.
    static let noResult = -1

    public init() {}

    public func run(_ source: String) async -> ScriptResult {
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            Self.queue.async {
                continuation.resume(returning: Self.execute(source))
            }
        }
        let result = Self.result(text: outcome.text, errorNumber: outcome.errorNumber)
        if case .failed(let code) = result {
            LedgeLog.media.error("The script failed with the error \(code, privacy: .public)")
        }
        return result
    }

    static func result(text: String?, errorNumber: Int?) -> ScriptResult {
        if let errorNumber { return .failed(code: errorNumber) }
        guard let text else { return .failed(code: noResult) }
        return .text(text)
    }

    private static func execute(_ source: String) -> Outcome {
        dispatchPrecondition(condition: .onQueue(queue))
        var error: NSDictionary?
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let fresh = NSAppleScript(source: source) else { return Outcome() }
            // A script that does not compile is not kept, so the next run tries again and reports the error.
            guard fresh.compileAndReturnError(&error) else {
                return Outcome(errorNumber: (error?[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? noResult)
            }
            compiled[source] = fresh
            script = fresh
        }
        let descriptor = script.executeAndReturnError(&error)
        // On a failure the descriptor is nil, though Swift sees it as non-optional, so read the error first.
        if let error {
            return Outcome(errorNumber: (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? noResult)
        }
        return Outcome(text: descriptor.stringValue)
    }
}

/// Reads the Automation permission with `askUserIfNeeded: false`, off the main thread.
public struct SystemAutomation: AutomationChecking {
    // Not the script queue: a command script that waits for the prompt must not hold up the poll.
    private static let queue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.automation")

    public init() {}

    public func permission(bundleID: String) async -> AutomationPermission {
        await withCheckedContinuation { (continuation: CheckedContinuation<AutomationPermission, Never>) in
            Self.queue.async {
                let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
                let status: OSStatus? = withExtendedLifetime(target) {
                    target.aeDesc.map {
                        AEDeterminePermissionToAutomateTarget(
                            $0, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
                    }
                }
                continuation.resume(returning: status.map(AutomationPermission.init(status:)) ?? .unknown)
            }
        }
    }
}

public struct SystemRunningApps: RunningAppChecking {
    public init() {}

    public func isRunning(bundleID: String) async -> Bool {
        await MainActor.run {
            NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID && !$0.isTerminated }
        }
    }
}

/// Reads the title of one YouTube Music or YouTube tab in Google Chrome. Chrome cannot tell whether the tab
/// plays, so `playing` stays nil. Commands go out as media keys. They need the Accessibility permission and no
/// Automation permission.
public struct ChromeBackend: NowPlayingBackend, MediaControlling {
    public static let bundleID = "com.google.Chrome"

    private let scripts: any ScriptRunning
    private let automation: any AutomationChecking
    private let apps: any RunningAppChecking
    private let keys: any MediaKeyPosting
    private let accessibility: any AccessibilityChecking

    public init(
        scripts: any ScriptRunning = SystemScriptRunner(), automation: any AutomationChecking = SystemAutomation(),
        apps: any RunningAppChecking = SystemRunningApps(), keys: any MediaKeyPosting = SystemMediaKeys(),
        accessibility: any AccessibilityChecking = SystemAccessibility()
    ) {
        self.scripts = scripts
        self.automation = automation
        self.apps = apps
        self.keys = keys
        self.accessibility = accessibility
    }

    public var source: MusicSource { .chrome }

    public func query() async -> BackendResult {
        guard await apps.isRunning(bundleID: Self.bundleID) else { return .notRunning }
        switch await automation.permission(bundleID: Self.bundleID) {
        case .denied: return .permissionDenied
        // A script now would show the prompt, and a poll must never do that.
        case .notDetermined: return .permissionNotDetermined
        case .notRunning: return .notRunning
        // A status that the check cannot read could hide an open prompt, so the poll runs no script.
        case .unknown: return .failed
        case .granted: break
        }
        switch await scripts.run(Self.script) {
        case .failed(code: -1743): return .permissionDenied
        case .failed(code: -600), .failed(code: -609): return .notRunning
        case .failed: return .failed
        case .text(let output): return ChromeTab.parse(output).map(BackendResult.info) ?? .nothingPlays
        }
    }

    /// Posts the media key while Chrome runs. The key goes to the app that owns Now Playing, which is not always
    /// Chrome, so `NowPlayingService` calls this only while a recent query shows a YouTube tab.
    /// Without the Accessibility permission macOS drops the key with no error, so the key then does not go out.
    public func send(_ command: MediaCommand) async throws {
        guard await apps.isRunning(bundleID: Self.bundleID) else { throw NothingPlays() }
        guard accessibility.isGranted() else { throw AccessibilityNecessary() }
        guard await keys.post(MediaKey(command)) else { throw MediaKeyNotSent() }
    }

    /// Runs the script one time when Chrome runs and the user did not answer the prompt yet: that run shows it.
    public func requestPermission() async {
        guard await apps.isRunning(bundleID: Self.bundleID),
              await automation.permission(bundleID: Self.bundleID) == .notDetermined else { return }
        _ = await scripts.run(Self.script)
    }

    // The only script. It reads URLs and titles and changes nothing in Chrome. Only the host word and the title
    // of the one chosen tab leave it. It skips incognito windows.
    // `(get windows)` gives id references, and a match is pinned by `tab id`, so no reference can move to another
    // window or tab. One Apple Event reads all URLs of a window. The URL is checked again after the title is
    // read, so a navigation in the same tab gives a missed tab, never a wrong title. A tab that closes between
    // two events skips to the next tab; a timeout still ends the script.
    static let script = """
        if application id "com.google.Chrome" is running then
            set sep to character id 31
            with timeout of 2 seconds
                tell application id "com.google.Chrome"
                    repeat with wItem in (get windows)
                        set w to contents of wItem
                        if mode of w is "normal" then
                            set urls to URL of tabs of w
                            repeat with i from 1 to count of urls
                                if item i of urls starts with "https://music.youtube.com/" then
                                    try
                                        set t to id of tab i of w
                                        if URL of tab id t of w starts with "https://music.youtube.com/" then
                                            set n to title of tab id t of w
                                            if URL of tab id t of w starts with "https://music.youtube.com/" then return "music.youtube.com" & sep & n
                                        end if
                                    on error number e
                                        if e is -1712 then error number e
                                    end try
                                end if
                            end repeat
                        end if
                    end repeat
                    repeat with wItem in (get windows)
                        set w to contents of wItem
                        if mode of w is "normal" then
                            set urls to URL of tabs of w
                            repeat with i from 1 to count of urls
                                if item i of urls starts with "https://www.youtube.com/watch" then
                                    try
                                        set t to id of tab i of w
                                        if URL of tab id t of w starts with "https://www.youtube.com/watch" then
                                            set n to title of tab id t of w
                                            if URL of tab id t of w starts with "https://www.youtube.com/watch" then return "www.youtube.com" & sep & n
                                        end if
                                    on error number e
                                        if e is -1712 then error number e
                                    end try
                                end if
                            end repeat
                        end if
                    end repeat
                end tell
            end timeout
        end if
        return ""
        """
}

struct MediaKeyNotSent: FixedCauseError {
    var cause: String { "media key not sent" }
}

struct AccessibilityNecessary: FixedCauseError {
    var cause: String { "accessibility permission necessary" }
}

/// The parse of the script output. The output is untrusted text: the parse is total and never traps.
enum ChromeTab {
    static let separator: Unicode.Scalar = "\u{1F}"
    static let musicHost = "music.youtube.com"
    static let videoHost = "www.youtube.com"
    // Far above a host, a separator and a cut title; a longer output is not from the script.
    static let maxOutput = 64 * 1024

    /// `<host>` U+001F `<title>` with a known host and exactly one separator, else nil.
    static func parse(_ output: String) -> NowPlayingInfo? {
        guard output.utf8.count <= maxOutput else { return nil }
        let parts = output.unicodeScalars.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let host = String(Substring(parts[0]))
        guard let title = title(from: String(Substring(parts[1])), host: host) else { return nil }
        return NowPlayingInfo(source: .chrome, title: title)
    }

    /// The track or video name in a tab title, cut to `NowPlayingInfo.maxText`. White space around the name does
    /// not count, so a title of only white space is empty. For YouTube Music, a title with no name gives
    /// "YouTube Music". nil for an unknown host or an empty YouTube video name.
    static func title(from tabTitle: String, host: String) -> String? {
        // Only the trailing space goes before the rules: the suffixes start with a space, as in " - YouTube Music".
        var name = Substring(tabTitle)
        while name.last?.isWhitespace == true { name = name.dropLast() }
        switch host {
        case musicHost:
            // A real tab gives "<song> | YouTube Music". The form with " - " is kept for older versions of the site.
            for suffix in [" | YouTube Music", " - YouTube Music"] where name.hasSuffix(suffix) {
                name = name.dropLast(suffix.count)
                break
            }
            name = trimmed(name)
            // In some states the tab title is only the name of the site, so that name is an info.
            if name.isEmpty { name = "YouTube Music" }
        case videoHost:
            if name.hasSuffix(" - YouTube") { name = name.dropLast(" - YouTube".count) }
            // Not the trailing space yet: "(12) " is a count with an empty name.
            while name.first?.isWhitespace == true { name = name.dropFirst() }
            name = trimmed(withoutCount(name))
        default:
            return nil
        }
        guard !name.isEmpty else { return nil }
        return BoundedText.cut(String(name), max: NowPlayingInfo.maxText)
    }

    private static func trimmed(_ text: Substring) -> Substring {
        var text = text
        while text.first?.isWhitespace == true { text = text.dropFirst() }
        while text.last?.isWhitespace == true { text = text.dropLast() }
        return text
    }

    /// Removes a leading notification count such as `(12) `.
    private static func withoutCount(_ text: Substring) -> Substring {
        guard text.hasPrefix("("), let close = text.firstIndex(of: ")") else { return text }
        let digits = text[text.index(after: text.startIndex)..<close]
        let rest = text[text.index(after: close)...]
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), rest.hasPrefix(" ") else { return text }
        return rest.dropFirst()
    }
}
