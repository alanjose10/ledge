import Foundation
import LedgeCore

public enum GitHubService {
    static let query = """
    query {
      review: search(type: ISSUE, first: 50, query: "is:pr is:open draft:false review-requested:@me sort:created-asc") {
        issueCount
        nodes { ... on PullRequest { title number createdAt repository { nameWithOwner } } }
      }
      approved: search(type: ISSUE, first: 50, query: "is:pr is:open draft:false author:@me review:approved sort:updated-desc") {
        issueCount
        nodes { ... on PullRequest {
          title number createdAt repository { nameWithOwner }
          commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
        } }
      }
    }
    """

    static func fetch() async throws -> GitHubInbox {
        let paths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        guard let gh = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw CannotStart()
        }
        let output = try await BoundedProcess.output(gh, ["api", "graphql", "--hostname", "github.com",
            "-f", "query=" + query], timeout: 15)
        return try GitHubInbox.parse(output)
    }

    public static func monitor(store: StateStore) async {
        while !Task.isCancelled {
            do {
                let inbox = try await fetch()
                let value = try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(inbox))
                try Task.checkCancellation()
                try await store.publish(GitHubInbox.topic, value, ttl: 180)
            } catch {
                if Task.isCancelled { return }
                await store.delete(GitHubInbox.topic)
            }
            try? await Task.sleep(for: .seconds(120))
        }
    }
}
