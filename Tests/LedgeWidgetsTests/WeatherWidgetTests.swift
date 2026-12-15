import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@Suite struct WeatherWidgetTests {
    private let updated = Date(timeIntervalSince1970: 1_797_000_000)

    private func value(
        temperature: Double = 11.4, code: Double = 3, rain: Double? = 40, city: String = "London",
        hours: [JSONValue] = [], updatedAt: Double = 1_797_000_000
    ) -> JSONValue {
        var today: [String: JSONValue] = ["high": .number(13), "low": .number(7.2)]
        if let rain { today["rainChance"] = .number(rain) }
        return .object([
            "city": .string(city), "updatedAt": .number(updatedAt),
            "now": .object(["temperature": .number(temperature), "code": .number(code), "isDay": .bool(true)]),
            "today": .object(today), "hours": .array(hours),
        ])
    }

    private func hour(_ at: Double) -> JSONValue {
        .object(["at": .number(at), "temperature": .number(11), "code": .number(61), "isDay": .bool(true)])
    }

    private func report(_ content: WeatherWidget.Content) -> WeatherWidget.Report? {
        if case .report(let report) = content { return report }
        return nil
    }

    // Checks that the value of the spec gives a report with all fields.
    @Test func parsesSpecValue() throws {
        let hours = [hour(1_797_003_600)]
        let content = WeatherWidget.content(from: value(hours: hours), now: updated)
        let report = try #require(report(content))
        #expect(report.city == "London")
        #expect(report.updatedAt == updated)
        #expect(report.temperature == 11.4)
        #expect(report.code == 3)
        #expect(report.isDay)
        #expect(report.high == 13)
        #expect(report.low == 7.2)
        #expect(report.rainChance == 40)
        #expect(report.hours == [WeatherHour(at: Date(timeIntervalSince1970: 1_797_003_600), temperature: 11, code: 61, isDay: true)])
    }

    // Checks the stale limit at 1200 s and the no-data limit at 3 hours.
    @Test func ageRules() {
        #expect(!WeatherWidget.isStale(updatedAt: updated, now: updated.addingTimeInterval(1199)))
        #expect(WeatherWidget.isStale(updatedAt: updated, now: updated.addingTimeInterval(1201)))
        #expect(report(WeatherWidget.content(from: value(), now: updated.addingTimeInterval(1201))) != nil)
        #expect(WeatherWidget.content(from: value(), now: updated.addingTimeInterval(10_801)) == .noData)
    }

    // Checks the future limit: an update time 300 s ahead of now is fresh, and 301 s or more ahead gives no data.
    @Test func futureUpdateTime() throws {
        let ahead = try #require(report(WeatherWidget.content(from: value(updatedAt: 1_797_000_300), now: updated)))
        #expect(!WeatherWidget.isStale(updatedAt: ahead.updatedAt, now: updated))
        #expect(WeatherWidget.content(from: value(updatedAt: 1_797_000_301), now: updated) == .noData)
        #expect(WeatherWidget.content(from: value(updatedAt: 1_797_000_000 + 365 * 86_400), now: updated) == .noData)
    }

    // Checks the not-found problem, a missing value and a value of the wrong kind.
    @Test func notFoundAndNoValue() {
        let notFound = JSONValue.object(["city": .string("Atlantis"), "problem": .string("not-found")])
        #expect(WeatherWidget.content(from: notFound, now: updated) == .notFound)
        #expect(WeatherWidget.content(from: nil, now: updated) == .noData)
        #expect(WeatherWidget.content(from: .string("x"), now: updated) == .noData)
    }

    // Checks the bounds on a value that a script or a file could change.
    @Test func valueBounds() throws {
        #expect(WeatherWidget.content(from: value(temperature: 500), now: updated) == .noData)
        #expect(WeatherWidget.content(from: value(temperature: .nan), now: updated) == .noData)
        #expect(WeatherWidget.content(from: value(code: 120), now: updated) == .noData)
        let clamped = try #require(report(WeatherWidget.content(from: value(rain: 140), now: updated)))
        #expect(clamped.rainChance == 100)
        let long = try #require(
            report(WeatherWidget.content(from: value(city: String(repeating: "x", count: 200)), now: updated)))
        #expect(long.city.count == 64)
        let many = (0..<100).map { hour(1_797_003_600 + Double($0) * 3600) }
        let capped = try #require(report(WeatherWidget.content(from: value(hours: many), now: updated)))
        #expect(capped.hours.count == 48)
        // A bad hour is skipped.
        let bad = JSONValue.object(["at": .number(1_797_003_600), "temperature": .number(900), "code": .number(1)])
        let skipped = try #require(report(WeatherWidget.content(from: value(hours: [bad, hour(1_797_007_200)]), now: updated)))
        #expect(skipped.hours.count == 1)
    }

    // Checks the conversion and rounding to whole degrees.
    @Test func fahrenheit() {
        #expect(WeatherWidget.degrees(11.4, units: .celsius) == 11)
        #expect(WeatherWidget.degrees(11.4, units: .fahrenheit) == 53)
        #expect(WeatherWidget.degrees(-40, units: .celsius) == -40)
        #expect(WeatherWidget.degrees(-40, units: .fahrenheit) == -40)
    }

    // Checks that only the first 6 hours after now count.
    @Test func nextSixHours() {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let hours = (0..<10).map {
            WeatherHour(at: now.addingTimeInterval(Double($0 - 1) * 3600), temperature: Double($0), code: 0, isDay: true)
        }
        let next = WeatherWidget.nextHours(hours, now: now)
        #expect(next.count == 6)
        #expect(next.first?.temperature == 2)
        #expect(next.allSatisfy { $0.at > now })
    }

    // Checks the content level for each tile size.
    @Test func detailBySize() {
        #expect(WeatherWidget.detail(for: GridSize(columns: 2, rows: 2)) == .compact)
        #expect(WeatherWidget.detail(for: GridSize(columns: 3, rows: 2)) == .compact)
        #expect(WeatherWidget.detail(for: GridSize(columns: 3, rows: 6)) == .compact)
        #expect(WeatherWidget.detail(for: GridSize(columns: 4, rows: 2)) == .medium)
        #expect(WeatherWidget.detail(for: GridSize(columns: 8, rows: 3)) == .medium)
        #expect(WeatherWidget.detail(for: GridSize(columns: 4, rows: 4)) == .full)
        #expect(WeatherWidget.detail(for: GridSize(columns: 6, rows: 9)) == .full)
    }

    // Checks the "Updated HH:MM" text in a fixed time zone.
    @Test func updatedText() {
        let utc = TimeZone(identifier: "UTC")!
        let text = WeatherWidget.updatedText(updatedAt: Date(timeIntervalSince1970: 1_797_000_000), timeZone: utc)
        #expect(text == "Updated 14:40")
    }
}
