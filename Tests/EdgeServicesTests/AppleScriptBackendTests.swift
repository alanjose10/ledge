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

/// Gives the answers in turn, and the last answer for ever after.
private final class FakeAutomation: AutomationChecking {
    private let answers: [AutomationPermission]
    private let count = Mutex(0)

    init(_ answers: AutomationPermission...) {
        self.answers = answers.isEmpty ? [.granted] : answers
    }

    var calls: Int { count.withLock { $0 } }

    func permission(bundleID: String) async -> AutomationPermission {
        let call = count.withLock { count in
            defer { count += 1 }
            return count
        }
        return answers[min(call, answers.count - 1)]
    }
}

/// A clock that a test sets.
final class FakeClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_000_000))

    var now: Date {
        get { date.withLock { $0 } }
        set { date.withLock { $0 = newValue } }
    }

    func advance(_ seconds: TimeInterval) {
        date.withLock { $0 += seconds }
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
    keys: FakeMediaKeys = FakeMediaKeys(), accessibility: FakeAccessibility = FakeAccessibility()
) -> ChromeBackend {
    ChromeBackend(
        scripts: scripts, automation: automation, apps: FakeApps(running: running), keys: keys,
        accessibility: accessibility)
}

/// Starts the poll and waits until the first refresh published the topic.
private func startAndWaitForTopic(_ service: NowPlayingService, _ store: StateStore) async throws {
    await service.start()
    let start = ContinuousClock.now
    while await store.get(NowPlayingService.topic) == nil, ContinuousClock.now - start < .seconds(2) {
        try await Task.sleep(for: .milliseconds(5))
    }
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
        for text in [
            "is running", "application id \"com.google.Chrome\"", "with timeout of 2 seconds", "music.youtube.com",
            "(get windows)", "tab id", "mode of", "\"normal\"",
        ] {
            #expect(script.contains(text), "\(text)")
        }
        // Chrome's tab class has no properties record, so the script must not use one.
        #expect(!script.contains("properties of"))
        #expect(!script.contains("\\("))
        // Each match is pinned by id, and the URL is checked again after the title is read.
        for (prefix, host) in [("https://music.youtube.com/", "music.youtube.com"), ("https://www.youtube.com/watch", "www.youtube.com")] {
            let pinned = """
                set t to id of tab i of w
                if URL of tab id t of w starts with "\(prefix)" then
                    set n to title of tab id t of w
                    if URL of tab id t of w starts with "\(prefix)" then return "\(host)" & sep & n
                """
            let lines = pinned.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let scriptLines = script.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let found = scriptLines.indices.contains { index in
                Array(scriptLines[index...].prefix(lines.count)) == lines
            }
            #expect(found, "\(host)")
        }
        // A tab that closes skips to the next tab, and only a timeout ends the script.
        #expect(script.components(separatedBy: "try").count - 1 == 4)
        #expect(script.contains("if e is -1712 then error number e"))
        #expect(!script.contains("title of tab i of"))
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

    // Checks that a poll never shows the Automation prompt: no answer yet gives permissionNotDetermined and no script.
    @Test func pollNeverTriggersThePrompt() async {
        let scripts = FakeScripts()
        #expect(await chrome(scripts, automation: FakeAutomation(.notDetermined)).query() == .permissionNotDetermined)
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
        // A status that the check cannot read gives failed, with no script.
        #expect(await chrome(scripts, automation: FakeAutomation(.unknown)).query() == .failed)
        #expect(scripts.sources.isEmpty)
    }

    // Checks that a granted permission runs the script and that the output becomes an info.
    @Test func grantedParsesTheTab() async {
        let scripts = FakeScripts(.text("music.youtube.com\(sep)Song A - YouTube Music"))
        #expect(await chrome(scripts).query() == .info(NowPlayingInfo(source: .chrome, playing: nil, title: "Song A")))
        #expect(scripts.sources == [ChromeBackend.script])

        let video = FakeScripts(.text("www.youtube.com\(sep)(3) Video B - YouTube"))
        #expect(await chrome(video).query()
            == .info(NowPlayingInfo(source: .chrome, title: "Video B")))

        // A YouTube Music tab whose title is only the site name still gives an info.
        #expect(await chrome(FakeScripts(.text("music.youtube.com\(sep)YouTube Music"))).query()
            == .info(NowPlayingInfo(source: .chrome, title: "YouTube Music")))

        // An empty output or an output that does not parse means that nothing plays.
        #expect(await chrome(FakeScripts(.text(""))).query() == .nothingPlays)
        #expect(await chrome(FakeScripts(.text("evil.com\(sep)T"))).query() == .nothingPlays)
    }

    // Checks the title rules for each host.
    @Test func titleRules() {
        // YouTube Music shows its own name as the tab title while a song plays, so that name is kept.
        #expect(ChromeTab.title(from: "YouTube Music", host: "music.youtube.com") == "YouTube Music")
        #expect(ChromeTab.title(from: " - YouTube Music", host: "music.youtube.com") == "YouTube Music")
        #expect(ChromeTab.title(from: "", host: "music.youtube.com") == "YouTube Music")
        #expect(ChromeTab.title(from: "Song - YouTube Music", host: "music.youtube.com") == "Song")
        // The form that the real site gives while a song plays.
        #expect(ChromeTab.title(from: "Que Sera Sera | YouTube Music", host: "music.youtube.com") == "Que Sera Sera")
        #expect(ChromeTab.title(from: " | YouTube Music", host: "music.youtube.com") == "YouTube Music")
        #expect(ChromeTab.title(from: "A | YouTube Music | YouTube Music", host: "music.youtube.com") == "A | YouTube Music")
        #expect(ChromeTab.title(from: "A | YouTube Music", host: "www.youtube.com") == "A | YouTube Music")
        #expect(ChromeTab.title(from: "", host: "www.youtube.com") == nil)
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
        // A title of only white space counts as empty, and white space around a title goes.
        #expect(ChromeTab.title(from: " \t\n ", host: "music.youtube.com") == "YouTube Music")
        #expect(ChromeTab.title(from: "   ", host: "www.youtube.com") == nil)
        #expect(ChromeTab.title(from: "  Song - YouTube Music  ", host: "music.youtube.com") == "Song")
        #expect(ChromeTab.title(from: " Clip - YouTube\n", host: "www.youtube.com") == "Clip")
        #expect(ChromeTab.title(from: "  (12) Clip - YouTube", host: "www.youtube.com") == "Clip")
        #expect(ChromeTab.title(from: "(12)    - YouTube ", host: "www.youtube.com") == nil)
    }

    // Checks that the parse is total: bad outputs give nil, and a long title gives a bounded value.
    @Test func parseIsTotal() {
        let bad = [
            "", "x", sep, "evil.com\(sep)T", "music.youtube.com\(sep)A\(sep)B",
            "www.youtube.com\(sep) - YouTube", "www.youtube.com", String(repeating: "y", count: 1_000_000),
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

    // Checks that each command posts its media key with no Automation check, and that a failed post has a fixed cause.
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

    // Checks that the first toggle after a denied query asks for the permission, refreshes, and posts the key
    // only when that refresh shows the tab.
    @Test func firstToggleAsksForPermission() async throws {
        let tab = ScriptResult.text("music.youtube.com\(sep)Song - YouTube Music")
        let scripts = FakeScripts(tab)
        let keys = FakeMediaKeys()
        // The answers: the first poll, the request, then each query after the user allowed it.
        let backend = chrome(scripts, automation: FakeAutomation(.notDetermined, .notDetermined, .granted), keys: keys)
        let store = StateStore()
        let service = NowPlayingService(store: store, backends: [backend], interval: .seconds(3600))
        try await startAndWaitForTopic(service, store)
        #expect(scripts.sources.isEmpty)
        // Before the first prompt, the topic asks for a tap, not for a visit to System Settings.
        let first = try #require(await store.get(NowPlayingService.topic)).value.decode(NowPlayingInfo.self)
        #expect(first.permission == "ask")
        // Next and previous never ask, and post nothing while the query is denied.
        #expect(await cause { try await service.send(.next) } == "nothing plays")
        #expect(scripts.sources.isEmpty)
        // The request, the refresh before the key, and the refresh after it each run the script.
        try await service.send(.toggle)
        #expect(scripts.sources.count == 3)
        #expect(keys.keys == [.playPause])
        // The query is no longer denied, so the next toggle does not ask: only the refresh after the key runs.
        try await service.send(.toggle)
        #expect(scripts.sources.count == 4)
        #expect(keys.keys == [.playPause, .playPause])
        await service.stop()

        // The user does not answer the prompt in time: the refresh is still denied, so no key goes out.
        let waiting = FakeScripts(tab)
        let waitingKeys = FakeMediaKeys()
        let waitingStore = StateStore()
        let waitingService = NowPlayingService(
            store: waitingStore, backends: [chrome(waiting, automation: FakeAutomation(.notDetermined), keys: waitingKeys)],
            interval: .seconds(3600))
        try await startAndWaitForTopic(waitingService, waitingStore)
        #expect(await cause { try await waitingService.send(.toggle) } == "nothing plays")
        #expect(waiting.sources == [ChromeBackend.script])
        #expect(waitingKeys.keys.isEmpty)
        await waitingService.stop()
    }

    // Checks that a key goes out only while the last query gave a tab that is at most 15 s old (Important 1).
    @Test func keyOnlyAfterFreshInfo() async throws {
        let tab = ScriptResult.text("www.youtube.com\(sep)Clip - YouTube")
        let keys = FakeMediaKeys()
        let clock = FakeClock()
        func service(_ backend: ChromeBackend) -> NowPlayingService {
            NowPlayingService(store: StateStore(), backends: [backend], now: { clock.now })
        }

        // Denied, not decided, nothing plays, and not running: no key for any command.
        let states = [
            chrome(FakeScripts(tab), automation: FakeAutomation(.denied), keys: keys),
            chrome(FakeScripts(tab), automation: FakeAutomation(.notDetermined), keys: keys),
            chrome(FakeScripts(.text("")), keys: keys),
            chrome(FakeScripts(tab), running: false, keys: keys),
            chrome(FakeScripts(.failed(code: -1)), keys: keys),
        ]
        for backend in states {
            let service = service(backend)
            await service.refresh()
            for command in MediaCommand.allCases {
                #expect(await cause { try await service.send(command) } == "nothing plays")
            }
        }
        #expect(keys.keys.isEmpty)

        // An info that is 16 s old gives no key.
        let stale = service(chrome(FakeScripts(tab), keys: keys))
        await stale.refresh()
        clock.advance(16)
        #expect(await cause { try await stale.send(.toggle) } == "nothing plays")
        #expect(keys.keys.isEmpty)

        // An info that is 15 s old gives one key.
        let fresh = service(chrome(FakeScripts(tab), keys: keys))
        await fresh.refresh()
        clock.advance(15)
        try await fresh.send(.toggle)
        #expect(keys.keys == [.playPause])
    }

    // Checks that a key goes out only with the Accessibility permission, and that the freshness rule comes first.
    @Test func keyNeedsAccessibility() async throws {
        let tab = ScriptResult.text("www.youtube.com\(sep)Clip - YouTube")

        // Permission absent and a fresh info: no key, and the accessibility cause.
        let keys = FakeMediaKeys()
        let absent = FakeAccessibility(granted: false)
        let blocked = NowPlayingService(store: StateStore(), backends: [chrome(FakeScripts(tab), keys: keys, accessibility: absent)])
        await blocked.refresh()
        for command in MediaCommand.allCases {
            #expect(await cause { try await blocked.send(command) } == "accessibility permission necessary")
        }
        #expect(keys.keys.isEmpty)

        // Permission present and a fresh info: one key.
        let present = FakeAccessibility(granted: true)
        let allowed = NowPlayingService(store: StateStore(), backends: [chrome(FakeScripts(tab), keys: keys, accessibility: present)])
        await allowed.refresh()
        try await allowed.send(.toggle)
        #expect(keys.keys == [.playPause])
        #expect(present.reads == 1)

        // Permission absent and no info: the cause is still "nothing plays".
        let noInfoAccessibility = FakeAccessibility(granted: false)
        let noInfo = NowPlayingService(
            store: StateStore(),
            backends: [chrome(FakeScripts(.text("")), keys: keys, accessibility: noInfoAccessibility)])
        await noInfo.refresh()
        #expect(await cause { try await noInfo.send(.toggle) } == "nothing plays")
        #expect(keys.keys == [.playPause])
    }

    // Checks that `edgectl media toggle` gets action_failed and exit code 1 when the permission is absent.
    @Test func mediaWithoutAccessibilityIsActionFailed() async throws {
        let tab = ScriptResult.text("www.youtube.com\(sep)Clip - YouTube")
        let keys = FakeMediaKeys()
        let store = StateStore()
        let service = NowPlayingService(
            store: store, backends: [chrome(FakeScripts(tab), keys: keys, accessibility: FakeAccessibility(granted: false))])
        await service.refresh()
        let runner = ActionRunner(workspace: RecordingWorkspace(), keys: FakeKeys(), commands: FakeCommands(), media: service, pages: { nil })
        let handler = EdgeRequestHandler(store: store, runner: runner, reload: {}, claude: ClaudeSessionService(store: store))
        let command = CLICommand.media(.toggle)
        guard case .send(let request) = command.step(readStdin: { Data() }) else {
            Issue.record("the media command sends no request")
            return
        }
        let reply = await handler.handle(request)
        #expect(reply == .failure(ProtocolError(code: .actionFailed, message: "action failed")))
        let output = command.output(for: reply)
        #expect(output.status == 1)
        #expect(output.stderr == ["edgectl: action_failed: action failed"])
        #expect(keys.keys.isEmpty)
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
