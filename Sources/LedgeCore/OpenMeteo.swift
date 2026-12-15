import Foundation

public struct GeoResult: Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var country: String?
    public var countryCode: String?

    public init(latitude: Double, longitude: Double, country: String? = nil, countryCode: String? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.country = country
        self.countryCode = countryCode
    }
}

public struct WeatherHour: Sendable, Equatable {
    public var at: Date
    public var temperature: Double
    public var code: Int
    public var isDay: Bool

    public init(at: Date, temperature: Double, code: Int, isDay: Bool) {
        self.at = at
        self.temperature = temperature
        self.code = code
        self.isDay = isDay
    }
}

public struct Forecast: Sendable, Equatable {
    public var temperature: Double
    public var code: Int
    public var isDay: Bool
    public var high: Double?
    public var low: Double?
    public var rainChance: Int?
    public var hours: [WeatherHour]

    public init(
        temperature: Double, code: Int, isDay: Bool, high: Double? = nil, low: Double? = nil,
        rainChance: Int? = nil, hours: [WeatherHour] = []
    ) {
        self.temperature = temperature
        self.code = code
        self.isDay = isDay
        self.high = high
        self.low = low
        self.rainChance = rainChance
        self.hours = hours
    }
}

/// Open-Meteo requests and replies. Pure: the service does the network call.
public enum OpenMeteo {
    static let maxHours = 24

    /// The network reply and the stored value are untrusted. A position outside these bounds is not valid.
    public static func isValidPosition(latitude: Double, longitude: Double) -> Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    public static func geocodingURL(city: String) -> URL {
        url("https://geocoding-api.open-meteo.com/v1/search", [
            "name": city, "count": "10", "language": "en", "format": "json",
        ], order: ["name", "count", "language", "format"])
    }

    public static func forecastURL(latitude: Double, longitude: Double) -> URL {
        url("https://api.open-meteo.com/v1/forecast", [
            "latitude": coordinate(latitude),
            "longitude": coordinate(longitude),
            "current": "temperature_2m,weather_code,is_day",
            "hourly": "temperature_2m,weather_code,is_day,precipitation_probability",
            "daily": "temperature_2m_max,temperature_2m_min",
            "timezone": "auto",
            "forecast_days": "2",
            "timeformat": "unixtime",
        ], order: ["latitude", "longitude", "current", "hourly", "daily", "timezone", "forecast_days", "timeformat"])
    }

    /// `String(format:)` with no locale always writes a point. A small negative value rounds to "-0.0000".
    private static func coordinate(_ value: Double) -> String {
        let text = String(format: "%.4f", value)
        return text == "-0.0000" ? "0.0000" : text
    }

    private static func url(_ base: String, _ items: [String: String], order: [String]) -> URL {
        var components = URLComponents(string: base)!
        components.queryItems = order.map { URLQueryItem(name: $0, value: items[$0]) }
        // URLComponents leaves `+` as it is, and a server can read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    /// nil when the reply is not a JSON object. A reply with no `results` key (no match) gives `[]`.
    public static func parseGeocoding(_ data: Data) -> [GeoResult]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        guard let results = root["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { entry in
            guard let latitude = (entry["latitude"] as? NSNumber)?.doubleValue,
                  let longitude = (entry["longitude"] as? NSNumber)?.doubleValue,
                  isValidPosition(latitude: latitude, longitude: longitude) else { return nil }
            return GeoResult(
                latitude: latitude, longitude: longitude,
                country: entry["country"] as? String, countryCode: entry["country_code"] as? String)
        }
    }

    public static func pick(_ results: [GeoResult], country: String?) -> GeoResult? {
        guard let country else { return results.first }
        return results.first {
            $0.country?.caseInsensitiveCompare(country) == .orderedSame
                || $0.countryCode?.caseInsensitiveCompare(country) == .orderedSame
        }
    }

