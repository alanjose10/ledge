import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

private func makeHandler(
    store: StateStore = StateStore(),
    workspace: RecordingWorkspace = RecordingWorkspace(),
    pages: RecordingPages? = nil,
    reload: @escaping @Sendable () -> Void = {},
    timers: FakeTimers = FakeTimers()
) -> LedgeRequestHandler {
    let runner = ActionRunner(
        workspace: workspace, keys: FakeKeys(), commands: FakeCommands(), pages: { pages }, timers: timers)
    return LedgeRequestHandler(store: store, runner: runner, reload: reload, claude: ClaudeSessionService(store: store))
}

private func action(_ text: String) throws -> JSONValue {
    try LedgeJSON.decoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite struct RequestHandlerTests {
    // Checks that ping gives the protocol version.
    @Test func pingGivesVersion() async {
        #expect(await makeHandler().handle(.ping) == .version(1))
    }

    // Checks that layout-problems gives the list of the closure, and not-loaded with no closure.
    @Test func layoutProblemsGivesList() async {
        let store = StateStore()
        let runner = ActionRunner(workspace: RecordingWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { nil })
        let problems = [LayoutProblem(code: .unsupportedSize, widgetID: "w", page: 0)]
        let handler = LedgeRequestHandler(
            store: store, runner: runner, reload: {}, claude: ClaudeSessionService(store: store), layoutProblems: { problems })
        #expect(await handler.handle(.layoutProblems) == .problems(problems))
        #expect(await makeHandler().handle(.layoutProblems) == .problems([LayoutProblem(code: .notLoaded)]))
    }

    // Checks that a published value comes back from get.
    @Test func publishThenGet() async {
        let handler = makeHandler()
        #expect(await handler.handle(.publish(topic: "a.b", value: .number(3), ttl: nil)) == .ok)
        guard case .entry(let entry) = await handler.handle(.get(topic: "a.b")) else {
            Issue.record("get did not give an entry")
            return
        }
        #expect(entry.topic.name == "a.b")
        #expect(entry.value == .number(3))
    }

    // Checks the topic name rules and the reserved core namespace.
    @Test func topicErrors() async {
        let handler = makeHandler()
        #expect(failureCode(await handler.handle(.publish(topic: "A.b", value: .null, ttl: nil))) == .invalidTopic)
        #expect(failureCode(await handler.handle(.get(topic: "A.b"))) == .invalidTopic)
        #expect(failureCode(await handler.handle(.publish(topic: "core.x", value: .null, ttl: nil))) == .reservedTopic)
        #expect(failureCode(await handler.handle(.publish(topic: "core", value: .null, ttl: nil))) == .reservedTopic)
        #expect(failureCode(await handler.handle(.delete(topic: "core.x"))) == .reservedTopic)
        #expect(failureCode(await handler.handle(.get(topic: "core.x"))) == .notFound)
    }

    // Checks that the socket cannot publish to a claude topic or delete one outside the session rows, and can read one.
    @Test func claudeTopicsAreReadOnly() async {
        let store = StateStore()
        let handler = makeHandler(store: store)
        let readOnly = ProtocolError(code: .reservedTopic, message: "claude topics are read-only")
        for name in ["claude", "claude.session", "claude.session.s1", "claude.other", "claude.sessions.x"] {
            #expect(await handler.handle(.publish(topic: name, value: .null, ttl: nil)) == .failure(readOnly), "\(name)")
        }
        for name in ["claude", "claude.session", "claude.other", "claude.sessions.x"] {
            #expect(await handler.handle(.delete(topic: name)) == .failure(readOnly), "\(name)")
        }
        // A topic whose first segment only starts with claude is not reserved.
        #expect(await handler.handle(.publish(topic: "claudes.x", value: .null, ttl: nil)) == .ok)

        // A row from claude-hook can be read, listed and watched.
        let event = ClaudeHookEvent(sessionID: "S1", eventName: "UserPromptSubmit")
        #expect(await handler.handle(.claudeHook(event: event, at: Date(), terminal: nil)) == .ok)
        guard case .entry(let entry) = await handler.handle(.get(topic: "claude.session.s1")) else {
            Issue.record("get of a claude topic did not give an entry")
            return
        }
        #expect(entry.topic.name == "claude.session.s1")
        guard case .entries(let entries) = await handler.handle(.list(prefix: "claude.")) else {
            Issue.record("list of claude topics did not give entries")
            return
        }
        #expect(entries.map(\.topic.name) == ["claude.session.s1"])
        guard case .success = await handler.subscribe(pattern: "claude.*") else {
            Issue.record("a subscription to claude topics gave an error")
            return
        }
        // The refused publish left the row as claude-hook wrote it.
        #expect(await store.get(Topic("claude.session.s1")!)?.value != .null)
    }

    // Checks that the socket can delete a session row, for a row that stays after a crash of Claude Code.
    @Test func sessionRowCanBeDeleted() async {
        let store = StateStore()
        let handler = makeHandler(store: store)
        let event = ClaudeHookEvent(sessionID: "S1", eventName: "UserPromptSubmit")
        #expect(await handler.handle(.claudeHook(event: event, at: Date(), terminal: nil)) == .ok)
        #expect(await handler.handle(.delete(topic: "claude.session.s1")) == .ok)
        #expect(await store.get(Topic("claude.session.s1")!) == nil)
        // A row that does not exist gives not_found, and a deeper name under claude.session. is a row name too.
        #expect(failureCode(await handler.handle(.delete(topic: "claude.session.s1"))) == .notFound)
        #expect(failureCode(await handler.handle(.delete(topic: "claude.session.a.b"))) == .notFound)
        // The core namespace stays read-only.
        #expect(failureCode(await handler.handle(.delete(topic: "core.now-playing"))) == .reservedTopic)
    }

    // Checks that store limits map to protocol errors.
    @Test func limitsMapToTooLarge() async {
        let handler = makeHandler()
        let big = JSONValue.string(String(repeating: "x", count: StateStore.maxValueBytes))
        #expect(failureCode(await handler.handle(.publish(topic: "a.b", value: big, ttl: nil))) == .tooLarge)
        #expect(failureCode(await handler.handle(.publish(topic: "a.b", value: .null, ttl: 0))) == .badRequest)
    }

    // Checks that a TTL above 10 years and a value above 32 levels map to protocol errors.
    @Test func ttlAndDepthLimitsMap() async {
        let handler = makeHandler()
        for ttl in [315_360_001, 1e19, 1e300] {
            #expect(await handler.handle(.publish(topic: "a.b", value: .null, ttl: ttl))
                == .failure(ProtocolError(code: .badRequest, message: "bad ttl")), "\(ttl)")
        }
        #expect(await handler.handle(.publish(topic: "a.b", value: .null, ttl: StateStore.maxTTL)) == .ok)
        var deep = JSONValue.null
        for _ in 0..<400 { deep = .array([deep]) }
        #expect(failureCode(await handler.handle(.publish(topic: "a.c", value: deep, ttl: nil))) == .tooLarge)
    }

    // Checks that a delete of an absent topic is not_found.
    @Test func deleteAbsentIsNotFound() async {
        let handler = makeHandler()
        #expect(failureCode(await handler.handle(.delete(topic: "a.b"))) == .notFound)
        #expect(await handler.handle(.publish(topic: "a.b", value: .null, ttl: nil)) == .ok)
        #expect(await handler.handle(.delete(topic: "a.b")) == .ok)
    }

    // The socket refuses each old media command, even if the request has invalid fields.
    @Test func retiredMediaForbidden() async throws {
        let handler = makeHandler()
        for command in ["toggle", "next", "previous"] {
            let request = try action(#"{"kind":"media","command":"\#(command)"}"#)
            #expect(failureCode(await handler.handle(.action(request))) == .forbidden)
        }
        let invalid = try action(#"{"kind":"media","command":42}"#)
        #expect(failureCode(await handler.handle(.action(invalid))) == .forbidden)
    }

    // Checks that the socket origin runs a page action only.
    @Test func actionFromSocketIsLimited() async throws {
        let workspace = RecordingWorkspace()
        let pages = RecordingPages()
        let handler = makeHandler(workspace: workspace, pages: pages)

        #expect(await handler.handle(.action(try action(#"{"kind":"page","to":"next"}"#))) == .ok)
        let targets = await MainActor.run { pages.targets }
        #expect(targets == [.next])

        let openURL = await handler.handle(.action(try action(#"{"kind":"open-url","url":"https://example.com"}"#)))
        #expect(failureCode(openURL) == .forbidden)
        let openLayout = await handler.handle(.action(try action(#"{"kind":"open-layout","path":"/tmp/other.json"}"#)))
        #expect(failureCode(openLayout) == .forbidden)
        #expect(workspace.callCount == 0)

        let bad = await handler.handle(.action(try action(#"{"kind":5}"#)))
        #expect(bad == .failure(ProtocolError(code: .badRequest, message: "bad action")))
    }

    // Checks that reload calls the closure and replies ok.
    @Test func reloadCallsClosure() async {
        let calls = Counter()
        let handler = makeHandler(reload: { calls.increment() })
        #expect(await handler.handle(.reload) == .ok)
        #expect(calls.value == 1)
    }

    // Checks that a claude-hook request replies ok and writes the session topic.
    @Test func claudeHookPublishesSession() async throws {
        let store = StateStore()
        let handler = makeHandler(store: store)
        let event = ClaudeHookEvent(sessionID: "S1", cwd: "/Users/example/code/proj", eventName: "UserPromptSubmit")
        #expect(await handler.handle(.claudeHook(event: event, at: Date(), terminal: "com.example.term")) == .ok)
        let session = try #require(await store.get(Topic("claude.session.s1")!)).value.decode(ClaudeSession.self)
        #expect(session.state == .working)
        #expect(session.terminal == "com.example.term")

        // An event with no valid topic also replies ok: a hook has no use for an error.
        let bad = ClaudeHookEvent(sessionID: "", eventName: "Stop")
        #expect(await handler.handle(.claudeHook(event: bad, at: Date(), terminal: nil)) == .ok)
    }

    // Checks that a bad pattern is rejected and a good one gives a stream.
    @Test func subscribeRejectsBadPattern() async {
        let handler = makeHandler()
        guard case .failure(let error) = await handler.subscribe(pattern: "a.*.b") else {
            Issue.record("a bad pattern gave a stream")
            return
        }
        #expect(error.code == .invalidTopic)
        guard case .success = await handler.subscribe(pattern: "a.*") else {
            Issue.record("a good pattern gave an error")
            return
        }
    }

    // Checks that the socket cannot read, write, delete or watch a private topic.
    @Test func privateTopicRefused() async {
        let handler = makeHandler()
        let refused = ProtocolError(code: .forbidden, message: "private topic")
        #expect(await handler.handle(.get(topic: "calendar.today")) == .failure(refused))
        #expect(await handler.handle(.publish(topic: "calendar.today", value: .null, ttl: nil)) == .failure(refused))
        #expect(await handler.handle(.delete(topic: "calendar.today")) == .failure(refused))
        for pattern in ["calendar.today", "calendar.*"] {
            guard case .failure(let error) = await handler.subscribe(pattern: pattern) else {
                Issue.record("a private pattern gave a stream")
                continue
            }
            #expect(error == refused)
        }
    }

    // Checks that list and the wide subscription hide private entries and still show others.
    @Test func privateTopicHidden() async throws {
        let store = StateStore()
        let handler = makeHandler(store: store)
        try await store.publish(Topic("calendar.today")!, .number(1))
        try await store.publish(Topic("other")!, .number(2))
        guard case .entries(let entries) = await handler.handle(.list(prefix: nil)) else {
            Issue.record("list gave no entries")
            return
        }
        #expect(entries.map(\.topic.name) == ["other"])
        guard case .success(let stream) = await handler.subscribe(pattern: "*") else {
            Issue.record("no stream")
            return
        }
        try await store.publish(Topic("calendar.next")!, .number(3))
        try await store.publish(Topic("other2")!, .number(4))
        let seen = await withTaskGroup(of: [String].self) { group in
            group.addTask {
                var names: [String] = []
                for await change in stream {
                    if case .set(let entry) = change { names.append(entry.topic.name) }
                    if names.count == 2 { break }
                }
                return names
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return []
            }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
        #expect(seen == ["other", "other2"])
    }

    // Checks that weather and timer topics are read-only for publish and delete, and open for get.
    @Test func hostTopicsReadOnly() async throws {
        let store = StateStore()
        let handler = makeHandler(store: store)
        let weather = ProtocolError(code: .reservedTopic, message: "weather topics are read-only")
        let timer = ProtocolError(code: .reservedTopic, message: "timer topics are read-only")
        #expect(await handler.handle(.publish(topic: "weather.london", value: .null, ttl: nil)) == .failure(weather))
        #expect(await handler.handle(.delete(topic: "weather.london")) == .failure(weather))
        #expect(await handler.handle(.publish(topic: "timer.focus", value: .null, ttl: nil)) == .failure(timer))
        #expect(await handler.handle(.delete(topic: "timer.focus")) == .failure(timer))
        try await store.publish(Topic("weather.london")!, .number(5))
        guard case .entry(let entry) = await handler.handle(.get(topic: "weather.london")) else {
            Issue.record("get of a weather topic gave no entry")
            return
        }
        #expect(entry.value == .number(5))
    }

    // Checks that the socket cannot run a timer action, and the timer service gets no call.
    @Test func timerActionForbidden() async throws {
        let timers = FakeTimers()
        let handler = makeHandler(timers: timers)
        let reply = await handler.handle(.action(try action(#"{"kind":"timer","id":"focus","op":"toggle"}"#)))
        #expect(failureCode(reply) == .forbidden)
        #expect(timers.calls.isEmpty)
    }

    // Checks that the socket cannot run a level action, and that the level service gets no call.
    @Test func levelActionForbidden() async throws {
        let levels = FakeLevels()
        let runner = ActionRunner(
            workspace: RecordingWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { nil },
            levels: [.volume: levels, .edgeBrightness: levels])
        let store = StateStore()
        let handler = LedgeRequestHandler(store: store, runner: runner, reload: {}, claude: ClaudeSessionService(store: store))
        for control in ["volume", "edgeBrightness"] {
            let reply = await handler.handle(.action(try action(#"{"kind":"level","control":"\#(control)","op":"set","value":0.3}"#)))
            #expect(failureCode(reply) == .forbidden)
        }
        #expect(levels.calls.isEmpty)
    }
}
