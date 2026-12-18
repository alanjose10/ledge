import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@Suite struct ProviderUsageTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // Checks that absent model and session limits stay unknown and that a past reset clears the forecast.
    @Test func missingLimits() throws {
        let weekly = JSONValue.object(["label": .string("Weekly"), "used": .number(2),
            "resetsAt": .number(now.timeIntervalSince1970 + 3600), "period": .number(604800)])
        let data = JSONValue.object(["providers": .object(["codex": .object(["windows": .array([weekly])])])])
        let report = try #require(UsageWidget.providers(data, now: now))
        #expect(report.count == 2)
        #expect(report[0].windows.isEmpty)
        #expect(report[1].windows.map(\.label) == ["Weekly"])
        #expect(UsageWidget.providers(data, now: now.addingTimeInterval(3600))?.last?.windows.isEmpty == true)
        #expect(UsageWidget.providers(.object(["windows": .array([weekly])]), now: now) == nil)
    }

    // Checks the pace mark and the spare allowance at reset for half a five-hour period.
    @Test func projection() {
        let window = UsageWidget.Window(label: "5-hour", used: 32, resetsAt: now.addingTimeInterval(9000), period: 18000)
        #expect(UsageWidget.elapsedFraction(window, now: now) == 0.5)
        #expect(UsageWidget.forecast(window, now: now) == "36% spare at reset")
    }

    // Checks that malformed data cannot supply a negative cost or an unlimited list of model names.
    @Test func badModels() throws {
        let model = JSONValue.object(["name": .string(String(repeating: "x", count: 500)),
                                      "tokens": .number(92000), "cost": .number(-3)])
        let data = JSONValue.object(["providers": .object(["claude": .object([
            "models": .array(Array(repeating: model, count: 100)), "windows": .array([.null])])])])
        let report = try #require(UsageWidget.providers(data, now: now)?.first)
        #expect(report.models.count == 3)
        #expect(report.models.first?.name.count == 24)
        #expect(report.models.first?.cost == nil)
    }
}
