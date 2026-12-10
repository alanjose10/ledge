import CoreGraphics
import Foundation

public struct DisplayInfo: Sendable, Equatable {
    public var uuid: String
    public var name: String
    public var pixelSize: CGSize
    public var isMain: Bool

    public init(uuid: String, name: String, pixelSize: CGSize, isMain: Bool) {
        self.uuid = uuid
        self.name = name
        self.pixelSize = pixelSize
        self.isMain = isMain
    }
}

public enum DisplayPicker {
    /// Never returns the main display, also not a saved one. The panel sits above the menu bar,
    /// so on the main display it covers the only way to move it. A saved display can become the
    /// main display later, for example in clamshell mode.
    public static func pick(from displays: [DisplayInfo], savedUUID: String?) -> DisplayInfo? {
        let candidates = displays.filter { !$0.isMain }
        if let savedUUID, let saved = candidates.first(where: { $0.uuid == savedUUID }) {
            return saved
        }
        if let named = candidates.first(where: { $0.name.localizedCaseInsensitiveContains("XENEON EDGE") }) {
            return named
        }
        return candidates.first { $0.pixelSize == CGSize(width: 2560, height: 720) }
    }
}
