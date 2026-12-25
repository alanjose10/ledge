import Foundation
import Testing
@testable import LedgeCore

@Suite struct WeatherConfigTests {
    private func decode(_ json: String) throws -> WeatherConfig {
        try JSONDecoder().decode(WeatherConfig.self, from: Data(json.utf8))
    }

    // Checks the city key rule on spaces, punctuation, non-ASCII letters and an all-non-ASCII name.
    @Test func cityKeyRule() {
        #expect(WeatherConfig.cityKey(city: "New York", country: nil) == "new-york")
        #expect(WeatherConfig.cityKey(city: "London", country: "CA") == "london-ca")
        #expect(WeatherConfig.cityKey(city: "  St. John's ", country: nil) == "st-john-s")
        #expect(WeatherConfig.cityKey(city: "Zürich", country: nil) == "z-rich")
        #expect(WeatherConfig.cityKey(city: "東京", country: nil) == "")
    }

    // Checks the spec example, the default units and a blank country.
    @Test func configDecode() throws {
        let config = try decode(#"{"city":"London","country":"GB","units":"fahrenheit"}"#)
        #expect(config.units == .fahrenheit)
        #expect(config.topic.name == "weather.london-gb")
        #expect(try decode(#"{"city":"London"}"#).units == .celsius)
        #expect(try decode(#"{"city":"London","country":" "}"#).country == nil)
    }

    // Checks that each bad config fails to decode.
    @Test func configErrors() {
        let long = String(repeating: "a", count: 101)
        let longKey = String(repeating: "a", count: 100) + " " + String(repeating: "b", count: 20)
        for json in [
            #"{}"#, #"{"city":""}"#, #"{"city":"東京"}"#, #"{"city":"\#(long)"}"#,
            #"{"city":"\#(longKey)"}"#, #"{"city":"London","units":"kelvin"}"#,
        ] {
            #expect(throws: (any Error).self) { try decode(json) }
        }
    }

    private func widget(_ id: String, _ config: String, problem: WidgetProblem? = nil) -> PlacedWidget {
        let value = try! JSONDecoder().decode(JSONValue.self, from: Data(config.utf8))
        return PlacedWidget(spec: WidgetSpec(id: id, type: "core.weather", frame: GridFrame(x: 0, y: 0, w: 1, h: 1), config: value), problem: problem)
    }

    // Checks the city list: the first widget of a key wins, problem and bad-config widgets drop, nil gives nil.
    @Test func cityListFromLayout() {
        let layout = ValidatedLayout(grid: GridSize(columns: 4, rows: 4), pages: [
            ValidatedPage(name: "a", widgets: [
                widget("w1", #"{"city":"London","country":"GB"}"#),
                widget("w3", #"{"city":"Paris"}"#, problem: .overlaps("x")),
                widget("w4", #"{"city":"Oslo","units":3}"#),
            ]),
            ValidatedPage(name: "b", widgets: [widget("w2", #"{"city":"london","country":"gb"}"#)]),
        ])
        let list = WeatherCities.list(layout)
        #expect(list?.count == 1)
        #expect(list?.first?.key == "london-gb")
        #expect(list?.first?.city == "London")
        #expect(list?.first?.topic.name == "weather.london-gb")
        #expect(WeatherCities.list(nil) == nil)
    }

    // Checks the key limit: a key of 120 characters gives a topic of 128 characters, and 121 characters fail.
    @Test func keyLimit() throws {
        let city = String(repeating: "a", count: 100)
        let config = try decode(#"{"city":"\#(city)","country":"\#(String(repeating: "b", count: 19))"}"#)
        #expect(config.topic.name.count == 128)
        #expect(throws: (any Error).self) {
            try decode(#"{"city":"\#(city)","country":"\#(String(repeating: "b", count: 20))"}"#)
        }
    }

    // Checks that a key made by hand that gives no valid topic makes no city, and never a crash.
    @Test func badCityKeyGivesNoCity() {
        for key in ["", "London", "a b", "a..b", ".a", "a.", "z\u{FC}rich", String(repeating: "a", count: 121)] {
            #expect(WeatherCity(key: key, city: "X", country: nil) == nil, "\(key)")
        }
        // "weather." and 120 characters fill the 128 characters of a topic name.
        #expect(WeatherCity(key: String(repeating: "a", count: 120), city: "X", country: nil)?.topic.name.count == 128)
        #expect(WeatherCity(key: "london-gb", city: "London", country: "GB")?.topic.name == "weather.london-gb")
    }
}
