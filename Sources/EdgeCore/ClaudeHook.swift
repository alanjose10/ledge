import Foundation

/// The fields of a Claude Code hook payload that the dashboard uses. All other fields are dropped.
public struct ClaudeHookEvent: Sendable, Equatable, Codable {
    public var sessionID: String
    public var cwd: String?
    public var eventName: String
    public var toolName: String?
    public var notificationType: String?
    public var message: String?
    public var sessionTitle: String?
    public var agentID: String?

    public init(
        sessionID: String, cwd: String? = nil, eventName: String, toolName: String? = nil,
        notificationType: String? = nil, message: String? = nil, sessionTitle: String? = nil, agentID: String? = nil
    ) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.eventName = eventName
        self.toolName = toolName
        self.notificationType = notificationType
        self.message = message
        self.sessionTitle = sessionTitle
        self.agentID = agentID
    }

    private enum CodingKeys: String, CodingKey {
        case sessionID = "session_id", cwd, eventName = "hook_event_name", toolName = "tool_name"
        case notificationType = "notification_type", message, sessionTitle = "session_title", agentID = "agent_id"
    }

    // The cuts apply to every decode, so an event that arrives on the socket has the same bounds as one from a payload.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func optional(_ key: CodingKeys, _ limit: Int) -> String? {
            (try? container.decodeIfPresent(String.self, forKey: key)).map { String($0.prefix(limit)) }
        }
        sessionID = String(try container.decode(String.self, forKey: .sessionID).prefix(200))
        eventName = String(try container.decode(String.self, forKey: .eventName).prefix(200))
        cwd = optional(.cwd, 1024)
        toolName = optional(.toolName, 300)
        notificationType = optional(.notificationType, 300)
        message = optional(.message, 300)
        sessionTitle = optional(.sessionTitle, 300)
        agentID = optional(.agentID, 300)
    }

    /// Decodes only the eight fields above, straight from the bytes of a full hook payload. nil if the bytes are
    /// not a JSON object, or `session_id` or `hook_event_name` is absent or not a string.
    ///
    /// No `JSONValue` is made: the keyed decode skips the other fields with no recursion in our code, so a deep
    /// `tool_input` cannot overflow the stack.
    public static func extract(from payload: Data) -> ClaudeHookEvent? {
        guard JSONDepth.maximum(in: payload) != Int.max else { return nil }
        return try? JSONDecoder().decode(ClaudeHookEvent.self, from: payload)
    }
}

public enum ClaudeSessionState: String, Sendable, Codable, CaseIterable {
    case needsYou = "needs-you", working, done, idle
}

/// The value of one `claude.session.<id>` topic.
public struct ClaudeSession: Sendable, Equatable, Codable {
    public var sessionId: String
    public var cwd: String?
    public var project: String
    public var title: String?
    public var state: ClaudeSessionState
    public var since: Date
    public var at: Date
    public var message: String?
    public var pendingTool: String?
    public var terminal: String?

    public init(
        sessionId: String, cwd: String? = nil, project: String, title: String? = nil, state: ClaudeSessionState,
        since: Date, at: Date, message: String? = nil, pendingTool: String? = nil, terminal: String? = nil
    ) {
        self.sessionId = sessionId
        self.cwd = cwd
        self.project = project
        self.title = title
        self.state = state
        self.since = since
        self.at = at
        self.message = message
        self.pendingTool = pendingTool
        self.terminal = terminal
    }
}

/// Turns a sequence of hook events into the state of one session.
public enum ClaudeSessionMapper {
    public enum Outcome: Sendable, Equatable { case publish(ClaudeSession), delete, ignore }

    public static let ttl: TimeInterval = 21_600

    private static let needsYouNotifications: Set<String> = [
        "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
    ]

