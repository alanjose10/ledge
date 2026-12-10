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
    /// The saved display wins even when it is the main display, because the user selected it.
    /// The automatic rules never choose the main display.
    public static func pick(from displays: [DisplayInfo], savedUUID: String?) -> DisplayInfo? {
        if let savedUUID, let saved = displays.first(where: { $0.uuid == savedUUID }) {
            return saved
        }
        let candidates = displays.filter { !$0.isMain }
        if let named = candidates.first(where: { $0.name.localizedCaseInsensitiveContains("XENEON EDGE") }) {
            return named
        }
        return candidates.first { $0.pixelSize == CGSize(width: 2560, height: 720) }
    }
}
