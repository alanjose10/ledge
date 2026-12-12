import Foundation

/// A level that a slider tile sets. Only `layout.json` can run it.
public enum LevelControl: String, Sendable, Hashable, CaseIterable, Decodable {
    case volume
    case edgeBrightness

    public var topic: Topic {
        switch self {
        case .volume: Topic("core.volume")!
        case .edgeBrightness: Topic("core.edge-brightness")!
        }
    }

    public var defaultLabel: String {
        switch self {
        case .volume: "Volume"
        case .edgeBrightness: "Edge"
        }
    }

    public var problemText: String {
        switch self {
        case .volume: "No volume control"
        case .edgeBrightness: "Edge does not answer"
        }
    }
}

public enum LevelOp: Sendable, Hashable {
    /// `value` is in `0...1`. `final` is `false` for a step of a drag and `true` for the last value.
    case set(value: Double, final: Bool)
    case toggleMute
}
