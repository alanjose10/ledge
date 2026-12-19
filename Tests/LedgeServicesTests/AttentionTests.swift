import Foundation
import LedgeCore
import SQLite3
import Testing
@testable import LedgeServices

// Check that the socket and the state file cannot expose private requests.
@Test func attentionPrivacy() {
    #expect(StateStore.isPrivate(Topic("core.attention")!))
}

// Check both providers, priority, resolved requests, and a thread ID with reserved URL characters.
@Test func attentionRequests() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try UUID().uuidString.write(to: dir.appendingPathComponent("environment-id"), atomically: true, encoding: .utf8)
    var db: OpaquePointer?
    try #require(sqlite3_open(dir.appendingPathComponent("statev2.sqlite").path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    let sql = """
    CREATE TABLE projection_projects(project_id,title);
    INSERT INTO projection_projects VALUES(1,'Demo');
    CREATE TABLE orchestration_v2_projection_threads(thread_id,project_id,provider_instance_id,archived_at,deleted_at,title,updated_at,payload_json);
    INSERT INTO orchestration_v2_projection_threads VALUES('a/b?',1,'codex',NULL,NULL,'Web','2026-01-02','{}'),('b',1,'claudeAgent',NULL,NULL,'Test','2026-01-01','{}'),('c',1,'codex',NULL,NULL,'Other','2026-01-03','{}');
    CREATE TABLE orchestration_v2_projection_runtime_requests(thread_id,node_id,kind,status,created_at,resolved_at);
    INSERT INTO orchestration_v2_projection_runtime_requests VALUES
    ('a/b?',1,'user_input','pending','2026-01-01T10:00:00Z',NULL),
    ('b',2,'approval','pending','2026-01-01T11:00:00Z',NULL),
    ('b',3,'approval','resolved','2026-01-01T09:00:00Z','2026-01-01T09:01:00Z');
    CREATE TABLE orchestration_v2_projection_turn_items(node_id,payload_json);
    INSERT INTO orchestration_v2_projection_turn_items VALUES(1,'{"questions":[{"question":"Which branch?"}]}');
    CREATE TABLE orchestration_v2_projection_runs(thread_id,status);
    INSERT INTO orchestration_v2_projection_runs VALUES('b','running');
    """
    try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    let feed = try AttentionReader.read(dir)
    #expect(feed.rows.map(\.provider) == ["Claude", "Codex"])
    #expect(feed.rows.last?.title == "Which branch?")
    #expect(feed.rows.last?.link?.absoluteString.hasSuffix("/a%2Fb%3F") == true)
    #expect(feed.sessions.map(\.title) == ["Other"])
    #expect(feed.rows.first?.source == "T3")
}

// Check terminal, desktop and tmux sessions, stale metadata, hook priority and a headless helper.
@Test func localSessions() throws {
    let now = Date(timeIntervalSince1970: 1800000000)
    let processes = """
    2 1 ?? 01:10 /Applications/Ghostty.app/Contents/MacOS/ghostty
    3 2 ttys000 01:00 tmux
    5 1 ttys001 00:59 claude
    6 2 ttys002 00:20 codex
    7 1 ?? 00:10 /Claude.app/Contents/MacOS/claude
    8 1 ?? 00:09 codex
    9 1 ttys003 00:05 codex
    """
    let metadata = [5,7,10].map { pid in
        LocalSessions.Record(pid: pid, sessionId: "s\(pid)", cwd: "/repo/demo", name: "Test",
            status: "idle", statusUpdatedAt: nil, entrypoint: pid == 7 ? "claude-desktop" : "cli")
    }
    let hook = ClaudeSession(sessionId: "s5", project: "demo", state: .needsYou, since: now, at: now, message: "Allow?")
    let rows = LocalSessions.rows(processes: processes, panes: "/dev/ttys001\t%5\tdev\t/repo/demo\n/dev/ttys003\t%7\tweb\t/repo/ui",
        clients: "3", records: metadata, hooks: [hook], now: now)
    #expect(rows.count == 4)
    #expect(Set(rows.map(\.source)) == ["tmux · dev", "tmux · web", "Desktop", "Terminal"])
    let row = try #require(rows.first { $0.pane == "%5" })
    #expect(row.title == "Allow?")
    #expect(row.link == nil)
    #expect(row.terminal == "com.mitchellh.ghostty")
    #expect(rows.first { $0.pane == "%7" }?.project == "ui")
    var feed = Attention()
    feed.addLocal(rows)
    #expect(feed.rows.count == 1)
    #expect(feed.sessions.count == 3)
}

// Check that an invalid pane cannot select a client and a second client prevents an ambiguous switch.
@Test func sessionPaneTargets() async {
    #expect(await LocalSessions.selectPane("-t other") == false)
    let rows = LocalSessions.rows(processes: "1 0 ttys001 01:01 codex", panes: "/dev/ttys001\t%8\tdev\t/ui",
        clients: "2\n3", records: [], hooks: [], now: Date(timeIntervalSince1970: 100))
    #expect(rows.first?.terminal == nil)
    #expect(rows.first?.since == Date(timeIntervalSince1970: 39))
}

// Check that an oversized feed retains the first request and fits in the private store.
@Test func sessionFeedLimit() async throws {
    var feed = Attention()
    let now = Date(timeIntervalSince1970: 100)
    let item = Attention.Request(provider: "Claude", project: "Web", title: String(repeating: "🌐", count: 200),
        kind: "approval", since: now, environment: UUID(), thread: String(repeating: "a", count: 512))
    feed.rows = [item]
    feed.sessions = Array(repeating: item, count: 240)
    let store = StateStore(now: { now })
    try await store.publish(Attention.topic, feed.value())
    let entry = try #require(await store.get(Attention.topic))
    let result = try entry.value.decode(Attention.self)
    #expect(result.rows.first?.title.count == 120)
    #expect(result.sessions.count < feed.sessions.count)
    #expect(await store.list(prefix: nil, includePrivate: false).isEmpty)
}

// Check that a Codex approval follows its own pane and expires before a PID can serve another session.
@Test func codexApproval() {
    let now = Date(timeIntervalSince1970: 10000)
    let rows = LocalSessions.rows(processes: """
        1 0 ttys001 02:00 codex
        2 0 ttys002 00:05 codex
        3 0 ttys003 02:00 claude
        4 0 ttys004 02:00:00 codex
        """, panes: "/dev/ttys001\t%7\tweb\t/repo/ui", clients: "", records: [], hooks: [], now: now,
        approvals: [1: .init(category: "shell", at: 9990), 2: .init(category: "edit", at: 9990),
                    3: .init(category: "shell", at: 9990), 4: .init(category: "edit", at: 5000)])
    var feed = Attention()
    feed.addLocal(rows)
    #expect(feed.rows.map(\.pane) == ["%7"])
    #expect(feed.rows.first?.title == "Approve a command?")
    #expect(feed.rows.first?.since == now.addingTimeInterval(-10))
    #expect(feed.sessions.count == 3)
}
