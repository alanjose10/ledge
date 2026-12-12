import Foundation

public enum LedgeProtocol {
    public static let version = 1
    public static let maxLineBytes = 1_048_576
}

public enum ErrorCode: String, Sendable, Codable {
    case badRequest = "bad_request", unknownOp = "unknown_op", invalidTopic = "invalid_topic"
    case reservedTopic = "reserved_topic", tooLarge = "too_large", forbidden
    case notFound = "not_found", actionFailed = "action_failed"
}

public struct ProtocolError: Error, Sendable, Equatable, Codable {
    public var code: ErrorCode
    public var message: String

    public init(code: ErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

public enum Request: Sendable, Equatable {
    case ping
    case publish(topic: String, value: JSONValue, ttl: Double?)
    case delete(topic: String), get(topic: String), list(prefix: String?)
    case subscribe(pattern: String)
    case action(JSONValue)
    case reload
    /// Read-only: the problems of the loaded layout.
    case layoutProblems
    /// `at` is when `ledgectl` read the hook; `terminal` passes `ClaudeSession.isValidTerminal`;
    /// `tmux` passes `ClaudeSession.isValidTmuxName`.
    case claudeHook(event: ClaudeHookEvent, at: Date, terminal: String?, tmux: String? = nil)
}

public struct RequestEnvelope: Sendable, Equatable {
    public var id: JSONValue?
    public var request: Request

    public init(id: JSONValue?, request: Request) {
        self.id = id
        self.request = request
    }
}

public enum Reply: Sendable, Equatable {
    case ok, version(Int), entry(StateEntry), entries([StateEntry]), problems([LayoutProblem]), failure(ProtocolError)
}

public enum ServerMessage: Sendable, Equatable {
    case reply(id: JSONValue?, Reply)
    case event(StateChange)
}

public enum WireCodec {
    // Used only if an encoder call fails, for example on a NaN number.
    private static let fallbackLine = Data(#"{"error":{"code":"bad_request","message":"encode failed"},"ok":false}"#.utf8 + [0x0A])

    public static func encode(_ request: Request, id: JSONValue?) -> Data {
        var object: [String: JSONValue] = [:]
        switch request {
        case .ping: object["op"] = .string("ping")
        case .publish(let topic, let value, let ttl):
            object["op"] = .string("publish")
            object["topic"] = .string(topic)
            object["value"] = value
            if let ttl { object["ttl"] = .number(ttl) }
        case .delete(let topic):
            object["op"] = .string("delete")
            object["topic"] = .string(topic)
        case .get(let topic):
            object["op"] = .string("get")
            object["topic"] = .string(topic)
        case .list(let prefix):
            object["op"] = .string("list")
            if let prefix { object["prefix"] = .string(prefix) }
        case .subscribe(let pattern):
            object["op"] = .string("subscribe")
            object["pattern"] = .string(pattern)
        case .action(let action):
            object["op"] = .string("action")
            object["action"] = action
        case .reload: object["op"] = .string("reload")
        case .layoutProblems: object["op"] = .string("layout-problems")
        case .claudeHook(let event, let at, let terminal, let tmux):
            object["op"] = .string("claude-hook")
            // The event holds strings only, so the encode cannot fail; null makes the server refuse the line.
            object["event"] = (try? LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(event))) ?? .null
            object["at"] = .number(at.timeIntervalSince1970)
            if let terminal { object["terminal"] = .string(terminal) }
            if let tmux { object["tmux"] = .string(tmux) }
        }
        object["id"] = id
        return line(.object(object))
    }

    public static func encode(_ reply: Reply, id: JSONValue?) -> Data {
        var object: [String: JSONValue] = [:]
        switch reply {
        case .ok: object["ok"] = .bool(true)
        case .version(let version):
            object["ok"] = .bool(true)
            object["version"] = .number(Double(version))
        case .entry(let entry):
            object["ok"] = .bool(true)
            object["entry"] = value(of: entry)
        case .entries(let entries):
            object["ok"] = .bool(true)
            object["entries"] = .array(entries.map(value(of:)))
        case .problems(let problems):
            object["ok"] = .bool(true)
            object["problems"] = .array(problems.map(value(of:)))
        case .failure(let error):
            object["ok"] = .bool(false)
            object["error"] = .object(["code": .string(error.code.rawValue), "message": .string(error.message)])
        }
        object["id"] = id
        return line(.object(object))
    }

    public static func encode(_ event: StateChange) -> Data {
        switch event {
        case .set(let entry):
            return line(.object(["event": .string("set"), "entry": value(of: entry)]))
        case .removed(let topic):
            return line(.object(["event": .string("removed"), "topic": .string(topic.name)]))
        }
    }

    public static func decodeRequest(_ line: Data) -> Result<RequestEnvelope, ProtocolError> {
        // Before the decode: the decoder recurses once for each level, and a deep line overflows the stack.
        guard JSONDepth.maximum(in: line) <= JSONDepth.limit else {
            return .failure(ProtocolError(code: .badRequest, message: "too deep"))
        }
        guard let root = try? LedgeJSON.decoder().decode(JSONValue.self, from: line), case .object(let object) = root else {
            return .failure(ProtocolError(code: .badRequest, message: "not a JSON object"))
        }
        do {
            guard let op = try string(object, "op") else { throw missing("op") }
            let request: Request
            switch op {
            case "ping": request = .ping
            case "reload": request = .reload
            case "layout-problems": request = .layoutProblems
            case "publish":
                guard let topic = try string(object, "topic") else { throw missing("topic") }
                guard let value = object["value"] else { throw missing("value") }
                request = .publish(topic: topic, value: value, ttl: try number(object, "ttl"))
            case "delete", "get":
                guard let topic = try string(object, "topic") else { throw missing("topic") }
                request = op == "delete" ? .delete(topic: topic) : .get(topic: topic)
            case "list": request = .list(prefix: try string(object, "prefix"))
            case "subscribe":
                guard let pattern = try string(object, "pattern") else { throw missing("pattern") }
                request = .subscribe(pattern: pattern)
            case "action":
                guard let action = object["action"] else { throw missing("action") }
                request = .action(action)
            case "claude-hook":
                request = try claudeHook(object)
            default:
                return .failure(ProtocolError(code: .unknownOp, message: "unknown op"))
            }
            return .success(RequestEnvelope(id: object["id"], request: request))
        } catch let error as ProtocolError {
            return .failure(error)
        } catch {
            return .failure(ProtocolError(code: .badRequest, message: "bad request"))
        }
    }

    public static func decodeServerMessage(_ line: Data) throws -> ServerMessage {
        let bad = ProtocolError(code: .badRequest, message: "bad server message")
        guard let root = try? LedgeJSON.decoder().decode(JSONValue.self, from: line), case .object(let object) = root else {
            throw bad
        }
        if let event = object["event"] {
            switch event {
            case .string("set"):
                guard let entry = try object["entry"]?.decode(StateEntry.self) else { throw bad }
                return .event(.set(entry))
            case .string("removed"):
                guard case .string(let name)? = object["topic"], let topic = Topic(name) else { throw bad }
                return .event(.removed(topic))
            default:
                throw bad
            }
        }
        guard case .bool(let ok)? = object["ok"] else { throw bad }
        let id = object["id"]
        guard ok else {
            guard let error = try object["error"]?.decode(ProtocolError.self) else { throw bad }
            return .reply(id: id, .failure(error))
        }
        if let version = object["version"] {
            guard case .number(let number) = version, let int = Int(exactly: number) else { throw bad }
            return .reply(id: id, .version(int))
        }
        if let entry = object["entry"] { return .reply(id: id, .entry(try entry.decode(StateEntry.self))) }
        if let entries = object["entries"] { return .reply(id: id, .entries(try entries.decode([StateEntry].self))) }
        if let problems = object["problems"] {
            guard case .array(let items) = problems else { throw bad }
            let list = items.compactMap(problem(from:))
            guard list.count == items.count else { throw bad }
            return .reply(id: id, .problems(list))
        }
        return .reply(id: id, .ok)
    }

    private static func claudeHook(_ object: [String: JSONValue]) throws -> Request {
        guard let value = object["event"], value != .null else { throw missing("event") }
        guard let event = try? value.decode(ClaudeHookEvent.self) else { throw wrongType("event") }
        guard let seconds = try number(object, "at") else { throw missing("at") }
        guard seconds.isFinite else { throw wrongType("at") }
        let terminal = try string(object, "terminal")
        if let terminal, !ClaudeSession.isValidTerminal(terminal) { throw wrongType("terminal") }
        let tmux = try string(object, "tmux")
        if let tmux, !ClaudeSession.isValidTmuxName(tmux) { throw wrongType("tmux") }
        return .claudeHook(event: event, at: Date(timeIntervalSince1970: seconds), terminal: terminal, tmux: tmux)
    }

    private static func missing(_ field: String) -> ProtocolError {
        ProtocolError(code: .badRequest, message: "missing field: \(field)")
    }

    private static func wrongType(_ field: String) -> ProtocolError {
        ProtocolError(code: .badRequest, message: "bad field: \(field)")
    }

    // A null value counts as absent.
    private static func string(_ object: [String: JSONValue], _ key: String) throws -> String? {
        switch object[key] {
        case nil, .null?: return nil
        case .string(let text)?: return text
        default: throw wrongType(key)
        }
    }

    private static func number(_ object: [String: JSONValue], _ key: String) throws -> Double? {
        switch object[key] {
        case nil, .null?: return nil
        case .number(let value)?: return value
        default: throw wrongType(key)
        }
    }

    /// Nil for a bad shape or a code that is not in the fixed list.
    private static func problem(from value: JSONValue) -> LayoutProblem? {
        guard case .object(let object) = value, case .string(let name)? = object["code"],
              let code = LayoutProblem.Code(rawValue: name) else { return nil }
        var problem = LayoutProblem(code: code)
        switch object["widget"] {
        case nil: break
        case .string(let id)?: problem.widgetID = id
        default: return nil
        }
        switch object["page"] {
        case nil: break
        case .number(let number)?:
            guard let page = Int(exactly: number), page >= 0 else { return nil }
            problem.page = page
        default: return nil
        }
        return problem
    }

    private static func value(of problem: LayoutProblem) -> JSONValue {
        var object: [String: JSONValue] = ["code": .string(problem.code.rawValue)]
        if let id = problem.widgetID { object["widget"] = .string(id) }
        if let page = problem.page { object["page"] = .number(Double(page)) }
        return .object(object)
    }

    private static func value(of entry: StateEntry) -> JSONValue {
        var object: [String: JSONValue] = [
            "topic": .string(entry.topic.name),
            "value": entry.value,
            "updatedAt": .number(entry.updatedAt.timeIntervalSince1970),
        ]
        if let expiresAt = entry.expiresAt { object["expiresAt"] = .number(expiresAt.timeIntervalSince1970) }
        return .object(object)
    }

    private static func line(_ value: JSONValue) -> Data {
        guard var data = try? LedgeJSON.encoder().encode(value) else { return fallbackLine }
        data.append(0x0A)
        return data
    }
}
