import Foundation
import LedgeCore
import SQLite3

public enum AttentionReader {
    private enum Failure: Error { case unavailable }

    public static func monitor(store: StateStore) async {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata")
        while !Task.isCancelled {
            do {
                var feed = Attention()
                do { feed = try read(directory) } catch { feed.unavailable.append("T3") }
                let hooks = await store.list(prefix: "claude.session.").prefix(128).compactMap {
                    try? $0.value.decode(ClaudeSession.self)
                }
                do { feed.addLocal(try await LocalSessions.scan(hooks: hooks)) }
                catch { feed.unavailable.append("Local") }
                let value = try feed.value()
                try Task.checkCancellation()
                try await store.publish(Attention.topic, value, ttl: 30)
            } catch {
                // A cancelled reader can end after the next one started, so it must not delete the new value.
                if Task.isCancelled { return }
                await store.delete(Attention.topic)
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    static func read(_ directory: URL) throws -> Attention {
        let file = try FileHandle(forReadingFrom: directory.appendingPathComponent("environment-id"))
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: 64),
            let environment = UUID(uuidString: String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        else { throw Failure.unavailable }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(directory.appendingPathComponent("statev2.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
        else { throw Failure.unavailable }
        sqlite3_busy_timeout(db, 200)
        func query(_ sql: String, _ row: ((Int32) -> String) -> Void) throws {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.unavailable }
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_DONE: return
                case SQLITE_ROW:
                    row { column in
                        guard let text = sqlite3_column_text(statement, column) else { return "" }
                        return String(cString: text)
                    }
                default: throw Failure.unavailable
                }
            }
        }
        var result = Attention()
        try query("""
            SELECT t.provider_instance_id, substr(p.title,1,48), r.kind, strftime('%s',r.created_at),
                   substr(coalesce(json_extract(i.payload_json,'$.questions[0].question'),
                                   json_extract(i.payload_json,'$.title')),1,120), t.thread_id
            FROM orchestration_v2_projection_runtime_requests r
            JOIN orchestration_v2_projection_threads t USING(thread_id)
            JOIN projection_projects p USING(project_id)
            LEFT JOIN orchestration_v2_projection_turn_items i ON i.node_id=r.node_id
            WHERE r.resolved_at IS NULL AND r.status NOT IN ('resolved','cancelled','canceled','expired','failed','dismissed')
              AND t.deleted_at IS NULL AND t.archived_at IS NULL AND t.provider_instance_id IN ('claudeAgent','codex')
              AND length(cast(t.thread_id as blob)) BETWEEN 1 AND 512
            ORDER BY CASE WHEN r.kind LIKE '%review%' THEN 2 WHEN r.kind='user_input' THEN 1 ELSE 0 END,
                     r.created_at, t.thread_id LIMIT 24
            """) { field in
            let kind = field(2)
            let fallback = kind == "user_input" ? "Answer a question" :
                kind.contains("approval") ? "Approval required" : kind.contains("review") ? "Review requested" : "Input required"
            result.rows.append(.init(provider: field(0) == "codex" ? "Codex" : "Claude", project: field(1),
                title: field(4).isEmpty ? fallback : field(4), kind: String(kind.prefix(40)),
                since: Date(timeIntervalSince1970: Double(field(3)) ?? 0), environment: environment, thread: field(5)))
        }
        try query("""
            SELECT t.provider_instance_id, substr(p.title,1,48), substr(t.title,1,120),
                   strftime('%s', t.updated_at), t.thread_id, max(CASE WHEN r.status='running' THEN 1 ELSE 0 END)
            FROM orchestration_v2_projection_threads t
            JOIN projection_projects p USING(project_id)
            LEFT JOIN orchestration_v2_projection_runs r ON r.thread_id=t.thread_id AND r.status='running'
            WHERE t.deleted_at IS NULL AND t.archived_at IS NULL AND t.provider_instance_id IN ('claudeAgent','codex')
              AND length(cast(t.thread_id as blob)) BETWEEN 1 AND 512
              AND (r.status='running' OR json_extract(t.payload_json,'$.settledAt') IS NULL)
            GROUP BY t.thread_id ORDER BY 6 DESC,t.updated_at DESC LIMIT 64
            """) { field in
            let item = Attention.Request(provider: field(0) == "codex" ? "Codex" : "Claude", project: field(1),
                title: field(2).isEmpty ? "Untitled thread" : field(2), kind: field(5) == "1" ? "Active" : "Open",
                since: Date(timeIntervalSince1970: Double(field(3)) ?? 0), environment: environment, thread: field(4))
            if !result.rows.contains(where: { $0.link == item.link }) { result.sessions.append(item) }
        }
        return result
    }
}
