import Foundation

public enum PageTarget: Sendable, Hashable {
    case name(String)
    case index(Int)
    case next
    case previous
}

public enum Action: Sendable, Hashable, Decodable {
    case openApp(bundleID: String?, path: String?)
    case openURL(URL)
    case page(PageTarget)
    case keystroke(KeyChord)
    case shortcut(name: String)
    case shell(command: String, cwd: String?)
    case media(MediaCommand)
    indirect case multi(actions: [Action], delayMs: Int)
    /// Layout only: the socket must not run it.
    case timer(id: String, op: TimerOp)
    /// Layout only: the socket must not run it.
    case level(control: LevelControl, op: LevelOp)
    /// A kind that this build has no executor for. It keeps a layout from a later version loadable.
    case unsupported(kind: String)

    public var kind: String {
        switch self {
        case .openApp: "open-app"
        case .openURL: "open-url"
        case .page: "page"
        case .keystroke: "keystroke"
        case .shortcut: "shortcut"
        case .shell: "shell"
        case .media: "media"
        case .multi: "multi"
        case .timer: "timer"
        case .level: "level"
        case .unsupported(let kind): kind
        }
    }

    private enum Key: String, CodingKey {
        case kind, bundleId, path, url, name, index, to, keys, command, cwd, actions, delayMs, id, op, control, value, final
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "open-app":
            let bundleID = try c.decodeIfPresent(String.self, forKey: .bundleId)
            let path = try c.decodeIfPresent(String.self, forKey: .path)
            guard bundleID != nil || path != nil else {
                throw DecodingError.dataCorruptedError(
                    forKey: .bundleId, in: c, debugDescription: "open-app needs bundleId or path")
            }
            self = .openApp(bundleID: bundleID, path: path)
        case "open-url":
            let text = try c.decode(String.self, forKey: .url)
            // URL(string:) accepts text with no scheme, so check the scheme itself.
            guard let url = URL(string: text), let scheme = url.scheme, !scheme.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .url, in: c, debugDescription: "open-url needs a URL with a scheme")
            }
            self = .openURL(url)
        case "page":
            if let name = try c.decodeIfPresent(String.self, forKey: .name) {
                self = .page(.name(name))
            } else if let index = try c.decodeIfPresent(Int.self, forKey: .index) {
                self = .page(.index(index))
            } else if let to = try c.decodeIfPresent(String.self, forKey: .to) {
                switch to {
                case "next": self = .page(.next)
                case "previous": self = .page(.previous)
                default:
                    throw DecodingError.dataCorruptedError(
                        forKey: .to, in: c, debugDescription: "page target must be next or previous")
                }
            } else {
                throw DecodingError.dataCorruptedError(
                    forKey: .name, in: c, debugDescription: "page needs name, index or to")
            }
        case "keystroke":
            let text = try c.decode(String.self, forKey: .keys)
            do {
                self = .keystroke(try KeyChord(parsing: text))
            } catch {
                throw DecodingError.dataCorruptedError(
                    forKey: .keys, in: c, debugDescription: "keystroke: \(error)")
            }
        case "shortcut":
            let name = try c.decode(String.self, forKey: .name)
            guard !name.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "shortcut needs a name")
            }
            self = .shortcut(name: name)
        case "shell":
            let command = try c.decode(String.self, forKey: .command)
            guard !command.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .command, in: c, debugDescription: "shell needs a command")
            }
            self = .shell(command: command, cwd: try c.decodeIfPresent(String.self, forKey: .cwd))
        case "media":
            let text = try c.decode(String.self, forKey: .command)
            guard let command = MediaCommand(rawValue: text) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .command, in: c, debugDescription: "media command must be toggle, next or previous")
            }
            self = .media(command)
        case "multi":
            let actions = try c.decode([Action].self, forKey: .actions)
            guard !actions.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .actions, in: c, debugDescription: "multi needs actions")
            }
            let delayMs = try c.decodeIfPresent(Int.self, forKey: .delayMs) ?? 0
            guard (0...10_000).contains(delayMs) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .delayMs, in: c, debugDescription: "multi delayMs must be 0 to 10000")
            }
            self = .multi(actions: actions, delayMs: delayMs)
        case "timer":
            let id = try c.decode(String.self, forKey: .id)
            guard !id.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "timer needs an id")
            }
            guard let op = TimerOp(rawValue: try c.decode(String.self, forKey: .op)) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .op, in: c, debugDescription: "timer op must be toggle or reset")
            }
            self = .timer(id: id, op: op)
        case "level":
            guard let control = LevelControl(rawValue: try c.decode(String.self, forKey: .control)) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .control, in: c, debugDescription: "level control must be volume or edgeBrightness")
            }
            switch try c.decode(String.self, forKey: .op) {
            case "set":
                let value = try c.decode(Double.self, forKey: .value)
                // The range check also rejects NaN, because a comparison with NaN is false.
                guard (0...1).contains(value) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .value, in: c, debugDescription: "level value must be 0 to 1")
                }
                self = .level(control: control, op: .set(value: value, final: try c.decodeIfPresent(Bool.self, forKey: .final) ?? true))
            case "toggle-mute":
                guard control == .volume else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .op, in: c, debugDescription: "toggle-mute needs the volume control")
                }
                self = .level(control: control, op: .toggleMute)
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .op, in: c, debugDescription: "level op must be set or toggle-mute")
            }
        default:
            self = .unsupported(kind: kind)
        }
    }
}

public enum ActionOrigin: Sendable {
    case layout
    case socket
}

public enum ActionError: Error, Sendable, Equatable {
    case forbidden(kind: String)
    case unsupported(kind: String)
    case failed(String)
}

/// What a widget gets. The origin is fixed to `.layout`.
public protocol ActionDispatching: Sendable {
    func run(_ action: Action) async -> Result<Void, ActionError>
}

@MainActor public protocol PageSwitching: AnyObject {
    /// Throws `ActionError.failed` for an unknown page.
    func switchPage(_ target: PageTarget) throws
}
