import Testing
@testable import LedgeCore

@Suite struct WeatherCodeTests {
    // Checks the symbol and word of known codes by day and by night, and of an unknown code.
    @Test func wmoMap() {
        #expect(WeatherCode.symbol(code: 0, isDay: true) == "sun.max.fill")
        #expect(WeatherCode.symbol(code: 0, isDay: false) == "moon.stars.fill")
        #expect(WeatherCode.word(code: 0) == "Clear")
        #expect(WeatherCode.symbol(code: 2, isDay: false) == "cloud.moon.fill")
        #expect(WeatherCode.word(code: 2) == "Partly cloudy")
        #expect(WeatherCode.symbol(code: 65, isDay: true) == "cloud.heavyrain.fill")
        #expect(WeatherCode.word(code: 65) == "Heavy rain")
        #expect(WeatherCode.symbol(code: 42, isDay: true) == "thermometer.medium")
        #expect(WeatherCode.word(code: 42) == "Unknown")
    }
}
