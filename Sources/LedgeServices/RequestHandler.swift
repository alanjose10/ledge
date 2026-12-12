import LedgeCore
import Foundation

/// Answers the requests of one socket connection. The socket server calls it from a Swift task.
public protocol RequestHandling: Sendable {
    /// Never called with `.subscribe`; the server calls `subscribe(pattern:)` for it.
    func handle(_ request: Request) async -> Reply
    func subscribe(pattern: String) async -> Result<AsyncStream<StateChange>, ProtocolError>
}

/// Maps requests to the state store, the action runner, the reload closure and the Claude Code session service.
/// Failure messages are fixed texts: they never hold a topic, a value or a field of an action.
public struct LedgeRequestHandler: RequestHandling {
    private let store: StateStore
    private let runner: ActionRunner
    private let reload: @Sendable () -> Void
    private let claude: ClaudeSessionService
    private let layoutProblems: @Sendable () async -> [LayoutProblem]

    /// With no `layoutProblems`, the handler reports that no layout is loaded.
    public init(
        store: StateStore, runner: ActionRunner, reload: @escaping @Sendable () -> Void, claude: ClaudeSessionService,
        layoutProblems: @escaping @Sendable () async -> [LayoutProblem] = { [LayoutProblem(code: .notLoaded)] }
    ) {
        self.store = store
        self.runner = runner
        self.reload = reload
        self.claude = claude
        self.layoutProblems = layoutProblems
    }

    public func handle(_ request: Request) async -> Reply {
        switch request {
        case .ping:
            return .version(LedgeProtocol.version)
        case .publish(let name, let value, let ttl):
            switch writableTopic(name, deleting: false) {
            case .failure(let error): return .failure(error)
            case .success(let topic):
                do {
                    try await store.publish(topic, value, ttl: ttl)
                    return .ok
                } catch let error as StateError {
                    return .failure(Self.protocolError(for: error))
                } catch {
                    // The store encodes the value to check its size; a NaN number fails here.
                    return Self.failure(.badRequest, "bad value")
                }
            }
        case .delete(let name):
            switch writableTopic(name, deleting: true) {
            case .failure(let error): return .failure(error)
            case .success(let topic):
                return await store.delete(topic) ? .ok : Self.failure(.notFound, "topic not found")
            }
        case .get(let name):
            guard let topic = Topic(name) else { return Self.failure(.invalidTopic, "invalid topic") }
            if StateStore.isPrivate(topic) { return Self.failure(.forbidden, "private topic") }
            guard let entry = await store.get(topic) else { return Self.failure(.notFound, "topic not found") }
            return .entry(entry)
        case .list(let prefix):
            return .entries(await store.list(prefix: prefix, includePrivate: false))
        case .subscribe:
            return Self.failure(.badRequest, "subscribe needs a stream")
        case .action(let value):
            guard let action = try? value.decode(Action.self) else { return Self.failure(.badRequest, "bad action") }
            switch await runner.run(action, origin: .socket) {
            case .success: return .ok
            case .failure(.forbidden): return Self.failure(.forbidden, "action not allowed from the socket")
            case .failure: return Self.failure(.actionFailed, "action failed")
            }
        case .reload:
            reload()
            return .ok
        case .layoutProblems:
            return .problems(await layoutProblems())
        case .claudeHook(let event, let at, let terminal, let tmux):
            // A hook has no use for an error, so every outcome is ok.
            await claude.handle(event, at: at, terminal: terminal, tmux: tmux)
            return .ok
        }
    }

    public func subscribe(pattern: String) async -> Result<AsyncStream<StateChange>, ProtocolError> {
        guard let pattern = TopicPattern(pattern) else {
            return .failure(ProtocolError(code: .invalidTopic, message: "invalid pattern"))
        }
        if StateStore.isPrivate(pattern) {
            return .failure(ProtocolError(code: .forbidden, message: "private topic"))
        }
        return .success(await store.subscribe(pattern, includePrivate: false))
    }

    private func writableTopic(_ name: String, deleting: Bool) -> Result<Topic, ProtocolError> {
        guard let topic = Topic(name) else {
            return .failure(ProtocolError(code: .invalidTopic, message: "invalid topic"))
        }
        if StateStore.isPrivate(topic) {
            return .failure(ProtocolError(code: .forbidden, message: "private topic"))
        }
        if name == "core" || name.hasPrefix("core.") {
            return .failure(ProtocolError(code: .reservedTopic, message: "core topics are read-only"))
        }
        // Only `claude-hook` writes these topics, so a forged row cannot hide a real session. A delete of a session
        // row is allowed: a crash of Claude Code sends no SessionEnd, and the person must be able to remove the row.
        // `Topic` refuses an empty segment, so the prefix means at least one more segment.
        if deleting, name.hasPrefix("claude.session.") { return .success(topic) }
        if name == "claude" || name.hasPrefix("claude.") {
            return .failure(ProtocolError(code: .reservedTopic, message: "claude topics are read-only"))
        }
        for host in ["weather", "timer"] where name == host || name.hasPrefix(host + ".") {
            return .failure(ProtocolError(code: .reservedTopic, message: "\(host) topics are read-only"))
        }
        return .success(topic)
    }

    private static func protocolError(for error: StateError) -> ProtocolError {
        switch error {
        case .tooLarge: ProtocolError(code: .tooLarge, message: "value too large")
        case .tooManyTopics: ProtocolError(code: .tooLarge, message: "too many topics")
        case .invalidTTL: ProtocolError(code: .badRequest, message: "bad ttl")
        }
    }

    private static func failure(_ code: ErrorCode, _ message: String) -> Reply {
        .failure(ProtocolError(code: code, message: message))
    }
}
