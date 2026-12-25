import Foundation

public struct WeatherConfig: Decodable, Sendable, Equatable {
    public enum Units: String, Decodable, Sendable { case celsius, fahrenheit }

    public static let maxCityLength = 100
    // "weather." and 120 characters stay inside the 128 characters of a topic name.
    public static let maxKeyLength = 120

    // The city and the country are constants, so the topic always agrees with them.
    public let city: String
    public let country: String?
    public var units: Units
    public let topic: Topic

    private enum CodingKeys: String, CodingKey { case city, country, units }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let city = try container.decode(String.self, forKey: .city).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty, city.count <= Self.maxCityLength else {
            throw DecodingError.dataCorruptedError(forKey: .city, in: container, debugDescription: "The city is empty or too long.")
        }
        let rawCountry = try container.decodeIfPresent(String.self, forKey: .country)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let country = (rawCountry?.isEmpty ?? true) ? nil : rawCountry
        let key = Self.cityKey(city: city, country: country)
        guard !key.isEmpty, key.count <= Self.maxKeyLength, let topic = Topic("weather." + key) else {
            throw DecodingError.dataCorruptedError(forKey: .city, in: container, debugDescription: "The city key is empty or too long.")
        }
        self.topic = topic
        self.city = city
        self.country = country
        self.units = try container.decodeIfPresent(Units.self, forKey: .units) ?? .celsius
    }

    /// Lowercase `city country`, each group of characters outside `a-z0-9` becomes one `-`, no `-` at the ends.
    public static func cityKey(city: String, country: String?) -> String {
        let text = [city, country].compactMap { $0 }.joined(separator: " ").lowercased()
        var key = ""
        var pendingDash = false
        for scalar in text.unicodeScalars {
            if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                if pendingDash && !key.isEmpty { key.append("-") }
                pendingDash = false
                key.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        return key
    }
}

public struct WeatherCity: Sendable, Hashable {
    public let key: String
    public let city: String
    public let country: String?
    public let topic: Topic

    /// Nil when `weather.<key>` is not a valid topic name. A key from `WeatherConfig.cityKey` of a decoded config is valid.
    public init?(key: String, city: String, country: String?) {
        guard let topic = Topic("weather." + key) else { return nil }
        self.topic = topic
        self.key = key
        self.city = city
        self.country = country
    }
}

public enum WeatherCities {
    /// The cities of the `core.weather` widgets, one for each key, sorted by key. Nil when no layout is loaded.
    public static func list(_ layout: ValidatedLayout?) -> [WeatherCity]? {
        guard let layout else { return nil }
        var byKey: [String: WeatherCity] = [:]
        for widget in layout.widgets(ofType: "core.weather") where widget.problem == nil {
            guard let config = try? widget.spec.config.decode(WeatherConfig.self) else { continue }
            let key = WeatherConfig.cityKey(city: config.city, country: config.country)
            if byKey[key] == nil { byKey[key] = WeatherCity(key: key, city: config.city, country: config.country) }
        }
        return byKey.values.sorted { $0.key < $1.key }
    }
}
