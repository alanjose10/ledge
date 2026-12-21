import Foundation

public struct Attention: Codable, Sendable {
    public static let topic = Topic("core.attention")!
    public var rows: [Request] = []
    public var sessions: [Request] = []
    public var unavailable: [String] = []

    public mutating func addLocal(_ local: [Request]) {
        for item in local.prefix(64) {
            if item.kind == "needs-you" { rows.append(item) }
            else { sessions.append(item) }
        }
        rows.sort { $0.priority == $1.priority ? $0.since < $1.since : $0.priority < $1.priority }
        sessions.sort { $0.kind == "Active" && $1.kind != "Active" }
    }

    public func value() throws -> JSONValue {
        var copy = self
        while true {
            let data = try LedgeJSON.encoder().encode(copy)
            if data.count <= StateStore.maxValueBytes {
                return try LedgeJSON.decoder().decode(JSONValue.self, from: data)
            }
            if !copy.sessions.isEmpty { copy.sessions.removeLast(max(1, copy.sessions.count / 16)) }
            else if !copy.rows.isEmpty { copy.rows.removeLast() }
            else { throw CocoaError(.fileWriteOutOfSpace) }
        }
    }

    public init() {}

    public struct Request: Codable, Sendable {
        public let provider: String
        public let project: String
        public let title: String
        public let kind: String
        public let since: Date
        public var source = "T3"
        public var terminal: String?
        public var pane: String?
        var priority: Int { kind.contains("review") ? 2 : kind == "user_input" ? 1 : 0 }
        let environment: UUID?
        let thread: String

        public init(provider: String, project: String, title: String, kind: String, since: Date,
                    environment: UUID? = nil, thread: String = "") {
            self.provider = provider
            self.project = BoundedText.cut(project, max: 48)
            self.title = BoundedText.cut(title, max: 120)
            self.kind = kind
            self.since = since
            self.environment = environment
            self.thread = thread
        }

        public func elapsedText(now: Date) -> String {
            // A date from a local feed can exceed the range of Int.
            let interval = now.timeIntervalSince(since)
            let seconds = interval > 0 ? Int(min(interval, 100 * 365 * 86_400)) : 0
            if seconds < 60 { return "\(seconds)s" }
            if seconds < 3600 { return "\(seconds / 60)m" }
            return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
        }

        public var link: URL? {
            guard let environment, !thread.isEmpty, thread != ".", thread != "..", thread.utf8.count <= 512,
                let segment = thread.addingPercentEncoding(withAllowedCharacters:
                    .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else { return nil }
            return URL(string: "https://app.t3.codes/threads/\(environment.uuidString.lowercased())/\(segment)")
        }
    }
}
