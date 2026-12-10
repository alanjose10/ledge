import CoreGraphics
import Foundation
import Synchronization
import Testing
import EdgeCore
@testable import EdgeWidgets

private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ id: String, _ value: JSONValue) -> StateEntry {
    StateEntry(topic: Topic("claude.session." + id)!, value: value, updatedAt: base)
}

private func session(
    _ id: String, _ state: ClaudeSessionState, since: TimeInterval, title: String? = nil, message: String? = nil,
    terminal: String? = nil
) -> StateEntry {
    let value = ClaudeSession(
        sessionId: id, cwd: "/Users/someone/code/" + id, project: "p-" + id, title: title, state: state,
        since: base.addingTimeInterval(since), at: base, message: message, terminal: terminal)
    let data = try! EdgeJSON.encoder().encode(value)
    return entry(id, try! EdgeJSON.decoder().decode(JSONValue.self, from: data))
}

private func row(_ id: String, _ state: ClaudeSessionState, terminal: String? = nil) -> ClaudeSessionsWidget.Row {
    ClaudeSessionsWidget.Row(
        id: "claude.session." + id, project: id, title: nil, state: state, since: base, message: nil, terminal: terminal)
}

@MainActor private final class RecordingApps: AppActivating {
    var bundleIDs: [String] = []
    func activateRunningApp(bundleID: String) { bundleIDs.append(bundleID) }
}

private final class RecordingActions: ActionDispatching {
    let calls = Mutex(0)
    func run(_ action: Action) async -> Result<Void, ActionError> {
        calls.withLock { $0 += 1 }
        return .success(())
    }
}

@MainActor private func context(actions: any ActionDispatching, apps: (any AppActivating)?) -> WidgetContext {
    WidgetContext(
        instanceID: "w1", config: .emptyObject, size: GridSize(columns: 4, rows: 2),
        metrics: GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 16, rows: 4)),
        actions: actions, state: StateStore(), apps: apps)
}

@Suite struct ClaudeSessionsWidgetTests {
    // Rows are needs-you, working, done, idle; inside one state the oldest first.
    @Test func rowsAreSortedByStateThenAge() {
        let rows = ClaudeSessionsWidget.rows(from: [
            session("a", .idle, since: 1),
            session("b", .working, since: 5),
            session("c", .needsYou, since: 9),
            session("d", .working, since: 2),
            session("e", .done, since: 3),
        ])
        #expect(rows.map(\.id) == ["c", "d", "b", "e", "a"].map { "claude.session." + $0 })
        #expect(rows.map(\.state) == [.needsYou, .working, .working, .done, .idle])
    }

    // Two rows with the same state and the same since are in the order of their id.
    @Test func equalRowsAreSortedById() {
        let rows = ClaudeSessionsWidget.rows(from: [session("z", .done, since: 0), session("m", .done, since: 0)])
        #expect(rows.map(\.id) == ["claude.session.m", "claude.session.z"])
    }

