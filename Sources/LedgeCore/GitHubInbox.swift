import Foundation

public struct GitHubInbox: Codable, Sendable {
    public static let topic = Topic("core.github")!
    public let review: Queue
    public let approved: Queue

    public enum Checks: String, Codable, Sendable {
        case pass = "Checks pass"
        case pending = "Checks pending"
        case failed = "Checks failed"
        case noneReported = "No checks"
    }

    public struct Row: Codable, Sendable {
        public let repository: String
        public let number: Int
        public let title: String
        public let createdAt: Date
        public let checks: Checks

        public func age(now: Date) -> String {
            let elapsed = now.timeIntervalSince(createdAt)
            guard elapsed.isFinite, elapsed >= 60 else { return "now" }
            let seconds = Int(min(elapsed, 31536000000))
            if seconds < 3600 { return "\(seconds / 60)m" }
            if seconds < 86400 { return "\(seconds / 3600)h" }
            return "\(seconds / 86400)d"
        }

        public var url: URL? {
            let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
            guard number > 0, parts.count == 2, parts.allSatisfy({ part in
                (1...100).contains(part.utf8.count) && part != "." && part != ".." &&
                    part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }
            }) else { return nil }
            return URL(string: "https://github.com/\(repository)/pull/\(number)")
        }
    }

    public struct Queue: Codable, Sendable {
        public let rows: [Row]
        public let total: Int
    }

    private enum Failure: Error { case invalid }

    public static func parse(_ input: String) throws -> GitHubInbox {
        guard input.utf8.count <= 524288 else { throw Failure.invalid }
        let data = Data(input.utf8)
        guard JSONDepth.maximum(in: data) <= JSONDepth.limit else { throw Failure.invalid }
        let root = try LedgeJSON.decoder().decode(JSONValue.self, from: data)
        guard root["errors"] == nil, let payload = root["data"] else { throw Failure.invalid }
        let dates = ISO8601DateFormatter()
        func queue(_ name: String) throws -> Queue {
            guard case .number(let count)? = payload[name]?["issueCount"], let total = Int(exactly: count),
                case .array(let nodes)? = payload[name]?["nodes"], nodes.count <= 50, total >= nodes.count,
                total == 0 || !nodes.isEmpty else { throw Failure.invalid }
            let rows = try nodes.map { node -> Row in
                guard case .string(let repo)? = node["repository"]?["nameWithOwner"],
                    case .number(let n)? = node["number"], let number = Int(exactly: n),
                    case .string(let title)? = node["title"],
                    case .string(let stamp)? = node["createdAt"], stamp.utf8.count <= 40,
                    let date = dates.date(from: stamp) else { throw Failure.invalid }
                var checks = Checks.noneReported
                if case .array(let commits)? = node["commits"]?["nodes"],
                    case .string(let state)? = commits.first?["commit"]?["statusCheckRollup"]?["state"] {
                    switch state {
                    case "SUCCESS": checks = .pass
                    case "ERROR", "FAILURE": checks = .failed
                    default: checks = .pending
                    }
                }
                let row = Row(repository: repo, number: number, title: BoundedText.cut(title, max: 120),
                              createdAt: date, checks: checks)
                guard row.url != nil else { throw Failure.invalid }
                return row
            }
            return Queue(rows: rows, total: total)
        }
        return try GitHubInbox(review: queue("review"), approved: queue("approved"))
    }
}