    public static func topic(forSessionID id: String) -> Topic? {
        let name = String(id.lowercased().map { character -> Character in
            let allowed = character.unicodeScalars.count == 1 && character.unicodeScalars.allSatisfy { scalar in
                (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "_" || scalar == "-"
            }
            return allowed ? character : "-"
        })
        guard (1...100).contains(name.count) else { return nil }
        return Topic("claude.session." + name)
    }

    /// The change that the state table gives, before the clear rule.
    private enum Change {
        case keep
        case set(ClaudeSessionState)
        /// Without `replacesPendingTool`, a session already in needs-you keeps its pending tool.
        case needsYou(pendingTool: String?, replacesPendingTool: Bool, message: String?, setsMessage: Bool)
    }

    private static func change(for event: ClaudeHookEvent, from state: ClaudeSessionState?) -> Change {
        switch event.eventName {
        case "SessionStart":
            return .set(.idle)
        case "UserPromptSubmit":
            return .set(.working)
        case "PreToolUse":
            // A PreToolUse can arrive after the PermissionRequest of the same tool, so it never changes needs-you.
            if state == .needsYou { return .keep }
            if event.toolName == "AskUserQuestion" {
                return .needsYou(pendingTool: event.toolName, replacesPendingTool: true, message: nil, setsMessage: false)
            }
            return .set(.working)
        case "PermissionRequest":
            return .needsYou(pendingTool: event.toolName, replacesPendingTool: true, message: nil, setsMessage: false)
        case "Elicitation":
            return .needsYou(pendingTool: nil, replacesPendingTool: false, message: nil, setsMessage: false)
        case "Notification":
            guard let type = event.notificationType, needsYouNotifications.contains(type) else { return .keep }
            return .needsYou(pendingTool: nil, replacesPendingTool: false, message: event.message, setsMessage: true)
        case "PostToolUse", "PostToolUseFailure", "PermissionDenied", "ElicitationResult":
            return .set(.working)
        case "Stop", "StopFailure":
            return .set(.done)
        default:
            return .keep
        }
    }

    /// Whether the event may move a session out of needs-you.
    private static func clears(_ session: ClaudeSession, _ event: ClaudeHookEvent) -> Bool {
        switch event.eventName {
        case "UserPromptSubmit", "Stop", "StopFailure", "SessionEnd", "ElicitationResult":
            return true
        case "PostToolUse", "PostToolUseFailure", "PermissionDenied":
            return session.pendingTool == nil || event.toolName == session.pendingTool
        default:
            return false
        }
    }

    public static func apply(_ event: ClaudeHookEvent, at: Date, terminal: String?, to current: ClaudeSession?) -> Outcome {
        if let current, at < current.at { return .ignore }
        if event.eventName == "SessionEnd" { return .delete }

        var change = change(for: event, from: current?.state)
        if let current, current.state == .needsYou, case .set = change, !clears(current, event) {
            change = .keep
        }
        if current == nil, case .keep = change, event.eventName == "Notification" { return .ignore }

        var session = current ?? ClaudeSession(sessionId: event.sessionID, project: "session", state: .working, since: at, at: at)
        switch change {
        case .keep:
            break
        case .set(let state):
            session.state = state
        case .needsYou(let tool, let replacesPendingTool, let message, let setsMessage):
            if replacesPendingTool || session.state != .needsYou { session.pendingTool = tool }
            if setsMessage { session.message = message }
            session.state = .needsYou
        }
        if session.state != current?.state { session.since = at }
        session.at = at
        if session.state != .needsYou {
            session.pendingTool = nil
            session.message = nil
        }

        session.sessionId = event.sessionID
        if let cwd = event.cwd, !cwd.isEmpty {
            session.cwd = cwd
            session.project = project(for: cwd)
        }
        if let title = event.sessionTitle { session.title = title }
        if let terminal { session.terminal = terminal }
        return .publish(session)
    }

    /// The last path component of the folder, or `session` when it has none.
    private static func project(for cwd: String) -> String {
        cwd.split(separator: "/").last.map(String.init) ?? "session"
    }
}
