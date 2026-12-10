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
    /// A kind that this build has no executor for. It keeps a layout from a later version loadable.
    case unsupported(kind: String)

    public var kind: String {
        switch self {
        case .openApp: "open-app"
        case .openURL: "open-url"
        case .page: "page"
        case .unsupported(let kind): kind
        }
    }

    private enum Key: String, CodingKey {
        case kind, bundleId, path, url, name, index, to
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
