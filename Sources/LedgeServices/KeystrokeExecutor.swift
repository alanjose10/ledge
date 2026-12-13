import ApplicationServices
import LedgeCore
import Foundation
import Synchronization

public protocol KeystrokePosting: Sendable {
    func post(_ chord: KeyChord) async throws
}

public struct SystemKeystrokes: KeystrokePosting {
    /// Prompt one time in each launch only, so a key that the user taps again does not show the dialog again.
    private static let prompted = Mutex(false)

    public init() {}

    public func post(_ chord: KeyChord) async throws {
        guard AccessibilityPermission.isGranted else {
            let isFirst = Self.prompted.withLock { prompted in
                defer { prompted = true }
                return !prompted
            }
            if isFirst { AccessibilityPermission.prompt() }
            throw AccessibilityNotGranted()
        }
        guard let code = KeyCodeMap.keyCode(for: chord.key) else { throw NoKeyCode() }
        try Self.postKey(code, flags: KeyCodeMap.flags(for: chord.modifiers))
    }

    /// Makes the key down and the key up events. If one fails, it throws before the caller posts any.
    static func keyEvents(flags: CGEventFlags, make: (_ isDown: Bool) -> CGEvent?) throws -> [CGEvent] {
        try [true, false].map { isDown in
            guard let event = make(isDown) else { throw CannotMakeEvent() }
            event.flags = flags
            return event
        }
    }

    // CGEvent is not Sendable, so create and post the events in one synchronous function.
    private static func postKey(_ code: CGKeyCode, flags: CGEventFlags) throws {
        let source = CGEventSource(stateID: .combinedSessionState)
        let events = try keyEvents(flags: flags) { CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: $0) }
        for event in events { event.post(tap: .cgSessionEventTap) }
    }
}

public enum AccessibilityPermission {
    public static var isGranted: Bool { AXIsProcessTrusted() }

    public static func prompt() {
        // The literal key, because the imported global kAXTrustedCheckOptionPrompt is not concurrency-safe.
        let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
}

public protocol AccessibilityChecking: Sendable {
    /// Never shows the Accessibility prompt.
    func isGranted() -> Bool
}

/// Reads the permission with `AXIsProcessTrusted()`, which shows no prompt.
public struct SystemAccessibility: AccessibilityChecking {
    public init() {}

    public func isGranted() -> Bool { AccessibilityPermission.isGranted }
}

/// The virtual key codes of the US ANSI layout (kVK_ANSI_* and kVK_* in Carbon's Events.h).
public enum KeyCodeMap {
    public static func keyCode(for key: KeyChord.Key) -> CGKeyCode? {
        switch key {
        case .character(let character): characterCodes[character]
        case .named(let name): namedCode(name)
        }
    }

    public static func flags(for modifiers: Set<KeyChord.Modifier>) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .cmd: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .opt: flags.insert(.maskAlternate)
            case .ctrl: flags.insert(.maskControl)
            case .fn: flags.insert(.maskSecondaryFn)
            }
        }
        return flags
    }

    private static let characterCodes: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
    ]

    // An exhaustive switch, so a new named key does not compile without a code.
    private static func namedCode(_ name: KeyChord.NamedKey) -> CGKeyCode {
        switch name {
        case .return: 36
        case .tab: 48
        case .space: 49
        case .delete: 51
        case .escape: 53
        case .home: 115
        case .pageup: 116
        case .end: 119
        case .pagedown: 121
        case .left: 123
        case .right: 124
        case .down: 125
        case .up: 126
        // The `=` key; the user adds shift for `+`.
        case .plus: 24
        case .f1: 122
        case .f2: 120
        case .f3: 99
        case .f4: 118
        case .f5: 96
        case .f6: 97
        case .f7: 98
        case .f8: 100
        case .f9: 101
        case .f10: 109
        case .f11: 103
        case .f12: 111
        case .f13: 105
        case .f14: 107
        case .f15: 113
        case .f16: 106
        case .f17: 64
        case .f18: 79
        case .f19: 80
        case .f20: 90
        }
    }
}

struct AccessibilityNotGranted: FixedCauseError {
    var cause: String { "accessibility not granted" }
}

struct NoKeyCode: FixedCauseError {
    var cause: String { "no key code" }
}

struct CannotMakeEvent: FixedCauseError {
    var cause: String { "cannot make event" }
}