    // A row takes its fields from the session value and never shows the cwd.
    @Test func rowFields() {
        let rows = ClaudeSessionsWidget.rows(from: [
            session("a", .needsYou, since: 4, title: "Fix it", message: "Allow Bash?", terminal: "com.example.term"),
        ])
        #expect(rows == [ClaudeSessionsWidget.Row(
            id: "claude.session.a", project: "p-a", title: "Fix it", state: .needsYou,
            since: base.addingTimeInterval(4), message: "Allow Bash?", terminal: "com.example.term")])
    }

    // A terminal that is not a valid bundle identifier becomes nil in the row.
    @Test func invalidTerminalIsDropped() {
        let rows = ClaudeSessionsWidget.rows(from: [
            session("a", .done, since: 0, terminal: "/Applications/Calculator.app"),
            session("b", .done, since: 1, terminal: ""),
        ])
        #expect(rows.map(\.terminal) == [nil, nil])
    }

    // A value that does not decode to a session is skipped.
    @Test func badValuesAreSkipped() {
        var weird = session("w", .done, since: 0).value
        if case .object(var fields) = weird {
            fields["state"] = .string("weird")
            weird = .object(fields)
        }
        let rows = ClaudeSessionsWidget.rows(from: [
            entry("junk", .string("junk")),
            entry("w", weird),
            session("ok", .working, since: 0),
        ])
        #expect(rows.map(\.id) == ["claude.session.ok"])
    }

    // The widget follows claude.session.* and no other topic.
    @Test func observesSessionTopics() {
        #expect(ClaudeSessionsWidget.pattern == TopicPattern("claude.session.*"))
        #expect(ClaudeSessionsWidget.pattern.matches(Topic("claude.session.abc")!))
        #expect(!ClaudeSessionsWidget.pattern.matches(Topic("claude.sessions")!))
        #expect(!ClaudeSessionsWidget.pattern.matches(Topic("core.session.abc")!))
    }

    // No entries give no rows, and 200 entries give 200 rows.
    @Test func zeroAndManySessions() {
        #expect(ClaudeSessionsWidget.rows(from: []).isEmpty)
        let many = (0..<200).map { session(String(format: "s%03d", $0), .working, since: Double($0)) }
        let rows = ClaudeSessionsWidget.rows(from: many)
        #expect(rows.count == 200)
        #expect(rows.first?.id == "claude.session.s000")
        #expect(StatusListWidget.visibleRows(itemCount: rows.count, capacity: 6) == (shown: 5, more: 195))
    }

    // The count is the number of needs-you rows.
    @Test func needsYouCount() {
        let rows = [row("a", .needsYou), row("b", .working), row("c", .needsYou), row("d", .done), row("e", .idle)]
        #expect(ClaudeSessionsWidget.needsYouCount(rows) == 2)
        #expect(ClaudeSessionsWidget.needsYouCount([]) == 0)
    }

    // The dimmed text is the title, except in needs-you where the message wins.
    @Test func detailText() {
        var value = row("a", .working)
        value.title = "Title"
        value.message = "Message"
        #expect(ClaudeSessionsWidget.detailText(value) == "Title")
        value.state = .needsYou
        #expect(ClaudeSessionsWidget.detailText(value) == "Message")
        value.message = nil
        #expect(ClaudeSessionsWidget.detailText(value) == "Title")
        value.state = .done
        value.title = nil
        value.message = "Message"
        #expect(ClaudeSessionsWidget.detailText(value) == "Message")
        value.message = nil
        #expect(ClaudeSessionsWidget.detailText(value) == nil)
    }

    // Seconds below a minute, minutes below an hour, then hours and minutes; a negative time is 0s.
    @Test func elapsedText() {
        func text(_ seconds: TimeInterval) -> String {
            ClaudeSessionsWidget.elapsedText(since: base, now: base.addingTimeInterval(seconds))
        }
        #expect(text(0) == "0s")
        #expect(text(59) == "59s")
        #expect(text(60) == "1m")
        #expect(text(3599) == "59m")
        #expect(text(3600) == "1h 0m")
        #expect(text(7325) == "2h 2m")
        #expect(text(-5) == "0s")
    }

    // A since far in the past or the future from untrusted state gives a text and does not trap.
    @Test func elapsedTextWithExtremeDates() {
        let far = Date(timeIntervalSince1970: -1e300)
        #expect(ClaudeSessionsWidget.elapsedText(since: far, now: base).hasSuffix("m"))
        #expect(ClaudeSessionsWidget.elapsedText(since: Date(timeIntervalSince1970: 1e300), now: base) == "0s")
    }

    // The row count that fits is the whole number of rows in the height; a bad height gives 0.
    @Test func capacity() {
        #expect(ClaudeSessionsWidget.capacity(height: 200, rowHeight: 40) == 5)
        #expect(ClaudeSessionsWidget.capacity(height: 239, rowHeight: 40) == 5)
        #expect(ClaudeSessionsWidget.capacity(height: 39, rowHeight: 40) == 0)
        #expect(ClaudeSessionsWidget.capacity(height: -10, rowHeight: 40) == 0)
        #expect(ClaudeSessionsWidget.capacity(height: 200, rowHeight: 0) == 0)
        #expect(ClaudeSessionsWidget.capacity(height: .infinity, rowHeight: 40) == 0)
        #expect(ClaudeSessionsWidget.capacity(height: .nan, rowHeight: 40) == 0)
    }

    // The overflow row names the number of rows that are not shown.
    @Test func overflowText() {
        #expect(ClaudeSessionsWidget.overflowText(more: 3) == "+3 more")
    }

    // The config has no fields and ignores unknown fields.
    @Test func configIgnoresUnknownFields() throws {
        _ = try JSONDecoder().decode(ClaudeSessionsWidget.Config.self, from: Data("{}".utf8))
        _ = try JSONDecoder().decode(ClaudeSessionsWidget.Config.self, from: Data(#"{"topic":"x","n":1}"#.utf8))
    }

    // registerBuiltIns adds the widget with the sizes 4×2, 4×4 and 6×4 only.
    @MainActor @Test func isRegisteredWithFixedSizes() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let rule = registry.sizeRule(for: "claude.sessions")
        #expect(rule?.allows(GridSize(columns: 4, rows: 2)) == true)
        #expect(rule?.allows(GridSize(columns: 4, rows: 4)) == true)
        #expect(rule?.allows(GridSize(columns: 6, rows: 4)) == true)
        #expect(rule?.allows(GridSize(columns: 3, rows: 2)) == false)
        #expect(rule?.allows(GridSize(columns: 5, rows: 2)) == false)
    }

    // Review Focus 6: the widget passes the bundle identifier to the activator and to nothing else.
    @MainActor @Test func tapUsesOnlyTheActivator() {
        let apps = RecordingApps()
        let actions = RecordingActions()
        ClaudeSessionsWidget.tap(row("a", .needsYou, terminal: "com.example.term"), context: context(actions: actions, apps: apps))
        #expect(apps.bundleIDs == ["com.example.term"])
        #expect(actions.calls.withLock { $0 } == 0)
    }

    // A row with no terminal or an invalid terminal does nothing on a tap.
    @MainActor @Test func tapWithoutValidTerminalDoesNothing() {
        let apps = RecordingApps()
        let actions = RecordingActions()
        let context = context(actions: actions, apps: apps)
        ClaudeSessionsWidget.tap(row("a", .done), context: context)
        ClaudeSessionsWidget.tap(row("b", .done, terminal: "/Applications/Calculator.app"), context: context)
        ClaudeSessionsWidget.tap(row("c", .done, terminal: "com.example.term;open"), context: context)
        #expect(apps.bundleIDs.isEmpty)
        #expect(actions.calls.withLock { $0 } == 0)
    }

    // A context with no activator accepts a tap and does nothing.
    @MainActor @Test func tapWithoutActivatorDoesNothing() {
        let actions = RecordingActions()
        ClaudeSessionsWidget.tap(row("a", .done, terminal: "com.example.term"), context: context(actions: actions, apps: nil))
        #expect(actions.calls.withLock { $0 } == 0)
    }

    // The widget makes a view through the registry with an empty config.
    @MainActor @Test func makesView() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let widget = PlacedWidget(
            spec: WidgetSpec(id: "c1", type: "claude.sessions", frame: GridFrame(x: 0, y: 0, w: 4, h: 2), config: .emptyObject),
            problem: nil)
        let result = registry.makeView(
            for: widget, metrics: GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 16, rows: 4)),
            actions: RecordingActions(), state: StateStore(), apps: RecordingApps())
        if case .failure(let problem) = result { Issue.record("Unexpected problem: \(problem)") }
    }
}
