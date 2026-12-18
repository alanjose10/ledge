import CoreGraphics
import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeWidgets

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
    let data = try! LedgeJSON.encoder().encode(value)
    return entry(id, try! LedgeJSON.decoder().decode(JSONValue.self, from: data))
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
        instanceID: "w1", config: .emptyObject, size: GridSize(columns: 8, rows: 4),
        metrics: GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize.required),
        actions: actions, state: StateStore(), apps: apps)
}

@Suite struct ClaudeSessionsWidgetTests {
    // Checks that a short list can show more detail without loss of rows on a busy day.
    @Test func adaptiveRows() {
        let tall = GridSize(columns: 8, rows: 9)
        #expect(ClaudeSessionsWidget.expandsRows(size: tall, count: 5, capacity: 10))
        #expect(!ClaudeSessionsWidget.expandsRows(size: tall, count: 7, capacity: 10))
        #expect(!ClaudeSessionsWidget.expandsRows(size: tall, count: 11, capacity: 10))
        #expect(!ClaudeSessionsWidget.expandsRows(size: GridSize(columns: 8, rows: 4), count: 2, capacity: 5))
    }

    // Rows are needs-you, working, done, idle; inside one state the most recent change first.
    @Test func rowsAreSortedByStateThenRecentChange() {
        let rows = ClaudeSessionsWidget.rows(from: [
            session("a", .idle, since: 1),
            session("b", .working, since: 5),
            session("c", .needsYou, since: 9),
            session("d", .working, since: 2),
            session("e", .done, since: 3),
        ])
        #expect(rows.map(\.id) == ["c", "b", "d", "e", "a"].map { "claude.session." + $0 })
        #expect(rows.map(\.state) == [.needsYou, .working, .working, .done, .idle])
    }

    // Two rows with the same state and the same since are in the order of their id.
    @Test func equalRowsAreSortedById() {
        let rows = ClaudeSessionsWidget.rows(from: [session("z", .done, since: 0), session("m", .done, since: 0)])
        #expect(rows.map(\.id) == ["claude.session.m", "claude.session.z"])
    }

