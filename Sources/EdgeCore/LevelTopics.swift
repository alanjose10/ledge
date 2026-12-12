import Foundation

/// What a `core.volume` or `core.edge-brightness` topic value says. Topic values are untrusted input.
public enum LevelReading: Sendable, Equatable {
    case level(Double, muted: Bool)
    case problem

    public static func parse(_ value: JSONValue?) -> LevelReading {
        guard case .object(let fields)? = value, case .number(let level)? = fields["level"],
            level.isFinite, (0...1).contains(level)
        else { return .problem }
        switch fields["muted"] {
        case nil: return .level(level, muted: false)
        case .bool(let muted)?: return .level(level, muted: muted)
        default: return .problem
        }
    }
}

public enum LevelTopicValue {
    public static func volume(level: Double, muted: Bool) -> JSONValue {
        .object(["level": .number(level), "muted": .bool(muted)])
    }

    public static let noVolumeControl: JSONValue = .object(["problem": .string("no-volume-control")])
    public static let noAnswer: JSONValue = .object(["problem": .string("no-answer")])

    /// A reading with a `max` of 0 or less, or a `current` below 0, gives `noAnswer`. A `current` above `max` gives 1.
    public static func edgeBrightness(_ reading: VCPReading) -> JSONValue {
        guard reading.max > 0, reading.current >= 0 else { return noAnswer }
        let level = min(1, Double(reading.current) / Double(reading.max))
        return .object(["level": .number(level), "raw": .number(Double(reading.current)), "max": .number(Double(reading.max))])
    }
}
