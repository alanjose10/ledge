import Foundation
import Testing
import LedgeCore

@Suite struct WorldClockTests {
    private func config(_ json: String = "{}") throws -> WorldClockConfig {
        try JSONDecoder().decode(WorldClockConfig.self, from: Data(json.utf8))
    }

    // India reaches midnight while California and Chicago still have the previous date.
    @Test func defaultZonesAtNewYear() throws {
        let clock = try config()
        let midnight = try Date("2025-12-31T18:30:00Z", strategy: .iso8601)
        let rows = clock.rows(at: midnight)
        #expect(rows.map(\.label) == ["India", "California", "Chicago", "Hong Kong"])
        #expect(rows.map(\.time) == ["00:00", "10:30", "12:30", "02:30"])
        #expect(rows.map(\.date) == ["Thu 1 Jan", "Wed 31 Dec", "Wed 31 Dec", "Thu 1 Jan"])
        #expect(rows.map(\.offset) == ["UTC+05:30", "UTC-08:00", "UTC-06:00", "UTC+08:00"])
        let before = try #require(clock.rows(at: midnight.addingTimeInterval(-1)).first)
        #expect(before.time == "23:59")
        #expect(before.date == "Wed 31 Dec")
    }

    // Chicago skips an hour in March and repeats an hour in November before California does.
    @Test func daylightChanges() throws {
        let clock = try config()
        func times(_ stamp: String) throws -> [String] {
            clock.rows(at: try Date(stamp, strategy: .iso8601)).map(\.time)
        }
        #expect(try times("2026-03-08T07:59:00Z") == ["13:29", "23:59", "01:59", "15:59"])
        #expect(try times("2026-03-08T08:00:00Z") == ["13:30", "00:00", "03:00", "16:00"])
        #expect(try times("2026-03-08T10:00:00Z") == ["15:30", "03:00", "05:00", "18:00"])
        #expect(try times("2026-11-01T06:59:00Z") == ["12:29", "23:59", "01:59", "14:59"])
        #expect(try times("2026-11-01T07:00:00Z") == ["12:30", "00:00", "01:00", "15:00"])
        #expect(try times("2026-11-01T09:00:00Z") == ["14:30", "01:00", "03:00", "17:00"])
    }

    // A custom list replaces the defaults. A zone without a label uses the city name.
    @Test func customZones() throws {
        let clock = try config("""
        {"zones":[{"timeZone":"America/New_York"},{"label":"  Home  ","timeZone":"Asia/Kathmandu"},
                  {"timeZone":"America/St_Johns","label":"Newfoundland"}]}
        """)
        let rows = clock.rows(at: try Date("2026-07-04T12:00:00Z", strategy: .iso8601))
        #expect(rows.map(\.label) == ["New York", "Home", "Newfoundland"])
        #expect(rows.map(\.time) == ["08:00", "17:45", "09:30"])
        #expect(rows.map(\.offset) == ["UTC-04:00", "UTC+05:45", "UTC-02:30"])
    }

    // California starts the morning one hour earlier in UTC after the March clock change.
    @Test func localPeriods() throws {
        let clock = try config()
        let winter = clock.rows(at: try Date("2026-03-07T13:00:00Z", strategy: .iso8601))
        let summer = clock.rows(at: try Date("2026-03-08T13:00:00Z", strategy: .iso8601))
        #expect(winter.map(\.period) == [.evening, .night, .morning, .night])
        #expect(summer.map(\.period) == [.evening, .morning, .morning, .night])
    }

    // A custom zone with a half-hour offset changes each period at the local hour.
    @Test func periodBoundaries() throws {
        let clock = try config(#"{"zones":[{"timeZone":"Asia/Colombo"}]}"#)
        let boundaries: [(String, WorldClockConfig.Period, WorldClockConfig.Period)] = [
            ("2026-06-01T00:30:00Z", .night, .morning),
            ("2026-06-01T06:30:00Z", .morning, .afternoon),
            ("2026-06-01T12:30:00Z", .afternoon, .evening),
            ("2026-06-01T15:30:00Z", .evening, .night),
            ("2026-06-01T18:30:00Z", .night, .night),
        ]
        for (stamp, before, after) in boundaries {
            let instant = try Date(stamp, strategy: .iso8601)
            #expect(clock.rows(at: instant.addingTimeInterval(-1)).first?.period == before)
            #expect(clock.rows(at: instant).first?.period == after)
        }
    }

    // Each zone has a row, even if two labels use the same time zone.
    @Test func zoneAndLabelLimits() throws {
        let label = String(repeating: "日", count: 50)
        let zone = #"{"label":"\#(label)","timeZone":"Asia/Tokyo"}"#
        let six = Array(repeating: zone, count: 6).joined(separator: ",")
        let clock = try config(#"{"zones":[\#(six)]}"#)
        let rows = clock.rows(at: Date(timeIntervalSince1970: 0))
        #expect(rows.count == 6)
        #expect(rows.first?.label == String(repeating: "日", count: 40))
        #expect(throws: DecodingError.self) { try config(#"{"zones":[\#(six),\#(zone)]}"#) }
    }

    // Reject a bad list or zone before the tile can show an incorrect time.
    @Test(arguments: [
        #"{"zones":null}"#, #"{"zones":[]}"#, #"{"zones":"GMT"}"#, #"{"zones":[{}]}"#,
        #"{"zones":[{"timeZone":"Europe/London"},{"timeZone":"Mars/Olympus"}]}"#,
        #"{"zones":[{"timeZone":"UTC\u0000other"}]}"#, #"{"zones":[{"timeZone":42}]}"#,
        #"{"zones":[{"timeZone":"UTC","label":true}]}"#, #"{"zones":[{"timeZone":"UTC","label":"   "}]}"#,
        #"{"zones":[{"timeZone":"\#(String(repeating: "x", count: 1000))"}]}"#,
    ]) func invalidConfig(_ json: String) {
        #expect(throws: DecodingError.self) { try config(json) }
    }
}
