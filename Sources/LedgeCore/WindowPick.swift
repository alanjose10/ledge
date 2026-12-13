import CoreGraphics
import Foundation

public struct WindowEntry: Sendable, Equatable {
    public var number: UInt32
    public var pid: Int32
    public var layer: Int
    public var bounds: CGRect

    public init(number: UInt32, pid: Int32, layer: Int, bounds: CGRect) {
        self.number = number
        self.pid = pid
        self.layer = layer
        self.bounds = bounds
    }
}

/// Picks the window under a touch point from a raw window list.
/// The raw list is untrusted input: each field is checked and the count has a limit.
public enum WindowPick {
    public static let maxEntries = 500

    public enum DropReason: Sendable, Equatable {
        case ownWindow, notNormalLayer, noWindow
    }

    public enum Result: Sendable, Equatable {
        case window(number: UInt32, pid: Int32, location: CGPoint)
        case drop(DropReason)
    }

    public static func entries(from raw: [[String: Any]]) -> [WindowEntry] {
        raw.prefix(maxEntries).compactMap(entry)
    }

    public static func pick(_ entries: [WindowEntry], at point: CGPoint, ownPID: Int32) -> Result {
        guard let hit = entries.first(where: { $0.bounds.contains(point) }) else {
            return .drop(.noWindow)
        }
        if hit.pid == ownPID { return .drop(.ownWindow) }
        if hit.layer != 0 { return .drop(.notNormalLayer) }
        return .window(
            number: hit.number, pid: hit.pid,
            location: CGPoint(x: point.x - hit.bounds.origin.x, y: point.y - hit.bounds.origin.y))
    }

    private static func entry(_ raw: [String: Any]) -> WindowEntry? {
        guard let number = (raw["kCGWindowNumber"] as? NSNumber)?.intValue,
              let number32 = UInt32(exactly: number),
              let pid = (raw["kCGWindowOwnerPID"] as? NSNumber)?.intValue,
              let pid32 = Int32(exactly: pid),
              let layer = (raw["kCGWindowLayer"] as? NSNumber)?.intValue,
              let box = raw["kCGWindowBounds"] as? [String: Any],
              let x = (box["X"] as? NSNumber)?.doubleValue,
              let y = (box["Y"] as? NSNumber)?.doubleValue,
              let width = (box["Width"] as? NSNumber)?.doubleValue,
              let height = (box["Height"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              width > 0, height > 0
        else { return nil }
        return WindowEntry(
            number: number32, pid: pid32, layer: layer,
            bounds: CGRect(x: x, y: y, width: width, height: height))
    }
}
