import Foundation

public struct TimerConfig: Decodable, Sendable, Equatable {
    public static let defaultLabel = "Timer"
    public static let maxLabelLength = 40
    public static let minutesRange = 1...1440
    public static let presetMinutes = [1, 2, 5, 10, 15, 25, 30, 60]

    public var label: String
    public var minutes: Int

    private enum CodingKeys: String, CodingKey { case label, minutes }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let label = try container.decodeIfPresent(String.self, forKey: .label) ?? Self.defaultLabel
        let minutes = try container.decodeIfPresent(Int.self, forKey: .minutes) ?? 25
        guard Self.minutesRange.contains(minutes) else {
            throw DecodingError.dataCorruptedError(forKey: .minutes, in: container, debugDescription: "minutes must be 1 to 1440")
        }
        self.label = BoundedText.cut(label, max: Self.maxLabelLength)
        self.minutes = minutes
    }

    /// The label of a config that need not decode as a whole, with the same default and cut as the decoder.
    public static func label(in config: JSONValue) -> String {
        guard case .string(let label)? = config["label"] else { return defaultLabel }
        return BoundedText.cut(label, max: maxLabelLength)
    }

    /// Nil when the id has a `.` or `timer.<id>` is not a valid topic.
    public static func topic(forWidgetID id: String) -> Topic? {
        guard !id.contains(".") else { return nil }
        return Topic("timer." + id)
    }
}
