import AppKit
import LedgeCore

public enum MediaKey: Sendable, Equatable {
    case playPause, next, previous

    init(_ command: MediaCommand) {
        switch command {
        case .toggle: self = .playPause
        case .next: self = .next
        case .previous: self = .previous
        }
    }

    /// The `NX_KEYTYPE_*` code of the key.
    var code: Int {
        switch self {
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
    }
}

public protocol MediaKeyPosting: Sendable {
    /// false when the key events cannot be made.
    func post(_ key: MediaKey) async -> Bool
}

/// Posts a media key down and up as system-defined events. The system sends them to the app that plays now.
/// It does not ask for and does not check the Accessibility permission. Without that permission macOS drops the
/// events with no error, so the caller checks the permission first.
public struct SystemMediaKeys: MediaKeyPosting {
    public init() {}

    public func post(_ key: MediaKey) async -> Bool {
        await MainActor.run {
            guard let down = Self.event(key, down: true), let up = Self.event(key, down: false) else { return false }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            return true
        }
    }

    @MainActor private static func event(_ key: MediaKey, down: Bool) -> CGEvent? {
        let state = down ? 0xA : 0xB
        return NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
            timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: (key.code << 16) | (state << 8),
            data2: -1)?.cgEvent
    }
}
