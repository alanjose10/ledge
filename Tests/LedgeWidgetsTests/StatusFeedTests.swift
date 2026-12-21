import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor @Suite struct StatusFeedTests {
    // The example must supply Status List and preserve its original topics for scripts.
    @Test(arguments: [false, true]) func macStatus(reviews: Bool) async throws {
        // Use fixed inputs so the test needs no battery, disk access or GitHub account.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.environment = ["PATH": "/usr/bin:/bin", "LEDGE_DRY_RUN": "1", "LEDGE_GITHUB": reviews ? "1" : "0"]
        process.arguments = ["-c", """
            pmset() { echo "Battery Power 29%"; }
            df() { echo "File system"; echo "disk 100 90 10 90%"; }
            gh() { echo 3; }
            source "$1"
            """, "status-feed", root.appendingPathComponent("examples/status-feed.sh").path]
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try #require(await waitUntil { !process.isRunning })
        try #require(process.terminationStatus == 0)

        // Each dry run must produce one valid JSON value per topic.
        let data = try #require(try output.fileHandleForReading.read(upToCount: 4096))
        var topics: [String: JSONValue] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2)
            try #require(fields.count == 3 && fields[0] == "publish")
            let topic = String(fields[1])
            #expect(topics[topic] == nil)
            topics[topic] = try JSONDecoder().decode(JSONValue.self, from: Data(fields[2].utf8))
        }
        #expect(topics["mac.power"]?["text"] == .string("29% on battery"))
        #expect(topics["mac.disk"]?["value"] == .number(0.9))
        #expect((topics["github.reviews"] != nil) == reviews)

        // The list shows the battery and disk thresholds. Only an explicit request adds reviews.
        var rows = [
            StatusListWidget.Item(label: "Power", state: .warn, detail: "29% on battery"),
            StatusListWidget.Item(label: "Disk", state: .error, detail: "90% used"),
        ]
        if reviews { rows.append(.init(label: "Reviews", state: .warn, detail: "3 to review")) }
        #expect(StatusListWidget.items(from: topics["mac.status"]) == rows)
    }
}
