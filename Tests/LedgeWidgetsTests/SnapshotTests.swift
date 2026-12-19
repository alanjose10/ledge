import AppKit
import SwiftUI
import Testing
import LedgeCore
@testable import LedgeWidgets

private struct NoActions: ActionDispatching {
    func run(_ action: Action) async -> Result<Void, ActionError> { .success(()) }
}

/// Draws each page of a layout into a PNG file, so a person can examine a style change with no dashboard panel.
/// It runs only with `LEDGE_SNAPSHOT_DIR`. `LEDGE_SNAPSHOT_LAYOUT` names a layout file; the default layout is used
/// without it. The window is never shown, and the web widget loads no page.
/// `LEDGE_SNAPSHOT_STATES` and `LEDGE_SNAPSHOT_WAIT_MS` change the sample sessions and the time before each picture.
/// `LEDGE_SNAPSHOT_MUTED=1` mutes the sample volume, so a volume slider shows its muted look.
/// `LEDGE_SNAPSHOT_USAGE` supplies the JSON value for the `usage.ai` topic.
/// The slide test writes `slide-40ms.png`, `slide-90ms.png` and `slide-140ms.png`: frames of a page slide.
private let snapshotDirectory = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_DIR"]

@MainActor @Suite struct SnapshotTests {

    private func value<T: Encodable>(_ item: T) throws -> JSONValue {
        try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(item))
    }

    private func sampleState() async throws -> StateStore {
        let store = StateStore()
        let now = Date()
        // Use local examples so a snapshot never sends a GitHub request.
        if ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_GITHUB"] == "1" {
            let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-480))
            let response = """
            {"data":{"review":{"issueCount":4,"nodes":[
              {"number":48,"title":"Fix calendar refresh","repository":{"nameWithOwner":"demo/ledge"},"createdAt":"\(stamp)"},
              {"number":126,"title":"Add offline mode","repository":{"nameWithOwner":"demo/notes"},"createdAt":"\(stamp)"},
              {"number":72,"title":"Retry failed uploads","repository":{"nameWithOwner":"demo/sync"},"createdAt":"\(stamp)"},
              {"number":76,"title":"Update shortcuts","repository":{"nameWithOwner":"demo/notes"},"createdAt":"\(stamp)"}]},
             "approved":{"issueCount":2,"nodes":[
              {"number":51,"title":"Refine timer controls","repository":{"nameWithOwner":"demo/ledge"},"createdAt":"\(stamp)",
               "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}},
              {"number":121,"title":"Improve search results","repository":{"nameWithOwner":"demo/notes"},"createdAt":"\(stamp)",
               "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING"}}}]}}]}}}
            """
            try await store.publish(GitHubInbox.topic, try value(GitHubInbox.parse(response)))
        }
        if let path = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_USAGE"] {
            let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { try? file.close() }
            let input = try file.read(upToCount: StateStore.maxValueBytes)
            let bytes = try #require(input)
            try await store.publish(Topic("usage.ai")!, LedgeJSON.decoder().decode(JSONValue.self, from: bytes))
        }
        if let sample = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_ATTENTION"] {
            var feed = Attention()
            if sample != "quiet" {
                for (index, kind) in ["approval", "user_input", "review"].enumerated() {
                    if sample == "single", index > 0 { break }
                    feed.rows.append(.init(provider: index == 0 ? "Claude" : "Codex",
                        project: ["Ledge", "Website", "Server"][index],
                        title: ["Allow the test suite to run?", "Which branch should I use?", "Review the API changes"][index],
                        kind: kind, since: now.addingTimeInterval(-[480, 180, 60][index]),
                        environment: UUID(), thread: "sample"))
                }
            }
            for (i, source) in ["T3", "tmux · dev", "Desktop", "Terminal"].enumerated() {
                var row = Attention.Request(provider: i == 1 ? "Codex" : "Claude",
                    project: ["Ledge", "Website", "Server", "Notes"][i],
                    title: ["Update calendar filters", "Fix the build", "Add a rate limit", "Edit the README"][i],
                    kind: ["Active", "Open", "Idle", "Idle"][i], since: now.addingTimeInterval(-Double(i + 1) * 180))
                row.source = source
                row.terminal = "com.apple.Terminal"
                feed.sessions.append(row)
            }
            try await store.publish(Attention.topic, try value(feed))
        }
        let sessions: [(String, ClaudeSessionState, String?, String?, TimeInterval)] = [
            ("dashboard", .needsYou, "Restyle the widgets", "Permission needed to run a command", 95),
            ("api-server", .working, "Add the rate limit", nil, 340),
            ("website", .working, "Fix the build", nil, 42),
            ("notes", .done, "Sort the reading list", nil, 1260),
            ("dotfiles", .idle, nil, nil, 8200),
        ]
        // `LEDGE_SNAPSHOT_STATES` gives all sample sessions one state, or no sessions with `none`.
        let forced = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_STATES"]
        for (index, item) in sessions.enumerated() where forced != "none" {
            let session = ClaudeSession(
                sessionId: "s\(index)", project: item.0, title: item.2,
                state: forced.flatMap(ClaudeSessionState.init(rawValue:)) ?? item.1,
                since: now.addingTimeInterval(-item.4), at: now, message: item.3)
            try await store.publish(Topic("claude.session.s\(index)")!, try value(session))
        }
        let music = NowPlayingInfo(
            source: .chrome, playing: true, title: "Midnight City", artist: "M83",
            duration: 243, position: 71, positionAt: now)
        try await store.publish(Topic("core.now-playing")!, try value(music))
        try await store.publish(Topic("note")!, .string("Hello"))
        try await store.publish(
            Topic("mac.power")!, .object(["title": .string("Power"), "text": .string("82% on battery")]))
        try await store.publish(
            Topic("mac.disk")!,
            .object(["label": .string("Disk space used"), "value": .number(0.55), "state": .string("ok")]))
        try await store.publish(
            Topic("dev.services")!,
            .object([
                "items": .array([
                    .object(["label": .string("web"), "state": .string("ok"), "detail": .string("3000")]),
                    .object(["label": .string("api"), "state": .string("ok"), "detail": .string("8000")]),
                    .object(["label": .string("db"), "state": .string("error"), "detail": .string("5432")]),
                    .object(["label": .string("worker"), "state": .string("running"), "detail": .string("9000")]),
                    .object(["label": .string("cache"), "state": .string("idle"), "detail": .string("6379")]),
                ])
            ]))
        try await store.publish(
            Topic("github.reviews")!,
            .object(["title": .string("Reviews"), "text": .string("3 to review"), "color": .string("#FF9F0A")]))
        try await store.publish(
            Topic("usage.claude")!,
            .object([
                "title": .string("Usage"),
                "windows": .array([
                    .object([
                        "label": .string("Current"), "used": .number(34),
                        "resetsAt": .number(now.timeIntervalSince1970 + 8040), "period": .number(18_000),
                    ]),
                    .object([
                        "label": .string("Weekly"), "used": .number(52),
                        "resetsAt": .number(now.timeIntervalSince1970 + 388_800), "period": .number(604_800),
                    ]),
                    .object([
                        "label": .string("Today"), "used": .number(61),
                        "resetsAt": .number(now.timeIntervalSince1970 + 18_000), "period": .number(86_400),
                    ]),
                ]),
                "stats": .array([
                    .object(["label": .string("Burn"), "value": .string("0.8%/h"), "detail": .string("On track"),
                             "color": .string("#30D158")]),
                    .object(["label": .string("Tokens"), "value": .string("401M"), "detail": .string("Today")]),
                    .object(["label": .string("API value"), "value": .string("$265"), "detail": .string("Today")]),
                ]),
                "series": .object([
                    "label": .string("7 days, % of week"),
                    "values": .array([4, 11, 19, 8, 0, 13, 9].map { .number($0) }),
                    "labels": .array(["F", "S", "S", "M", "T", "W", "T"].map { .string($0) }),
                    "mark": .number(14.29),
                ]),
            ]))
        let hourly: [JSONValue] = [(61, 11.0), (63, 10.0), (3, 10.0), (2, 9.0), (1, 8.0), (0, 7.0)].enumerated().map {
            .object([
                "at": .number(now.timeIntervalSince1970 + 600 + Double($0.offset) * 3600),
                "temperature": .number($0.element.1), "code": .number(Double($0.element.0)), "isDay": .bool($0.offset < 4),
            ])
        }
        try await store.publish(
            Topic("weather.london-gb")!,
            .object([
                "city": .string("London"), "latitude": .number(51.51), "longitude": .number(-0.13),
                "updatedAt": .number(now.timeIntervalSince1970 - 300),
                "now": .object(["temperature": .number(11.4), "code": .number(3), "isDay": .bool(true)]),
                "today": .object(["high": .number(13), "low": .number(7.2), "rainChance": .number(40)]),
                "hours": .array(hourly),
            ]))
        let calendar = Calendar.current
        func visit(_ title: String, _ days: Int, _ hour: Int, home: Bool = false) -> CalendarItem {
            let start = calendar.date(
                byAdding: DateComponents(day: days, hour: hour), to: calendar.startOfDay(for: now)) ?? now
            return CalendarItem(
                title: title, calendar: home ? "Home" : "Work", colorHex: home ? "#30D158" : "#0A84FF",
                start: start, end: start.addingTimeInterval(3600), isAllDay: false, declined: false, cancelled: false)
        }
        var live = visit("Standup", 0, 0)
        live.start = now.addingTimeInterval(-600)
        live.end = now.addingTimeInterval(900)
        var holiday = visit("Holiday", 4, 0, home: true)
        holiday.isAllDay = true
        holiday.end = CalendarToday.nextMidnight(after: holiday.start, calendar: calendar)
        let agenda = CalendarToday.select([
            live, visit("Review", 0, 19), visit("Dinner", 0, 20, home: true),
            visit("Dentist", 1, 9, home: true), visit("Lunch", 1, 12, home: true),
            visit("Planning", 3, 11), holiday,
        ], now: now, calendar: calendar)
        try await store.publish(CalendarToday.topic, CalendarToday.value(agenda))
        let muted = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_MUTED"] == "1"
        try await store.publish(Topic("core.volume")!, LevelTopicValue.volume(level: 0.42, muted: muted))
        try await store.publish(
            Topic("core.edge-brightness")!, .object(["level": .number(0.95), "raw": .number(95), "max": .number(100)]))
        let timers: [(String, TimerState)] = [
            ("focus", .running(duration: 1500, endsAt: now.addingTimeInterval(840))),
            ("timer-run-1x1", .running(duration: 1500, endsAt: now.addingTimeInterval(840))),
            ("timer-run-1x2", .running(duration: 7200, endsAt: now.addingTimeInterval(4521))),
            ("timer-pause-1x1", .paused(duration: 600, left: 300)),
            ("timer-pause-2x1", .paused(duration: 600, left: 300)),
            ("timer-pause-2x2", .paused(duration: 3000, left: 1820)),
            ("timer-done-1x1", .finished(duration: 5400, endedAt: now.addingTimeInterval(-60))),
            ("timer-done-2x1", .finished(duration: 5400, endedAt: now.addingTimeInterval(-60))),
        ]
        for (id, timer) in timers {
            try await store.publish(Topic("timer." + id)!, try #require(timer.value))
        }
        return store
    }

    // Draws each page with sample state and writes one PNG file for each page.
    @Test(.enabled(if: snapshotDirectory != nil)) func drawPages() async throws {
        let directory = URL(fileURLWithPath: try #require(snapshotDirectory))
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        let json: Data
        if let path = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_LAYOUT"] {
            json = try Data(contentsOf: URL(fileURLWithPath: path))
        } else {
            json = Data(DefaultLayout.json.utf8)
        }
        let layout = try LayoutLoader.load(json, sizeRule: registry.sizeRule(for:)).get()
        let model = DashboardModel()
        model.apply(layout: layout, error: nil)
        let store = try await sampleState()

        let size = CGSize(width: 2560, height: 720)
        let host = NSHostingView(
            rootView: GridView(model: model, registry: registry, actions: NoActions(), state: store)
                .environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        // The window gives the views their tasks. It is never put on a display.
        let window = NSWindow(
            contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host

        for (index, name) in model.pageNames.enumerated() {
            try model.switchPage(.index(index))
            // `LEDGE_SNAPSHOT_WAIT_MS` gives a widget with a history, such as the system graph, time to fill.
            let wait = ProcessInfo.processInfo.environment["LEDGE_SNAPSHOT_WAIT_MS"].flatMap(Int.init) ?? 700
            try await Task.sleep(for: .milliseconds(min(max(wait, 100), 60_000)))
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("page-\(index)-\(name).png"))
        }
    }

    // Draws three frames of a slide between two fixed pages, to show that tile content moves with its tile, also for a tile with data.
    @Test(.enabled(if: snapshotDirectory != nil)) func drawSlide() async throws {
        let directory = URL(fileURLWithPath: try #require(snapshotDirectory))
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        let json = """
            {"version": 1, "grid": {"columns": 32, "rows": 9}, "pages": [
              {"name": "A", "widgets": [
                {"id": "note-a", "type": "core.text", "frame": [0, 0, 12, 4], "config": {"topic": "note"}},
                {"id": "clock", "type": "core.clock", "frame": [12, 0, 8, 4]}]},
              {"name": "B", "widgets": [
                {"id": "note-b", "type": "core.text", "frame": [0, 0, 12, 4], "config": {"topic": "note"}},
                {"id": "terminal", "type": "core.button", "frame": [12, 0, 4, 4],
                 "config": {"icon": "app", "label": "Terminal",
                            "action": {"kind": "open-app", "bundleId": "com.apple.Terminal"}}},
                {"id": "usage", "type": "core.usage", "frame": [0, 4, 12, 5], "config": {"topic": "usage.claude"}}]}]}
            """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let model = DashboardModel()
        model.apply(layout: layout, error: nil)
        let store = StateStore()
        try await store.publish(Topic("note")!, .string("Hello"))
        let now = Date().timeIntervalSince1970
        try await store.publish(
            Topic("usage.claude")!,
            .object([
                "title": .string("Usage"),
                "windows": .array([
                    .object([
                        "label": .string("Current"), "used": .number(34),
                        "resetsAt": .number(now + 8040), "period": .number(18_000),
                    ]),
                    .object([
                        "label": .string("Weekly"), "used": .number(52),
                        "resetsAt": .number(now + 388_800), "period": .number(604_800),
                    ]),
                ]),
            ]))
        let host = NSHostingView(
            rootView: GridView(model: model, registry: registry, actions: NoActions(), state: store)
                .environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: CGSize(width: 2560, height: 720))
        let window = NSWindow(
            contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        try await Task.sleep(for: .milliseconds(800))
        try model.switchPage(.next)
        let start = ContinuousClock.now
        for ms in [40, 90, 140] {
            try await Task.sleep(until: start + .milliseconds(ms))
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("slide-\(ms)ms.png"))
        }
    }

    // Draws the page pill alone, as dots and as a count, and writes one PNG file for each.
    @Test(.enabled(if: snapshotDirectory != nil)) func drawPageIndicator() throws {
        let directory = URL(fileURLWithPath: try #require(snapshotDirectory))
        let cases: [(String, PageIndicatorContent)] = [
            ("dots", PageIndicatorContent(marks: .dots(count: 3, current: 2), name: "Work")),
            ("count", PageIndicatorContent(marks: .count("3 / 12"), name: "Work")),
        ]
        for (label, content) in cases {
            let host = NSHostingView(
                rootView: PageIndicatorView(content: content, unit: 1)
                    .padding(20)
                    .background(Color.black)
                    .environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("page-indicator-\(label).png"))
        }
    }
}
