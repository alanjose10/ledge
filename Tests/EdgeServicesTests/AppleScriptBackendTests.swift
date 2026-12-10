import Foundation
import Synchronization
import Testing
import EdgeCore
@testable import EdgeServices

/// Records each script source and returns a set result. It never runs a script.
private final class FakeScripts: ScriptRunning {
    private let state: Mutex<(result: ScriptResult, sources: [String])>

    init(_ result: ScriptResult = .text("")) {
        state = Mutex((result, []))
    }

    var sources: [String] { state.withLock { $0.sources } }

    func run(_ source: String) async -> ScriptResult {
        state.withLock {
            $0.sources.append(source)
            return $0.result
        }
    }
}

private struct FakeApps: RunningAppChecking {
    let running: Bool
    func isRunning(bundleID: String) async -> Bool { running }
}

private final class FakeAutomation: AutomationChecking {
    private let value: AutomationPermission
    private let count = Mutex(0)

    init(_ value: AutomationPermission = .granted) {
        self.value = value
    }

    var calls: Int { count.withLock { $0 } }

    func permission(bundleID: String) async -> AutomationPermission {
        count.withLock { $0 += 1 }
        return value
    }
}

/// Records each key. It never posts an event.
private final class FakeMediaKeys: MediaKeyPosting {
    private let succeeds: Bool
    private let recorded = Mutex<[MediaKey]>([])

    init(succeeds: Bool = true) {
        self.succeeds = succeeds
    }

    var keys: [MediaKey] { recorded.withLock { $0 } }

    func post(_ key: MediaKey) async -> Bool {
        recorded.withLock { $0.append(key) }
        return succeeds
    }
}

private let sep = "\u{1F}"

private func chrome(
    _ scripts: FakeScripts = FakeScripts(), automation: FakeAutomation = FakeAutomation(), running: Bool = true,
    keys: FakeMediaKeys = FakeMediaKeys()
) -> ChromeBackend {
    ChromeBackend(scripts: scripts, automation: automation, apps: FakeApps(running: running), keys: keys)
}

private func cause(_ body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch {
        return (error as? any FixedCauseError)?.cause ?? "not a fixed cause"
    }
}

@Suite struct AppleScriptBackendTests {
    // Checks that the one script is a guarded constant that reads Chrome and changes nothing in it.
    @Test func scriptIsFixedAndGuarded() {
        let script = ChromeBackend.script
        #expect(ChromeBackend.bundleID == "com.google.Chrome")
        #expect(script.hasPrefix("if application id \"com.google.Chrome\" is running then"))
        for text in ["is running", "application id \"com.google.Chrome\"", "with timeout of 2 seconds", "music.youtube.com"] {
            #expect(script.contains(text), "\(text)")
        }
        for text in ["activate", "execute", "javascript", "open", "close", "make new"] {
            #expect(!script.lowercased().contains(text), "\(text)")
        }
    }

    // Checks that Chrome not in operation gets no permission check, no script and no key (Review Focus 5).
    @Test func notRunningRunsNothing() async {
        let scripts = FakeScripts()
        let automation = FakeAutomation()
        let keys = FakeMediaKeys()
        let backend = chrome(scripts, automation: automation, running: false, keys: keys)
        #expect(backend.source == .chrome)
        #expect(await backend.query() == .notRunning)
        #expect(await cause { try await backend.send(.toggle) } == "nothing plays")
        await backend.requestPermission()
        #expect(automation.calls == 0)
        #expect(scripts.sources.isEmpty)
        #expect(keys.keys.isEmpty)
    }

    // Checks that a poll never shows the Automation prompt: no answer yet means no script.
    @Test func pollNeverTriggersThePrompt() async {
        let scripts = FakeScripts()
        #expect(await chrome(scripts, automation: FakeAutomation(.notDetermined)).query() == .permissionDenied)
        #expect(scripts.sources.isEmpty)
    }

    // Checks that a denied permission gives permissionDenied with no script, and no script on a request either.
    @Test func deniedRunsNoScript() async {
        let scripts = FakeScripts()
        let backend = chrome(scripts, automation: FakeAutomation(.denied))
        #expect(await backend.query() == .permissionDenied)
        await backend.requestPermission()
        #expect(scripts.sources.isEmpty)
        // A permission check that finds no Chrome gives notRunning, with no script.
        #expect(await chrome(scripts, automation: FakeAutomation(.notRunning)).query() == .notRunning)
        #expect(scripts.sources.isEmpty)
    }

    // Checks that a granted (or unknown) permission runs the script and that the output becomes an info.
    @Test func grantedParsesTheTab() async {
        let scripts = FakeScripts(.text("music.youtube.com\(sep)Song A - YouTube Music"))
        #expect(await chrome(scripts).query() == .info(NowPlayingInfo(source: .chrome, playing: nil, title: "Song A")))
        #expect(scripts.sources == [ChromeBackend.script])

        let video = FakeScripts(.text("www.youtube.com\(sep)(3) Video B - YouTube"))
        #expect(await chrome(video, automation: FakeAutomation(.unknown)).query()
            == .info(NowPlayingInfo(source: .chrome, title: "Video B")))

