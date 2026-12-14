import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

private func config(_ json: String) throws -> ClockWidget.Config {
    try JSONDecoder().decode(ClockWidget.Config.self, from: Data(json.utf8))
}

@Suite struct ClockWidgetTests {
    let date = Date(timeIntervalSince1970: 1_797_000_000)     // Fri 2026-12-11 14:40:00 UTC
    let utc = TimeZone(identifier: "UTC")!
    let enUS = Locale(identifier: "en_US")

    // Checks that a 2-row clock has no date and the small time, and that 3 or more rows give both large.
    @Test func lookBySize() throws {
        let c = try config("{}")
        let low = GridSize(columns: 8, rows: 2), tall = GridSize(columns: 4, rows: 3)
        #expect(!ClockWidget.showsDate(config: c, size: low))
        #expect(ClockWidget.showsDate(config: c, size: tall))
        #expect(!ClockWidget.showsDate(config: try config(#"{"showDate":false}"#), size: tall))
        #expect(ClockWidget.timeSize(for: low) == 84)
        #expect(ClockWidget.timeSize(for: tall) == 132)
    }

    // An empty config gets the documented defaults.
    @Test func defaults() throws {
        let c = try config("{}")
        #expect(c.showSeconds == false)
        #expect(c.showDate == true)
        #expect(c.hour24 == nil)
        #expect(c.timeZone == nil)
    }

    // hour24 true forces the 24-hour cycle, with and without seconds.
    @Test func time24h() throws {
        let c = try config(#"{"hour24":true}"#)
        #expect(ClockWidget.timeText(date, config: c, locale: enUS, systemZone: utc) == "14:40")
        let s = try config(#"{"hour24":true,"showSeconds":true}"#)
        #expect(ClockWidget.timeText(date, config: s, locale: enUS, systemZone: utc) == "14:40:00")
    }

    // hour24 false forces the 12-hour cycle with a day period.
    @Test func time12h() throws {
        let c = try config(#"{"hour24":false}"#)
        let text = ClockWidget.timeText(date, config: c, locale: enUS, systemZone: utc)
        #expect(text.contains("2:40"))
        #expect(text.contains("PM"))
    }

    // A nil hour24 lets the locale decide.
    @Test func localeDecidesWhenHour24IsNil() throws {
        let c = try config("{}")
        let us = ClockWidget.timeText(date, config: c, locale: enUS, systemZone: utc)
        let de = ClockWidget.timeText(date, config: c, locale: Locale(identifier: "de_DE"), systemZone: utc)
        #expect(us.contains("PM"))
        #expect(de == "14:40")
    }

    // A configured zone beats the system zone.
    @Test func timeZoneOverride() throws {
        let c = try config(#"{"hour24":true,"timeZone":"Asia/Tokyo"}"#)
        #expect(ClockWidget.timeText(date, config: c, locale: enUS, systemZone: utc) == "23:40")
    }

    // The date text names the weekday and the day of the month.
    @Test func dateTextHasWeekdayAndDay() throws {
        let text = ClockWidget.dateText(date, config: try config("{}"), locale: enUS, systemZone: utc)
        #expect(text.contains("Fri"))
        #expect(text.contains("11"))
    }

    // A zone name that is not in the IANA database fails the decode.
    @Test func unknownTimeZoneIsConfigError() {
        #expect(throws: DecodingError.self) { try config(#"{"timeZone":"Mars/Base"}"#) }
    }

    // The style key is accepted and ignored.
    @Test func styleKeyIsIgnored() throws {
        _ = try config(#"{"style":"digital"}"#)
    }
}
