import Foundation

public struct WorldClockConfig: Decodable, Sendable {
    private typealias Zone = (label: String, timeZone: TimeZone)
    private let zones: [Zone]

    private static let defaults: [Zone] = [
        ("India", TimeZone(identifier: "Asia/Kolkata")!),
        ("California", TimeZone(identifier: "America/Los_Angeles")!),
        ("Chicago", TimeZone(identifier: "America/Chicago")!),
        ("Hong Kong", TimeZone(identifier: "Asia/Hong_Kong")!),
    ]

    private enum Key: String, CodingKey { case zones, timeZone, label }

    public init(from decoder: any Decoder) throws {
        let config = try decoder.container(keyedBy: Key.self)
        guard config.contains(.zones) else {
            zones = Self.defaults
            return
        }

        var list = try config.nestedUnkeyedContainer(forKey: .zones)
        guard let count = list.count, (1...6).contains(count) else {
            throw DecodingError.dataCorruptedError(
                forKey: .zones, in: config, debugDescription: "Use 1 to 6 time zones.")
        }
        var result: [Zone] = []
        while !list.isAtEnd {
            let item = try list.nestedContainer(keyedBy: Key.self)
            let id = try item.decode(String.self, forKey: .timeZone)
            // Foundation can accept a valid zone name before a NUL byte and ignore the rest.
            guard id.utf8.count <= 64, !id.utf8.contains(0), let zone = TimeZone(identifier: id) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .timeZone, in: item, debugDescription: "Use a time zone such as Europe/London.")
            }
            let name = try item.decodeIfPresent(String.self, forKey: .label)
                ?? String(id.split(separator: "/").last ?? "").replacingOccurrences(of: "_", with: " ")
            let label = BoundedText.cut(name, max: 40).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .label, in: item, debugDescription: "The label is empty.")
            }
            result.append((label, zone))
        }
        zones = result
    }

    public enum Period: String, Sendable {
        case morning = "Morning"
        case afternoon = "Afternoon"
        case evening = "Evening"
        case night = "Night"
    }

    public struct Row: Sendable {
        public let label: String
        public let period: Period
        public let time: String
        public let date: String
        public let offset: String
    }

    public func rows(at now: Date) -> [Row] {
        zones.map { zone in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone.timeZone
            let period: Period = switch calendar.component(.hour, from: now) {
            case 6..<12: .morning
            case 12..<18: .afternoon
            case 18..<21: .evening
            default: .night
            }
            func text(_ format: Date.FormatString) -> String {
                now.formatted(.verbatim(
                    format, locale: Locale(identifier: "en_US_POSIX"),
                    timeZone: zone.timeZone, calendar: calendar))
            }
            let offset = text("\(timeZone: .iso8601(.long))")
            return Row(
                label: zone.label,
                period: period,
                time: text("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)"),
                date: text("\(weekday: .abbreviated) \(day: .defaultDigits) \(month: .abbreviated)"),
                offset: offset == "Z" ? "UTC" : "UTC" + offset)
        }
    }
}
