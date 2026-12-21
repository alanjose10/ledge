import Foundation
import Testing
import LedgeCore

@Suite struct AttentionTests {
    // The inbox changes units at one minute and one hour. A future request has zero age.
    @Test func elapsedText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for (age, text) in [(-5, "0s"), (0, "0s"), (59, "59s"), (60, "1m"), (3599, "59m"), (3600, "1h 0m"), (7325, "2h 2m")] {
            let row = Attention.Request(provider: "Claude", project: "Demo", title: "Allow?", kind: "needs-you",
                                        since: now.addingTimeInterval(-Double(age)))
            #expect(row.elapsedText(now: now) == text)
        }
    }

    // A date from an untrusted feed cannot overflow the seconds count.
    @Test func elapsedTextWithExtremeDates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let row = Attention.Request(provider: "Codex", project: "Demo", title: "Test", kind: "Active", since: now)
        #expect(row.elapsedText(now: Date(timeIntervalSince1970: 1e300)) == "876000h 0m")
        #expect(row.elapsedText(now: Date(timeIntervalSince1970: -1e300)) == "0s")
    }
}