        // An empty output or an output that does not parse means that nothing plays.
        #expect(await chrome(FakeScripts(.text(""))).query() == .nothingPlays)
        #expect(await chrome(FakeScripts(.text("evil.com\(sep)T"))).query() == .nothingPlays)
    }

    // Checks the title rules for each host.
    @Test func titleRules() {
        #expect(ChromeTab.title(from: "YouTube Music", host: "music.youtube.com") == nil)
        #expect(ChromeTab.title(from: " - YouTube Music", host: "music.youtube.com") == nil)
        #expect(ChromeTab.title(from: " - YouTube", host: "www.youtube.com") == nil)
        #expect(ChromeTab.title(from: "(12)  - YouTube", host: "www.youtube.com") == nil)
        #expect(ChromeTab.title(from: "(12) Clip - YouTube", host: "www.youtube.com") == "Clip")
        #expect(ChromeTab.title(from: "(x) Clip - YouTube", host: "www.youtube.com") == "(x) Clip")
        #expect(ChromeTab.title(from: "Clip", host: "evil.com") == nil)
        let long = String(repeating: "x", count: 1000)
        #expect(ChromeTab.title(from: long + " - YouTube Music", host: "music.youtube.com")?.count == 300)
        #expect(ChromeTab.title(from: long, host: "www.youtube.com")?.count == 300)
        // Only a final suffix goes.
        #expect(ChromeTab.title(from: "A - YouTube Music B", host: "music.youtube.com") == "A - YouTube Music B")
    }

    // Checks that the parse is total: bad outputs give nil, and a long title gives a bounded value.
    @Test func parseIsTotal() {
        let bad = [
            "", "x", sep, "evil.com\(sep)T", "music.youtube.com\(sep)A\(sep)B",
            "music.youtube.com\(sep)YouTube Music", "www.youtube.com", String(repeating: "y", count: 1_000_000),
            "music.youtube.com\(sep)" + String(repeating: "z", count: 1_000_000),
        ]
        for output in bad {
            #expect(ChromeTab.parse(output) == nil)
        }
        let long = ChromeTab.parse("music.youtube.com\(sep)" + String(repeating: "z", count: 10_000))
        #expect(long?.title?.count == NowPlayingInfo.maxText)
    }

    // Checks the map from a script error to the result.
    @Test func scriptErrorsMap() async {
        #expect(await chrome(FakeScripts(.failed(code: -1743))).query() == .permissionDenied)
        #expect(await chrome(FakeScripts(.failed(code: -600))).query() == .notRunning)
        #expect(await chrome(FakeScripts(.failed(code: -609))).query() == .notRunning)
        #expect(await chrome(FakeScripts(.failed(code: -1))).query() == .failed)
    }

    // Checks that each command posts its media key with no permission check, and that a failed post has a fixed cause.
    @Test func sendPostsTheKey() async throws {
        let keys = FakeMediaKeys()
        let automation = FakeAutomation(.denied)
        let scripts = FakeScripts()
        let backend = chrome(scripts, automation: automation, keys: keys)
        for command in MediaCommand.allCases {
            try await backend.send(command)
        }
        #expect(keys.keys == [.playPause, .next, .previous])
        #expect(automation.calls == 0)
        #expect(scripts.sources.isEmpty)
        #expect(await cause { try await chrome(keys: FakeMediaKeys(succeeds: false)).send(.next) } == "media key not sent")
        #expect([MediaKey.playPause, .next, .previous].map(\.code) == [16, 17, 18])
    }

    // Checks that a request runs the script one time only when the user did not answer the prompt yet.
    @Test func requestPermissionRunsOnlyWhenUndetermined() async {
        let scripts = FakeScripts()
        await chrome(scripts, automation: FakeAutomation(.notDetermined)).requestPermission()
        #expect(scripts.sources == [ChromeBackend.script])
        for permission in [AutomationPermission.granted, .unknown, .notRunning, .denied] {
            await chrome(scripts, automation: FakeAutomation(permission)).requestPermission()
        }
        #expect(scripts.sources.count == 1)
    }

    // Checks that the service asks for the permission on the first toggle after a denied query, then posts the key.
    @Test func firstToggleAsksForPermission() async throws {
        let scripts = FakeScripts()
        let keys = FakeMediaKeys()
        let backend = chrome(scripts, automation: FakeAutomation(.notDetermined), keys: keys)
        let service = NowPlayingService(store: StateStore(), backends: [backend])
        await service.refresh()
        #expect(scripts.sources.isEmpty)
        try await service.send(.toggle)
        #expect(scripts.sources == [ChromeBackend.script])
        #expect(keys.keys == [.playPause])
        // Other commands do not ask.
        try await service.send(.next)
        #expect(scripts.sources.count == 1)
    }

    // Checks the map from the Automation status to the permission, with no system call.
    @Test func automationStatusMap() {
        #expect(AutomationPermission(status: 0) == .granted)
        #expect(AutomationPermission(status: -1743) == .denied)
        #expect(AutomationPermission(status: -1744) == .notDetermined)
        #expect(AutomationPermission(status: -600) == .notRunning)
        #expect(AutomationPermission(status: -50) == .unknown)
    }

    // Checks the map from the script outcome to the result, with no script run.
    @Test func scriptOutcomeMap() {
        #expect(SystemScriptRunner.result(text: "x", errorNumber: nil) == .text("x"))
        #expect(SystemScriptRunner.result(text: nil, errorNumber: nil) == .failed(code: SystemScriptRunner.noResult))
        #expect(SystemScriptRunner.result(text: nil, errorNumber: -1743) == .failed(code: -1743))
        #expect(SystemScriptRunner.result(text: "x", errorNumber: -2753) == .failed(code: -2753))
    }
}
