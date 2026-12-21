import Foundation

public struct SessionPetState: Sendable {
    public static let pattern = TopicPattern.prefix("claude.session.")
    public let states: [ClaudeSessionState]
    public let terminal: String?

    public init(entries: [StateEntry]) {
        var states: [ClaudeSessionState] = []
        var target: (since: Date, topic: String, terminal: String?)?
        for entry in entries where Self.pattern.matches(entry.topic) {
            guard let session = try? entry.value.decode(ClaudeSession.self) else { continue }
            states.append(session.state)
            guard session.state == .needsYou else { continue }
            if let target, session.since < target.since
                || (session.since == target.since && entry.topic.name >= target.topic) { continue }
            target = (session.since, entry.topic.name, session.terminal)
        }
        self.states = states
        // A bad terminal on the latest request must not send a tap to an older session.
        self.terminal = target?.terminal.flatMap { ClaudeSession.isValidTerminal($0) ? $0 : nil }
    }
}
