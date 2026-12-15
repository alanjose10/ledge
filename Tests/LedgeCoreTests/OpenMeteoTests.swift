import Foundation
import Testing
@testable import LedgeCore

@Suite struct OpenMeteoTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/open-meteo"), "\(name)")
        return try Data(contentsOf: url)
    }

    private func names(_ url: URL) -> [String] {
        (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map(\.name)
    }

    private func value(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    private let firstHour = Date(timeIntervalSince1970: 1_796_947_200)

    @Test func urlsCarryOnlyNameOrPosition() throws {
        let geo = OpenMeteo.geocodingURL(city: "São Paulo")
        #expect(geo.host == "geocoding-api.open-meteo.com")
        #expect(geo.path == "/v1/search")
        #expect(Set(names(geo)) == ["name", "count", "language", "format"])
        #expect(names(geo).count == 4)
        #expect(value(geo, "name") == "São Paulo")
        #expect(value(geo, "count") == "10")

        let forecast = OpenMeteo.forecastURL(latitude: 51.51, longitude: -0.13)
        #expect(forecast.host == "api.open-meteo.com")
        #expect(forecast.path == "/v1/forecast")
        #expect(names(forecast).count == 8)
        #expect(Set(names(forecast)) == ["latitude", "longitude", "current", "hourly", "daily", "timezone", "forecast_days", "timeformat"])
        #expect(value(forecast, "latitude") == "51.5100")
        #expect(value(forecast, "longitude") == "-0.1300")
        #expect(value(forecast, "current") == "temperature_2m,weather_code,is_day")
        #expect(value(forecast, "hourly") == "temperature_2m,weather_code,is_day,precipitation_probability")
        #expect(value(forecast, "daily") == "temperature_2m_max,temperature_2m_min")
        #expect(value(forecast, "timezone") == "auto")
        #expect(value(forecast, "forecast_days") == "2")
        #expect(value(forecast, "timeformat") == "unixtime")
    }

    // Checks that each coordinate has 4 fixed decimals and a point, with no exponent and no "-0.0000".
    @Test func coordinatesHaveFourFixedDecimals() {
        let cases: [(latitude: Double, longitude: Double, text: (String, String))] = [
            (1e-05, -1e-05, ("0.0000", "0.0000")),
            (-0.00004, 0.00004, ("0.0000", "0.0000")),
            (51.5074, -0.1278, ("51.5074", "-0.1278")),
            (90, 180, ("90.0000", "180.0000")),
            (-90, -180, ("-90.0000", "-180.0000")),
        ]
        for item in cases {
            let url = OpenMeteo.forecastURL(latitude: item.latitude, longitude: item.longitude)
            #expect(value(url, "latitude") == item.text.0, "\(item.latitude)")
            #expect(value(url, "longitude") == item.text.1, "\(item.longitude)")
        }
    }

    // Checks that the city name goes percent-encoded, with `+` as `%2B` so that the server cannot read it as a space.
    @Test func geocodingNameIsPercentEncoded() throws {
        let zurich = try #require(OpenMeteo.geocodingURL(city: "Zürich").query(percentEncoded: true))
        #expect(zurich.hasPrefix("name=Z%C3%BCrich&"))
        let plus = OpenMeteo.geocodingURL(city: "A+B & C")
        #expect(try #require(plus.query(percentEncoded: true)).hasPrefix("name=A%2BB%20%26%20C&"))
        #expect(value(plus, "name") == "A+B & C")
    }

    @Test func parsesGeocoding() throws {
        let london = try #require(OpenMeteo.parseGeocoding(try fixture("geocoding-london")))
        #expect(london.count >= 2)
        #expect(london.first?.countryCode == "GB")
        #expect(london.first?.country == "United Kingdom")
        #expect(try #require(OpenMeteo.parseGeocoding(try fixture("geocoding-none"))).isEmpty)
        #expect(OpenMeteo.parseGeocoding(Data("x".utf8)) == nil)
    }

    // Checks that a result out of range goes, the bounds ±90 and ±180 stay, and a later valid match is the pick.
    @Test func geocodingDropsOutOfRangePositions() throws {
        let reply = #"{"results":["#
            + #"{"latitude":90.0001,"longitude":-0.12,"country_code":"GB"},"#
            + #"{"latitude":1e300,"longitude":-0.12,"country_code":"GB"},"#
            + #"{"latitude":51.5,"longitude":-180.0001,"country_code":"GB"},"#
            + #"{"latitude":51.5,"longitude":1e300,"country_code":"GB"},"#
            + #"{"latitude":51.5,"longitude":-0.12,"country_code":"GB"},"#
            + #"{"latitude":90,"longitude":180},{"latitude":-90,"longitude":-180}]}"#
        let results = try #require(OpenMeteo.parseGeocoding(Data(reply.utf8)))
        #expect(results.map(\.latitude) == [51.5, 90, -90])
        #expect(results.map(\.longitude) == [-0.12, 180, -180])
        #expect(OpenMeteo.pick(results, country: "GB") == GeoResult(latitude: 51.5, longitude: -0.12, countryCode: "GB"))
        #expect(!OpenMeteo.isValidPosition(latitude: .nan, longitude: 0))
        #expect(!OpenMeteo.isValidPosition(latitude: 0, longitude: .infinity))
    }

    @Test func pickRule() throws {
        let london = try #require(OpenMeteo.parseGeocoding(try fixture("geocoding-london")))
        #expect(OpenMeteo.pick(london, country: nil) == london.first)
        let canada = try #require(london.first { $0.countryCode == "CA" })
        #expect(OpenMeteo.pick(london, country: "CA") == canada)
        #expect(OpenMeteo.pick(london, country: "canada") == canada)
        #expect(OpenMeteo.pick(london, country: "ZZ") == nil)
        #expect(OpenMeteo.pick([], country: nil) == nil)
    }

    @Test func parsesForecast() throws {
        let data = try fixture("forecast")
        let early = try #require(OpenMeteo.parseForecast(data, now: firstHour.addingTimeInterval(-90 * 60)))
        #expect(early.temperature == 5.7)
        #expect(early.code == 0)
        #expect(early.isDay == false)
        #expect(early.high == 10.2)
        #expect(early.low == 2.4)
        #expect(early.rainChance == nil)
        #expect(early.hours.count == 24)
        #expect(early.hours.first?.at == firstHour)
        #expect(!early.hours.contains { $0.at == firstHour.addingTimeInterval(7200) })

        let late = try #require(OpenMeteo.parseForecast(data, now: firstHour.addingTimeInterval(90 * 60)))
        #expect(late.hours.first?.at == firstHour.addingTimeInterval(3 * 3600))
        #expect(late.hours.allSatisfy { $0.at > firstHour.addingTimeInterval(90 * 60) })
    }

    // Fixture hours: 03 is 88 (past), 05 is 60, 09 is 35, 12 is null, 15 is 55, and the next day is 99.
    @Test func rainChanceCoversTheRestOfToday() throws {
        let data = try fixture("forecast")
        func rain(_ now: Date) throws -> Int? { try #require(OpenMeteo.parseForecast(data, now: now)).rainChance }
        // The current hour counts, an earlier higher hour and the next day do not.
        #expect(try rain(firstHour.addingTimeInterval(5.5 * 3600)) == 60)
        // At the full hour the 05:00 hour is over, so the 15:00 hour is the largest.
        #expect(try rain(firstHour.addingTimeInterval(6 * 3600)) == 55)
        // After 15:00 only hours at the base value remain.
        #expect(try rain(firstHour.addingTimeInterval(16 * 3600)) == 10)
        // At 23:30 the last hour of today is 10, not the 99 after midnight.
        #expect(try rain(firstHour.addingTimeInterval(23.5 * 3600)) == 10)
    }

    @Test func rainChanceSkipsNullAndEmptyRanges() throws {
        func rain(_ probabilities: String, now: Date) throws -> Int? {
            let reply = #"""
            {"timezone":"UTC","current":{"temperature_2m":1,"weather_code":3,"is_day":1},
             "hourly":{"time":[1796950800,1796954400,1796958000],"precipitation_probability":\#(probabilities)}}
            """#
            return try #require(OpenMeteo.parseForecast(Data(reply.utf8), now: now)).rainChance
        }
        let now = firstHour.addingTimeInterval(3600)
        // A null hour is skipped.
        #expect(try rain("[null,30,null]", now: now) == 30)
        // Only null hours give no value.
        #expect(try rain("[null,null,null]", now: now) == nil)
        // A value out of range is absent, not a trap.
        #expect(try rain("[1e30,null,null]", now: now) == nil)
        // No hours left in the day gives no value.
        #expect(try rain("[50,50,50]", now: firstHour.addingTimeInterval(24 * 3600 + 60)) == nil)
    }

    @Test func rainChanceUsesTheLocalMidnightOnClockChangeDays() throws {
        func rain(zone: String, dayStart: Int, hours: Int, values: [Int], now: Int) throws -> Int? {
            let times = (0..<hours).map { "\(dayStart + $0 * 3600)" }.joined(separator: ",")
            let reply = #"""
            {"timezone":"\#(zone)","current":{"temperature_2m":1,"weather_code":3,"is_day":1},
             "hourly":{"time":[\#(times)],"precipitation_probability":\#(values)}}
            """#
            return try #require(OpenMeteo.parseForecast(
                Data(reply.utf8), now: Date(timeIntervalSince1970: TimeInterval(now)))).rainChance
        }
        // Spring forward in London: the day has 23 hours, so the 23:00 UTC hour (00:00 BST) is tomorrow.
        var spring = [Int](repeating: 5, count: 25)
        spring[23] = 99
        #expect(try rain(zone: "Europe/London", dayStart: 1_806_192_000, hours: 25, values: spring, now: 1_806_192_000 + 600) == 5)
        // Fall back in London: the day has 25 hours, so the 24th hour after the start is still today.
        var fall = [Int](repeating: 5, count: 26)
        fall[24] = 77
        fall[25] = 99
        #expect(try rain(zone: "Europe/London", dayStart: 1_824_940_800 - 3600, hours: 26, values: fall, now: 1_824_940_800 - 3600 + 600) == 77)
    }

    @Test func forecastAbsentFields() throws {
        let now = firstHour
        #expect(OpenMeteo.parseForecast(Data(#"{"hourly":{}}"#.utf8), now: now) == nil)
        #expect(OpenMeteo.parseForecast(Data(#"{"current":{"temperature_2m":1,"is_day":1}}"#.utf8), now: now) == nil)
        #expect(OpenMeteo.parseForecast(Data("x".utf8), now: now) == nil)
        let bare = try #require(OpenMeteo.parseForecast(Data(#"{"current":{"temperature_2m":1.5,"weather_code":3,"is_day":1}}"#.utf8), now: now))
        #expect(bare.high == nil && bare.low == nil && bare.rainChance == nil)
        #expect(bare.hours.isEmpty)
        #expect(bare.isDay)
    }

    @Test func outOfRangeNumbersAreAbsent() throws {
        let badCode = Data(#"{"current":{"temperature_2m":1,"weather_code":1e30,"is_day":1}}"#.utf8)
        #expect(OpenMeteo.parseForecast(badCode, now: firstHour) == nil)
        let reply = #"""
        {"current":{"temperature_2m":1,"weather_code":3,"is_day":1},
         "daily":{"temperature_2m_max":[1]},
         "hourly":{"time":[1796950800,1796954400],"temperature_2m":[1,2],"weather_code":[1e30,5],"is_day":[1,1],"precipitation_probability":[1e30,null]}}
        """#
        let forecast = try #require(OpenMeteo.parseForecast(Data(reply.utf8), now: firstHour))
        #expect(forecast.rainChance == nil)
        #expect(forecast.hours.map(\.code) == [5])
    }

    @Test func valueShape() throws {
        let forecast = Forecast(
            temperature: 11.4, code: 3, isDay: true, high: 13, low: nil, rainChance: nil,
            hours: [WeatherHour(at: Date(timeIntervalSince1970: 1_797_003_600), temperature: 11, code: 61, isDay: true)])
        let value = OpenMeteo.value(
            city: "London", latitude: 51.51, longitude: -0.13, forecast: forecast,
            updatedAt: Date(timeIntervalSince1970: 1_797_000_000))
        guard case .object(let object) = value else { Issue.record("not an object"); return }
        #expect(Set(object.keys) == ["city", "latitude", "longitude", "updatedAt", "now", "today", "hours"])
        #expect(object["city"] == .string("London"))
        #expect(object["updatedAt"] == .number(1_797_000_000))
        #expect(object["now"] == .object(["temperature": .number(11.4), "code": .number(3), "isDay": .bool(true)]))
        #expect(object["today"] == .object(["high": .number(13)]))
        #expect(object["hours"] == .array([.object([
            "at": .number(1_797_003_600), "temperature": .number(11), "code": .number(61), "isDay": .bool(true)])]))

        #expect(OpenMeteo.notFoundValue(city: "Atlantis") == .object(["city": .string("Atlantis"), "problem": .string("not-found")]))
    }
}