    public static func parseForecast(_ data: Data, now: Date) -> Forecast? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temperature = number(current["temperature_2m"]),
              let code = integer(current["weather_code"]),
              let isDay = number(current["is_day"]) else { return nil }
        let daily = root["daily"] as? [String: Any]
        return Forecast(
            temperature: temperature, code: code, isDay: isDay != 0,
            high: first(daily?["temperature_2m_max"]),
            low: first(daily?["temperature_2m_min"]),
            rainChance: restOfTodayRainChance(root, now: now),
            hours: hours(root["hourly"] as? [String: Any], after: now))
    }

    /// The largest hourly chance from the current hour to the next local midnight, in the reply's time zone.
    private static func restOfTodayRainChance(_ root: [String: Any], now: Date) -> Int? {
        guard let hourly = root["hourly"] as? [String: Any], let times = hourly["time"] as? [Any],
              let chances = hourly["precipitation_probability"] as? [Any] else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let name = root["timezone"] as? String, let zone = TimeZone(identifier: name) { calendar.timeZone = zone }
        else { calendar.timeZone = .current }
        let midnight = CalendarToday.nextMidnight(after: now, calendar: calendar)
        var best: Int?
        for index in times.indices where index < chances.count {
            guard let time = number(times[index]), let chance = integer(chances[index]) else { continue }
            let start = Date(timeIntervalSince1970: time)
            guard start.addingTimeInterval(3600) > now, start < midnight else { continue }
            best = max(best ?? chance, chance)
        }
        return best
    }

    // `at > now` is the next full hour even in a zone with a 30-minute offset.
    private static func hours(_ hourly: [String: Any]?, after now: Date) -> [WeatherHour] {
        guard let hourly, let times = hourly["time"] as? [Any] else { return [] }
        let temperatures = hourly["temperature_2m"] as? [Any] ?? []
        let codes = hourly["weather_code"] as? [Any] ?? []
        let days = hourly["is_day"] as? [Any] ?? []
        var result: [WeatherHour] = []
        for index in times.indices {
            guard let time = number(times[index]), index < temperatures.count, index < codes.count, index < days.count,
                  let temperature = number(temperatures[index]), let code = integer(codes[index]),
                  let isDay = number(days[index]) else { continue }
            let at = Date(timeIntervalSince1970: time)
            guard at > now else { continue }
            result.append(WeatherHour(at: at, temperature: temperature, code: code, isDay: isDay != 0))
            if result.count == maxHours { break }
        }
        return result
    }

    private static func number(_ any: Any?) -> Double? {
        guard let number = any as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// Rounds, and treats a value outside the Int range as absent: `Int(_:)` would trap on a bad reply.
    private static func integer(_ any: Any?) -> Int? {
        number(any).flatMap { Int(exactly: $0.rounded()) }
    }

    private static func first(_ any: Any?) -> Double? {
        number((any as? [Any])?.first)
    }

    public static func value(
        city: String, latitude: Double, longitude: Double, forecast: Forecast, updatedAt: Date
    ) -> JSONValue {
        var today: [String: JSONValue] = [:]
        if let high = forecast.high { today["high"] = .number(high) }
        if let low = forecast.low { today["low"] = .number(low) }
        if let rain = forecast.rainChance { today["rainChance"] = .number(Double(rain)) }
        return .object([
            "city": .string(city),
            "latitude": .number(latitude),
            "longitude": .number(longitude),
            "updatedAt": .number(updatedAt.timeIntervalSince1970),
            "now": .object([
                "temperature": .number(forecast.temperature),
                "code": .number(Double(forecast.code)),
                "isDay": .bool(forecast.isDay),
            ]),
            "today": .object(today),
            "hours": .array(forecast.hours.map {
                .object([
                    "at": .number($0.at.timeIntervalSince1970),
                    "temperature": .number($0.temperature),
                    "code": .number(Double($0.code)),
                    "isDay": .bool($0.isDay),
                ])
            }),
        ])
    }

    public static func notFoundValue(city: String) -> JSONValue {
        .object(["city": .string(city), "problem": .string("not-found")])
    }
}
