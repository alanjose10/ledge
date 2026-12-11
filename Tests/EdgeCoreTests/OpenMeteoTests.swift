import Foundation
import Testing
@testable import EdgeCore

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
        #expect(value(forecast, "latitude") == "51.51")
        #expect(value(forecast, "longitude") == "-0.13")
        #expect(value(forecast, "current") == "temperature_2m,weather_code,is_day")
        #expect(value(forecast, "hourly") == "temperature_2m,weather_code,is_day")
        #expect(value(forecast, "daily") == "temperature_2m_max,temperature_2m_min,precipitation_probability_max")
        #expect(value(forecast, "timezone") == "auto")
        #expect(value(forecast, "forecast_days") == "2")
        #expect(value(forecast, "timeformat") == "unixtime")
    }

    @Test func parsesGeocoding() throws {
        let london = try #require(OpenMeteo.parseGeocoding(try fixture("geocoding-london")))
        #expect(london.count >= 2)
        #expect(london.first?.countryCode == "GB")
        #expect(london.first?.country == "United Kingdom")
        #expect(try #require(OpenMeteo.parseGeocoding(try fixture("geocoding-none"))).isEmpty)
        #expect(OpenMeteo.parseGeocoding(Data("x".utf8)) == nil)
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
         "daily":{"precipitation_probability_max":[1e30]},
         "hourly":{"time":[1796950800,1796954400],"temperature_2m":[1,2],"weather_code":[1e30,5],"is_day":[1,1]}}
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