    // The order does not depend on the input order.
    @Test func orderIsStableForAnyInputOrder() {
        let input = [
            session("b", .needsYou, since: 3), session("a", .needsYou, since: 3), session("c", .needsYou, since: 7),
            session("d", .idle, since: 9), session("e", .working, since: 0),
        ]
        let expected = ["c", "a", "b", "e", "d"].map { "claude.session." + $0 }
        #expect(ClaudeSessionsWidget.rows(from: input).map(\.id) == expected)
        #expect(ClaudeSessionsWidget.rows(from: input.reversed()).map(\.id) == expected)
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
        #expect(rows.first?.id == "claude.session.s199")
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

    // Tiles of 5 or more rows use text, dot, spacing and row height 1.3 to 1.5 times those of 4-row tiles.
    @Test func rowStyleGrowsInTallSizes() {
        for size in [GridSize(columns: 8, rows: 4), GridSize(columns: 16, rows: 4)] {
            #expect(ClaudeSessionsWidget.rowStyle(for: size).fontSize == 22)
            #expect(ClaudeSessionsWidget.rowStyle(for: size).rowHeight == 44)
        }
        let small = ClaudeSessionsWidget.rowStyle(for: GridSize(columns: 8, rows: 4))
        for size in [GridSize(columns: 8, rows: 5), GridSize(columns: 8, rows: 9), GridSize(columns: 12, rows: 9)] {
            let large = ClaudeSessionsWidget.rowStyle(for: size)
            for (a, b) in [
                (large.fontSize, small.fontSize), (large.dotSize, small.dotSize), (large.spacing, small.spacing),
                (large.rowHeight, small.rowHeight),
            ] {
                #expect((1.3...1.5).contains(a / b))
            }
        }
    }

    // On the 2560×720 strip, 5 rows fit in 8×4 and 8×5, and 10 rows fit in 8×9 and 12×9.
    @Test func rowsThatFitForEachSize() {
        let metrics = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize.required)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 8, rows: 4), metrics: metrics) == 5)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 8, rows: 5), metrics: metrics) == 5)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 8, rows: 9), metrics: metrics) == 10)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 12, rows: 9), metrics: metrics) == 10)
    }

    // The count of rows that fit does not change with the scale of the display.
    @Test func rowsThatFitAtHalfScale() {
        let metrics = GridMetrics(container: CGSize(width: 1280, height: 360), grid: GridSize.required)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 8, rows: 4), metrics: metrics) == 5)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 12, rows: 9), metrics: metrics) == 10)
    }

    // A zero container or an empty grid gives no rows.
    @Test func rowsThatFitWithUnusableMetrics() {
        let size = GridSize(columns: 12, rows: 9)
        let zero = GridMetrics(container: .zero, grid: GridSize.required)
        let empty = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 0, rows: 0))
        #expect(ClaudeSessionsWidget.rowsThatFit(size: size, metrics: zero) == 0)
        #expect(ClaudeSessionsWidget.rowsThatFit(size: size, metrics: empty) == 0)
    }

    // In 12×9, ten sessions all fit; twelve sessions show nine rows and the line "+3 more".
    @Test func overflowInFullHeight() {
        let metrics = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize.required)
        let fit = ClaudeSessionsWidget.rowsThatFit(size: GridSize(columns: 12, rows: 9), metrics: metrics)
        #expect(StatusListWidget.visibleRows(itemCount: 10, capacity: fit) == (shown: 10, more: 0))
        #expect(StatusListWidget.visibleRows(itemCount: 12, capacity: fit) == (shown: 9, more: 3))
    }

    // Only a needs-you row gets the tint and the strong project name.
    @Test func onlyNeedsYouIsEmphasized() {
        #expect(ClaudeSessionsWidget.isEmphasized(.needsYou))
        #expect(!ClaudeSessionsWidget.isEmphasized(.working))
        #expect(!ClaudeSessionsWidget.isEmphasized(.done))
        #expect(!ClaudeSessionsWidget.isEmphasized(.idle))
    }

    // The state word "needs you" shows only for a needs-you row in a tile of 10 or more columns.
    @Test func stateWordOnlyInWideSize() {
        let wide = GridSize(columns: 10, rows: 4)
        #expect(ClaudeSessionsWidget.stateWord(.needsYou, size: wide) == "needs you")
        #expect(ClaudeSessionsWidget.stateWord(.working, size: wide) == nil)
        #expect(ClaudeSessionsWidget.stateWord(.done, size: wide) == nil)
        #expect(ClaudeSessionsWidget.stateWord(.idle, size: wide) == nil)
        #expect(ClaudeSessionsWidget.stateWord(.needsYou, size: GridSize(columns: 12, rows: 9)) == "needs you")
        #expect(ClaudeSessionsWidget.stateWord(.needsYou, size: GridSize(columns: 9, rows: 9)) == nil)
        #expect(ClaudeSessionsWidget.stateWord(.needsYou, size: GridSize(columns: 8, rows: 4)) == nil)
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

    // registerBuiltIns adds the widget with a minimum size of 8×4, and each larger size up to the full grid.
    @MainActor @Test func isRegisteredWithMinimumSize() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let rule = registry.sizeRule(for: "claude.sessions")
        #expect(rule?.allows(GridSize(columns: 8, rows: 4)) == true)
        #expect(rule?.allows(GridSize(columns: 8, rows: 9)) == true)
        #expect(rule?.allows(GridSize(columns: 12, rows: 9)) == true)
        #expect(rule?.allows(GridSize(columns: 9, rows: 5)) == true)
        #expect(rule?.allows(GridSize(columns: 7, rows: 4)) == false)
        #expect(rule?.allows(GridSize(columns: 8, rows: 3)) == false)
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
            spec: WidgetSpec(id: "c1", type: "claude.sessions", frame: GridFrame(x: 0, y: 0, w: 8, h: 4), config: .emptyObject),
            problem: nil)
        let result = registry.makeView(
            for: widget, metrics: GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize.required),
            actions: RecordingActions(), state: StateStore(), apps: RecordingApps())
        if case .failure(let problem) = result { Issue.record("Unexpected problem: \(problem)") }
    }
}

// Checks that a row keeps a valid tmux name only and shows it in front of the project.
@Test func rowNameShowsTmux() {
    var value = ClaudeSession(sessionId: "a", project: "repo", state: .idle, since: base, at: base, tmux: "work")
    func rows() -> [ClaudeSessionsWidget.Row] {
        let data = try! LedgeJSON.encoder().encode(value)
        return ClaudeSessionsWidget.rows(from: [entry("a", try! LedgeJSON.decoder().decode(JSONValue.self, from: data))])
    }
    #expect(rows().first?.tmux == "work")
    #expect(rows().first.map(ClaudeSessionsWidget.rowName) == "[work] repo")
    value.tmux = "bad\nname"
    #expect(rows().first?.tmux == nil)
    #expect(rows().first.map(ClaudeSessionsWidget.rowName) == "repo")
}
