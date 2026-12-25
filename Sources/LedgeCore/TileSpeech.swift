import Foundation

/// The phase of a timer tile.
public enum TimerPhase: Sendable, Equatable {
    case idle, running, paused, finished
}

/// The text that VoiceOver speaks for a tile that a tap operates.
public enum TileSpeech {
    /// The most characters in one text. A label, a badge and an action come from a layout or a state topic.
    public static let maxLength = 100

    /// The label, or the name of the action when the tile shows only an icon.
    public static func buttonName(label: String?, action: Action, appName: String? = nil) -> String {
        usable(label) ?? actionName(action, appName: appName)
    }

    public static func buttonValue(badge: String?) -> String? {
        usable(badge)
    }

    /// What the action does. `appName` is the name of the app of an `open-app` action, when the caller knows it.
    public static func actionName(_ action: Action, appName: String? = nil) -> String {
        cut(describe(action, appName: appName))
    }

    public static func timerName(label: String) -> String {
        usable(label) ?? TimerConfig.defaultLabel
    }

    public static func timerValue(phase: TimerPhase, left: TimeInterval) -> String {
        switch phase {
        case .idle: "Ready, \(duration(left))"
        case .running: "Running, \(duration(left)) left"
        case .paused: "Paused, \(duration(left)) left"
        case .finished: "Done"
        }
    }

    /// What the next tap does.
    public static func timerHint(phase: TimerPhase) -> String {
        switch phase {
        case .idle: "Starts the timer."
        case .running: "Pauses the timer."
        case .paused: "Resumes the timer."
        case .finished: "Resets the timer."
        }
    }

    /// Rounds up, as the time on the timer tile does, so the speech and the tile agree.
    static func duration(_ seconds: TimeInterval) -> String {
        // The bound keeps `Int` from overflow.
        let total = Int(min(max(seconds.isFinite ? seconds : 0, 0), 1e7).rounded(.up))
        let parts = [(total / 3600, "hour"), (total / 60 % 60, "minute"), (total % 60, "second")]
            .filter { $0.0 > 0 }
            .map { count($0.0, $0.1) }
        return parts.isEmpty ? count(0, "second") : parts.joined(separator: " ")
    }

    private static func describe(_ action: Action, appName: String?) -> String {
        switch action {
        case .openApp(let bundleID, let path):
            let fromPath = path.map { NSString(string: NSString(string: $0).lastPathComponent).deletingPathExtension }
            let fromBundleID = bundleID?.split(separator: ".").last.map(String.init)
            return "Open \(usable(appName) ?? usable(fromPath) ?? usable(fromBundleID) ?? "app")"
        case .openLayout:
            return "Open layout file"
        case .openURL(let url):
            // Only the host of a web address is useful in speech. Another address can hold private text.
            let scheme = url.scheme?.lowercased() ?? ""
            if ["http", "https"].contains(scheme), let host = usable(url.host()) {
                return "Open \(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)"
            }
            return scheme.isEmpty ? "Open link" : "Open \(scheme) link"
        case .page(.name(let name)):
            return "Go to page \(name)"
        case .page(.index(let index)):
            return "Go to page \(index < Int.max ? index + 1 : index)"
        case .page(.next):
            return "Next page"
        case .page(.previous):
            return "Previous page"
        case .keystroke(let chord):
            return "Press \(chordName(chord))"
        case .shortcut(let name):
            return "Run shortcut \(name)"
        case .shell:
            // A command can be long and can hold a secret.
            return "Run shell command"
        case .multi(let actions, _):
            return "Run \(count(actions.count, "action"))"
        case .timer(let id, .toggle):
            return "Start or pause timer \(id)"
        case .timer(let id, .reset):
            return "Reset timer \(id)"
        case .timer(let id, .select(let minutes)):
            return "Set timer \(id) to \(count(minutes, "minute"))"
        case .level(let control, .set(let value, _)):
            let percent = Int(((value.isFinite ? min(max(value, 0), 1) : 0) * 100).rounded())
            return "Set \(levelName(control)) to \(percent)%"
        case .level(_, .toggleMute):
            return "Mute or unmute"
        case .unsupported(let kind):
            return "Unsupported action \(kind)"
        }
    }

    private static func levelName(_ control: LevelControl) -> String {
        switch control {
        case .volume: "volume"
        case .edgeBrightness: "Edge brightness"
        }
    }

    private static func chordName(_ chord: KeyChord) -> String {
        // The order that macOS shows in its menus.
        let order: [(KeyChord.Modifier, String)] = [
            (.fn, "Function"), (.ctrl, "Control"), (.opt, "Option"), (.shift, "Shift"), (.cmd, "Command"),
        ]
        let modifiers = order.filter { chord.modifiers.contains($0.0) }.map(\.1)
        return (modifiers + [keyName(chord.key)]).joined(separator: "-")
    }

    private static func keyName(_ key: KeyChord.Key) -> String {
        switch key {
        case .character(let character): return String(character).uppercased()
        case .named(let named):
            switch named {
            case .return: return "Return"
            case .tab: return "Tab"
            case .space: return "Space"
            case .escape: return "Escape"
            case .delete: return "Delete"
            case .up: return "Up Arrow"
            case .down: return "Down Arrow"
            case .left: return "Left Arrow"
            case .right: return "Right Arrow"
            case .home: return "Home"
            case .end: return "End"
            case .pageup: return "Page Up"
            case .pagedown: return "Page Down"
            case .plus: return "Plus"
            default: return named.rawValue.uppercased()
            }
        }
    }

    private static func count(_ number: Int, _ unit: String) -> String {
        "\(number) \(unit)\(number == 1 ? "" : "s")"
    }

    /// Nil for text that is absent or has only white space.
    private static func usable(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = cut(text)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func cut(_ text: String) -> String {
        BoundedText.cut(text.trimmingCharacters(in: .whitespacesAndNewlines), max: maxLength)
    }
}
