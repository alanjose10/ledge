import Foundation
import Testing
@testable import LedgeCore

// Check that the socket and state file cannot expose GitHub titles.
@Test func privateGitHubInbox() {
    #expect(StateStore.isPrivate(Topic("core.github")!))
}

private let sample = """
{"data":{"review":{"issueCount":1,"nodes":[
{"number":18,"title":"Fix the clock","repository":{"nameWithOwner":"example/clock"},"createdAt":"2026-12-18T14:00:00Z"}]},
"approved":{"issueCount":1,"nodes":[
{"number":9,"title":"New icon","repository":{"nameWithOwner":"example/icons"},"createdAt":"2026-12-17T12:00:00Z",
"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}}]}}}
"""

// Check the two queues, safe navigation and the difference between approval and CI.
@Test func gitHubQueues() throws {
    let feed = try GitHubInbox.parse(sample)
    #expect(feed.review.rows.first?.url?.absoluteString == "https://github.com/example/clock/pull/18")
    #expect(feed.approved.rows.first?.checks == .pass)
    #expect(feed.review.rows.first?.checks == .noneReported)
    let failed = try GitHubInbox.parse(sample.replacingOccurrences(of: "SUCCESS", with: "FAILURE"))
    #expect(failed.approved.rows.first?.checks == .failed)
    let pending = try GitHubInbox.parse(sample.replacingOccurrences(of: "SUCCESS", with: "PENDING"))
    #expect(pending.approved.rows.first?.checks == .pending)
}

// Check that malformed API responses cannot create an unsafe link or a false empty inbox.
@Test func gitHubInvalidResponses() {
    for invalid in ["{}", sample.replacingOccurrences(of: "example/clock", with: "../evil"),
                    sample.replacingOccurrences(of: "example/clock", with: "bad?query/clock"),
                    sample.replacingOccurrences(of: "2026-12-18", with: "bad"),
                    sample.replacingOccurrences(of: "{\"data\"", with: "{\"errors\":[{}],\"data\""),
                    String(repeating: " ", count: 524289) + sample] {
        #expect(throws: (any Error).self) { try GitHubInbox.parse(invalid) }
    }
}

// Check the display and byte limits on remote titles.
@Test func gitHubTitleLimit() throws {
    let feed = try GitHubInbox.parse(sample.replacingOccurrences(of: "New icon", with: String(repeating: "🌐", count: 400)))
    #expect(feed.approved.rows.first?.title.count == 120)
}

// Check compact creation ages across minute, hour and day boundaries.
@Test func gitHubAge() throws {
    let row = try #require(GitHubInbox.parse(sample).review.rows.first)
    for (seconds, text) in [(-1, "now"), (59, "now"), (60, "1m"), (3600, "1h"), (172800, "2d")] {
        #expect(row.age(now: row.createdAt.addingTimeInterval(Double(seconds))) == text)
    }
}
