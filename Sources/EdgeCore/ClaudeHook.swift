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
    public var source: String?

    public init(
        sessionID: String, cwd: String? = nil, eventName: String, toolName: String? = nil,
        notificationType: String? = nil, message: String? = nil, sessionTitle: String? = nil, source: String? = nil
    ) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.eventName = eventName
        self.toolName = toolName
        self.notificationType = notificationType
        self.message = message
        self.sessionTitle = sessionTitle
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case sessionID = "session_id", cwd, eventName = "hook_event_name", toolName = "tool_name"
        case notificationType = "notification_type", message, sessionTitle = "session_title", source
    }

    // The cuts apply to every decode, so an event that arrives on the socket has the same bounds as one from a payload.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func optional(_ key: CodingKeys, _ limit: Int) -> String? {
            (try? container.decodeIfPresent(String.self, forKey: key)).map { BoundedText.cut($0, max: limit) }
        }
        func required(_ key: CodingKeys) throws -> String {
            // One character of many combining scalars can pass the byte bound, so the cut can give "".
            let text = BoundedText.cut(try container.decode(String.self, forKey: key), max: 200)
            guard !text.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "empty")
            }
            return text
        }
        sessionID = try required(.sessionID)
        eventName = try required(.eventName)
        cwd = optional(.cwd, 1024)
        toolName = optional(.toolName, 300)
        notificationType = optional(.notificationType, 300)
        message = optional(.message, 300)
        sessionTitle = optional(.sessionTitle, 300)
        source = optional(.source, 300)
    }

    /// Decodes only the eight fields above, straight from the bytes of a full hook payload. nil if the bytes are
    /// not a JSON object, or `session_id` or `hook_event_name` is absent, not a string, or empty after the cut.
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
    /// The name of the tmux session that held the pane at the last event that had one.
    public var tmux: String?

    public init(
        sessionId: String, cwd: String? = nil, project: String, title: String? = nil, state: ClaudeSessionState,
        since: Date, at: Date, message: String? = nil, pendingTool: String? = nil, terminal: String? = nil,
        tmux: String? = nil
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
        self.tmux = tmux
    }

    /// False for the bundle identifier of the dashboard itself: a forged row, or a session that a `shell` button
    /// started, could else make a tap bring the dashboard to the front. `ownBundleID` is nil when the app has none.
    public static func mayActivate(terminal: String, ownBundleID: String?) -> Bool {
        // No regard to case, so that the system lookup cannot match a case form that this rule lets through.
        guard let ownBundleID else { return true }
        return terminal.caseInsensitiveCompare(ownBundleID) != .orderedSame
    }

    /// A tmux session name is 1 to 64 characters with no control, format or separator characters. The byte bound
    /// stops one character of many combining scalars.
    public static func isValidTmuxName(_ value: String) -> Bool {
        guard (1...64).contains(value.count), value.utf8.count <= 256 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
            default: true
            }
        }
    }

    /// The name in the output of `tmux display-message -p`: one line, with the final newline removed and a long name cut to 64 characters.
    public static func tmuxName(fromOutput output: String) -> String? {
        let line = output.hasSuffix("\n") ? String(output.dropLast()) : output
        let name = BoundedText.cut(line, max: 64)
        return isValidTmuxName(name) ? name : nil
    }

    /// The text of a row: `[tmux] project`, or `project` when the tmux name is absent or not valid.
    public static func displayName(project: String, tmux: String?) -> String {
        guard let tmux, isValidTmuxName(tmux) else { return project }
        return "[\(tmux)] \(project)"
    }

    /// A terminal is a bundle identifier: 1 to 255 characters of `A-Za-z0-9.-`. These are ASCII, so the
    /// bound is also a byte bound.
    public static func isValidTerminal(_ value: String) -> Bool {
        (1...255).contains(value.utf8.count) && value.unicodeScalars.allSatisfy { scalar in
            (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z") || (scalar >= "0" && scalar <= "9")
                || scalar == "." || scalar == "-"
        }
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
            // Compaction runs in the middle of a turn; any other start is a new process with no open dialog.
            return event.source == "compact" ? .keep : .set(.idle)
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
        case "SessionStart":
            return event.source != "compact"
        case "PostToolUse", "PostToolUseFailure", "PermissionDenied":
            return session.pendingTool == nil || event.toolName == session.pendingTool
        default:
            return false
        }
    }

    public static func apply(_ event: ClaudeHookEvent, at: Date, terminal: String?, tmux: String? = nil, to stored: ClaudeSession?) -> Outcome {
        // Two ids can share one topic: the row of the other id counts as absent, and this id cannot delete it.
        let ownsRow = stored.map { $0.sessionId == event.sessionID } ?? true
        let current = ownsRow ? stored : nil
        if let current, at < current.at { return .ignore }
        if event.eventName == "SessionEnd" { return ownsRow ? .delete : .ignore }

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
            if replacesPendingTool || session.state != .needsYou {
                // The message of an earlier notification belongs to the old tool.
                if session.pendingTool != tool { session.message = nil }
                session.pendingTool = tool
            }
            if setsMessage { session.message = message }
            session.state = .needsYou
        }
        if session.state != current?.state { session.since = at }
        session.at = at
        if session.state != .needsYou {
            session.pendingTool = nil
            session.message = nil
        }

        if let cwd = event.cwd, !cwd.isEmpty {
            // The first folder names the row, so a move into a worktree or subfolder keeps the name.
            if session.cwd == nil { session.project = project(for: cwd) }
            session.cwd = cwd
        }
        if let title = event.sessionTitle { session.title = title }
        if let terminal { session.terminal = terminal }
        if let tmux { session.tmux = tmux }
        return .publish(session)
    }

    /// The last path component of the folder, or `session` when it has none.
    private static func project(for cwd: String) -> String {
        cwd.split(separator: "/").last.map(String.init) ?? "session"
    }
}
