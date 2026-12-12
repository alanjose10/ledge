import Foundation
import Testing
@testable import LedgeCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func t(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

/// An event for the session `S1` in `/Users/x/code/proj`.
private func ev(_ name: String, tool: String? = nil, type: String? = nil, message: String? = nil) -> ClaudeHookEvent {
    ClaudeHookEvent(sessionID: "S1", cwd: "/Users/x/code/proj", eventName: name, toolName: tool, notificationType: type, message: message)
}

private func stored(_ state: ClaudeSessionState, pendingTool: String? = nil, message: String? = nil, at seconds: Double = 0) -> ClaudeSession {
    ClaudeSession(sessionId: "S1", cwd: "/Users/x/code/proj", project: "proj", state: state, since: t(seconds), at: t(seconds), message: message, pendingTool: pendingTool)
}

private struct NotPublished: Error { let outcome: ClaudeSessionMapper.Outcome }

/// Applies the event at `t0 + seconds` and fails the test unless the outcome is `.publish`.
private func apply(_ event: ClaudeHookEvent, _ seconds: Double, terminal: String? = nil, tmux: String? = nil, to current: ClaudeSession?) throws -> ClaudeSession {
    let outcome = ClaudeSessionMapper.apply(event, at: t(seconds), terminal: terminal, tmux: tmux, to: current)
    guard case .publish(let session) = outcome else { throw NotPublished(outcome: outcome) }
    return session
}

private func payload(_ text: String) -> Data { Data(text.utf8) }

private func keys(of event: ClaudeHookEvent) throws -> Set<String> {
    let value = try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(event))
    guard case .object(let members) = value else { return [] }
    return Set(members.keys)
}

@Suite struct ClaudeSessionMapperTests {
    // Checks that extract keeps the known fields only, cuts long text, refuses bad input and survives a deep payload.
    @Test func extractKeepsOnlyKnownFields() async throws {
        let full = #"{"session_id":"abc","cwd":"/Users/x/code/proj","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"secret"},"prompt":"secret","transcript_path":"/Users/x/t.jsonl"}"#
        let event = try #require(ClaudeHookEvent.extract(from: payload(full)))
        #expect(event == ClaudeHookEvent(sessionID: "abc", cwd: "/Users/x/code/proj", eventName: "PreToolUse", toolName: "Bash"))
        #expect(try keys(of: event) == ["session_id", "cwd", "hook_event_name", "tool_name"])

        // The two necessary fields must be present and be strings.
        #expect(ClaudeHookEvent.extract(from: payload(#"{"hook_event_name":"Stop"}"#)) == nil)
        #expect(ClaudeHookEvent.extract(from: payload(#"{"session_id":5,"hook_event_name":"Stop"}"#)) == nil)
        #expect(ClaudeHookEvent.extract(from: payload(#"{"session_id":"a"}"#)) == nil)

        // An optional field with a wrong type is absent; the event stays.
        let wrongType = try #require(ClaudeHookEvent.extract(from: payload(#"{"session_id":"a","hook_event_name":"Stop","cwd":7,"message":["x"]}"#)))
        #expect(wrongType == ClaudeHookEvent(sessionID: "a", eventName: "Stop"))

        // Long text is cut to its bound.
        let long = String(repeating: "m", count: 500)
        let cut = try #require(ClaudeHookEvent.extract(from: payload(#"{"session_id":"a","hook_event_name":"Notification","message":""# + long + #""}"#)))
        #expect(cut.message == String(repeating: "m", count: 300))
        let longID = String(repeating: "s", count: 250)
        let longCwd = "/" + String(repeating: "c", count: 2000)
        let bounds = try #require(ClaudeHookEvent.extract(from: payload(#"{"session_id":""# + longID + #"","hook_event_name":"Stop","cwd":""# + longCwd + #""}"#)))
        #expect(bounds.sessionID.count == 200)
        #expect(bounds.cwd?.count == 1024)

        // Bytes that are not a JSON object, or not UTF-8, give nil.
        #expect(ClaudeHookEvent.extract(from: payload("[]")) == nil)
        #expect(ClaudeHookEvent.extract(from: payload("nope")) == nil)
        #expect(ClaudeHookEvent.extract(from: payload("")) == nil)
        let utf16 = try #require(#"{"session_id":"a","hook_event_name":"Stop"}"#.data(using: .utf16LittleEndian))
        #expect(ClaudeHookEvent.extract(from: utf16) == nil)

        // A tool_input nested 400 deep, decoded on a pool thread with a small stack, gives the event.
        let deep = #"{"session_id":"a","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":"#
            + String(repeating: #"{"k":"#, count: 399) + "1" + String(repeating: "}", count: 399) + "}"
        let deepEvent = await Task.detached { ClaudeHookEvent.extract(from: Data(deep.utf8)) }.value
        #expect(deepEvent == ClaudeHookEvent(sessionID: "a", eventName: "PreToolUse", toolName: "Bash"))
    }

    // Checks that an event has the eight fields only: a payload with agent_id gives no such key.
    @Test func eventHasEightFields() throws {
        let full = #"{"session_id":"a","hook_event_name":"Notification","cwd":"/p","session_title":"T","tool_name":"Bash","#
            + #""notification_type":"idle_prompt","message":"m","source":"startup","agent_id":"agent-1","agent_type":"x"}"#
        let event = try #require(ClaudeHookEvent.extract(from: payload(full)))
        #expect(try keys(of: event) == [
            "session_id", "hook_event_name", "cwd", "session_title", "tool_name", "notification_type", "message", "source",
        ])
    }

    // Checks that an empty session_id or hook_event_name, also one that the cut makes empty, fails the decode.
    @Test func emptyRequiredFieldsFail() throws {
        // One character of more than 800 UTF-8 bytes: the cut to 200 characters and 800 bytes gives "".
        let heavy = "e" + String(repeating: "\u{301}", count: 500)
        #expect(BoundedText.cut(heavy, max: 200).isEmpty)
        for (id, name) in [("", "Stop"), ("a", ""), (heavy, "Stop"), ("a", heavy)] {
            let text = #"{"session_id":""# + id + #"","hook_event_name":""# + name + #""}"#
            #expect(ClaudeHookEvent.extract(from: payload(text)) == nil)
            #expect((try? JSONDecoder().decode(ClaudeHookEvent.self, from: payload(text))) == nil)
        }
        // The socket path decodes the same type, so it refuses an empty field too.
        let line = Data(#"{"op":"claude-hook","event":{"session_id":"","hook_event_name":"Stop"},"at":1}"#.utf8)
        guard case .failure(let error) = WireCodec.decodeRequest(line) else {
            Issue.record("an empty session_id decoded")
            return
        }
        #expect(error.code == .badRequest)
    }

    // Checks that a session row never activates the dashboard itself, and that other apps stay allowed.
    @Test func mayActivateRefusesOwnApp() {
        let own = "io.github.alanjose10.EdgeDashboard"
        #expect(!ClaudeSession.mayActivate(terminal: own, ownBundleID: own))
        // Bundle identifiers compare with no regard to case.
        #expect(!ClaudeSession.mayActivate(terminal: own.uppercased(), ownBundleID: own))
        #expect(ClaudeSession.mayActivate(terminal: "com.apple.Terminal", ownBundleID: own))
        #expect(ClaudeSession.mayActivate(terminal: "com.apple.Terminal", ownBundleID: nil))
    }

    // Checks the topic name rules: lower case, other characters become "-", 1 to 100 characters.
    @Test func topicNames() {
        #expect(ClaudeSessionMapper.topic(forSessionID: "3F9A-b1")?.name == "claude.session.3f9a-b1")
        #expect(ClaudeSessionMapper.topic(forSessionID: "a b/c")?.name == "claude.session.a-b-c")
        #expect(ClaudeSessionMapper.topic(forSessionID: "") == nil)
        #expect(ClaudeSessionMapper.topic(forSessionID: String(repeating: "a", count: 101)) == nil)
        #expect(ClaudeSessionMapper.topic(forSessionID: String(repeating: "a", count: 100)) != nil)
    }

    // Checks a plain session from start to end.
    @Test func lifecycle() throws {
        let started = try apply(ev("SessionStart"), 0, to: nil)
        #expect(started.state == .idle)
        #expect(started.project == "proj")
        #expect(started.since == t0)
        #expect(started.at == t0)

        let prompted = try apply(ev("UserPromptSubmit"), 1, to: started)
        #expect(prompted.state == .working)
        #expect(prompted.since == t(1))

        let tool = try apply(ev("PreToolUse", tool: "Bash"), 2, to: prompted)
        #expect(tool.state == .working)
        #expect(tool.since == t(1))
        #expect(tool.at == t(2))

        let stopped = try apply(ev("Stop"), 3, to: tool)
        #expect(stopped.state == .done)
        #expect(stopped.since == t(3))

        #expect(ClaudeSessionMapper.apply(ev("SessionEnd"), at: t(4), terminal: nil, to: stopped) == .delete)
    }

    // Checks that a permission request holds needs-you until the result of the same tool.
    @Test func permissionFlow() throws {
        let asked = try apply(ev("PermissionRequest", tool: "Bash"), 1, to: stored(.working))
        #expect(asked.state == .needsYou)
        #expect(asked.pendingTool == "Bash")
        #expect(asked.since == t(1))

        let notified = try apply(ev("Notification", type: "permission_prompt", message: "Claude needs your permission"), 2, to: asked)
        #expect(notified.state == .needsYou)
        #expect(notified.message == "Claude needs your permission")
        #expect(notified.pendingTool == "Bash")
        #expect(notified.since == t(1))

        let otherResult = try apply(ev("PostToolUse", tool: "Read"), 3, to: notified)
        #expect(otherResult.state == .needsYou)
        #expect(otherResult.pendingTool == "Bash")
        #expect(otherResult.message == "Claude needs your permission")
        let otherStart = try apply(ev("PreToolUse", tool: "Read"), 4, to: otherResult)
        #expect(otherStart.state == .needsYou)
        let sameStart = try apply(ev("PreToolUse", tool: "Bash"), 5, to: otherStart)
        #expect(sameStart.state == .needsYou)
        #expect(sameStart.since == t(1))

        let result = try apply(ev("PostToolUse", tool: "Bash"), 6, to: sameStart)
        #expect(result.state == .working)
        #expect(result.message == nil)
        #expect(result.pendingTool == nil)
        #expect(result.since == t(6))

        // A permission request for a different tool while in needs-you replaces the pending tool and clears the old message.
        let replaced = try apply(ev("PermissionRequest", tool: "Write"), 7, to: notified)
        #expect(replaced.state == .needsYou)
        #expect(replaced.pendingTool == "Write")
        #expect(replaced.message == nil)
        #expect(replaced.since == t(1))

        // A permission request again for the same tool keeps the message.
        let repeated = try apply(ev("PermissionRequest", tool: "Bash"), 7, to: notified)
        #expect(repeated.pendingTool == "Bash")
        #expect(repeated.message == "Claude needs your permission")
    }

    // Checks that a failed result of the pending tool clears needs-you.
    @Test func toolFailureClears() throws {
        let failed = try apply(ev("PostToolUseFailure", tool: "Bash"), 1, to: stored(.needsYou, pendingTool: "Bash", message: "Allow?"))
        #expect(failed.state == .working)
        #expect(failed.pendingTool == nil)
        #expect(failed.message == nil)
    }

    // Checks SessionStart: compact keeps the state; every other source, or none, gives idle and leaves needs-you.
    @Test func sessionStartSources() throws {
        var compact = ev("SessionStart")
        compact.source = "compact"
        let working = try apply(compact, 3, to: stored(.working))
        #expect(working.state == .working)
        #expect(working.since == t0)
        #expect(working.at == t(3))
        let waiting = try apply(compact, 3, to: stored(.needsYou, pendingTool: "Bash", message: "Allow?"))
        #expect(waiting.state == .needsYou)
        #expect(waiting.pendingTool == "Bash")
        #expect(waiting.message == "Allow?")
        #expect(try apply(compact, 3, to: nil).state == .working)

        var resume = ev("SessionStart")
        resume.source = "resume"
        for event in [resume, ev("SessionStart")] {
            let idle = try apply(event, 3, to: stored(.needsYou, pendingTool: "Bash", message: "Allow?"))
            #expect(idle.state == .idle)
            #expect(idle.since == t(3))
            #expect(idle.pendingTool == nil)
            #expect(idle.message == nil)
        }

        var startup = ev("SessionStart")
        startup.source = "startup"
        #expect(try apply(startup, 3, to: nil).state == .idle)
    }

    // Checks that a stored session with another id is replaced, and that its row cannot be deleted by the other id.
    @Test func otherSessionOnSameTopicIsReplaced() throws {
        var other = stored(.needsYou, pendingTool: "Bash", message: "Allow?", at: 5)
        other.sessionId = "s1"
        other.title = "Old"
        other.terminal = "com.example.term"
        let replaced = try apply(ev("PostToolUse", tool: "Read"), 4, to: other)
        #expect(replaced == ClaudeSession(sessionId: "S1", cwd: "/Users/x/code/proj", project: "proj", state: .working, since: t(4), at: t(4)))
        #expect(ClaudeSessionMapper.apply(ev("SessionEnd"), at: t(6), terminal: nil, to: other) == .ignore)
        #expect(ClaudeSessionMapper.apply(ev("Notification", type: "idle_prompt"), at: t(6), terminal: nil, to: other) == .ignore)
    }

    // Checks that a cut keeps whole characters and at most four bytes for each allowed character.
    @Test func cutsBoundCharactersAndBytes() throws {
        let heavy = Character("a" + String(repeating: "\u{301}", count: 50))
        let text = String(repeating: heavy, count: 300)
        let line = #"{"session_id":"a","hook_event_name":"Notification","message":""# + text + #""}"#
        let message = try #require(ClaudeHookEvent.extract(from: Data(line.utf8))?.message)
        #expect(message.utf8.count <= 1200)
        #expect(message.utf8.count > 1200 - 101)
        #expect(message.allSatisfy { $0 == heavy })
        #expect(String(data: Data(message.utf8), encoding: .utf8) == message)
    }

    // Checks that a classifier denial clears needs-you only for the pending tool.
    @Test func classifierDenialClears() throws {
        let waiting = stored(.needsYou, pendingTool: "Bash")
        #expect(try apply(ev("PermissionDenied", tool: "Bash"), 1, to: waiting).state == .working)
        let other = try apply(ev("PermissionDenied", tool: "Read"), 1, to: waiting)
        #expect(other.state == .needsYou)
        #expect(other.pendingTool == "Bash")
    }

    // Checks that AskUserQuestion during needs-you keeps the pending tool.
    @Test func askUserQuestionDoesNotReplacePendingTool() throws {
        let session = try apply(ev("PreToolUse", tool: "AskUserQuestion"), 1, to: stored(.needsYou, pendingTool: "Bash"))
        #expect(session.state == .needsYou)
        #expect(session.pendingTool == "Bash")
    }

    // Checks that each recorded payload decodes and maps to the state of the table from a working session.
    @Test func recordedPayloadsMap() throws {
        let expected: [String: ClaudeSessionState?] = [
            "SessionStart": .idle, "UserPromptSubmit": .working, "PreToolUse": .working,
            "PermissionRequest": .needsYou, "PermissionDenied": .working, "PostToolUse": .working,
            "PostToolUseFailure": .working, "Notification": .needsYou, "Elicitation": .needsYou,
            "ElicitationResult": .working, "Stop": .done, "StopFailure": .done, "SessionEnd": nil,
        ]
        for (name, state) in expected {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/hooks"), "\(name)")
            let event = try #require(ClaudeHookEvent.extract(from: Data(contentsOf: url)), "\(name)")
            #expect(event.eventName == name)
            #expect(event.cwd == "/Users/example/code/proj", "\(name)")
            // The PostToolUseFailure payload comes from a subagent; its agent_id is dropped, and it follows the same table.
            #expect(try !keys(of: event).contains("agent_id"), "\(name)")
            #expect((event.source == "startup") == (name == "SessionStart"), "\(name)")
            var working = stored(.working)
            working.sessionId = event.sessionID
            let outcome = ClaudeSessionMapper.apply(event, at: t(1), terminal: nil, to: working)
            if let state {
                guard case .publish(let session) = outcome else {
                    Issue.record("\(name): expected .publish, got \(outcome)")
                    continue
                }
                #expect(session.state == state, "\(name)")
            } else {
                #expect(outcome == .delete, "\(name)")
            }
        }
    }

    // Checks that needs-you with no pending tool clears on the result of any tool.
    @Test func notificationWithoutPendingToolClearsOnAnyToolResult() throws {
        let waiting = try apply(ev("Notification", type: "agent_needs_input", message: "Input needed"), 1, to: stored(.working))
        #expect(waiting.state == .needsYou)
        #expect(waiting.pendingTool == nil)
        #expect(try apply(ev("PostToolUse", tool: "Read"), 2, to: waiting).state == .working)
    }

    // Checks that AskUserQuestion sets needs-you and its result clears it.
    @Test func askUserQuestion() throws {
        let asked = try apply(ev("PreToolUse", tool: "AskUserQuestion"), 1, to: stored(.working))
        #expect(asked.state == .needsYou)
        #expect(asked.pendingTool == "AskUserQuestion")
        let answered = try apply(ev("PostToolUse", tool: "AskUserQuestion"), 2, to: asked)
        #expect(answered.state == .working)
        #expect(answered.pendingTool == nil)
    }

    // Checks that an elicitation sets needs-you and its result clears it.
    @Test func elicitation() throws {
        let asked = try apply(ev("Elicitation"), 1, to: stored(.working))
        #expect(asked.state == .needsYou)
        #expect(asked.pendingTool == nil)
        #expect(try apply(ev("ElicitationResult"), 2, to: asked).state == .working)

        // An elicitation while in needs-you keeps the pending tool.
        let kept = try apply(ev("Elicitation"), 1, to: stored(.needsYou, pendingTool: "Bash"))
        #expect(kept.state == .needsYou)
        #expect(kept.pendingTool == "Bash")
    }

    // Checks that an idle prompt does not change a done session but starts its TTL again.
    @Test func idlePromptDoesNotChangeDone() throws {
        let session = try apply(ev("Notification", type: "idle_prompt", message: "Waiting"), 5, to: stored(.done))
        #expect(session.state == .done)
        #expect(session.since == t0)
        #expect(session.at == t(5))
        #expect(session.message == nil)
    }

    // Checks that Stop and UserPromptSubmit end needs-you.
    @Test func stopEndsNeedsYou() throws {
        let waiting = stored(.needsYou, pendingTool: "Bash", message: "Claude needs your permission")
        let stopped = try apply(ev("Stop"), 1, to: waiting)
        #expect(stopped.state == .done)
        #expect(stopped.message == nil)
        #expect(stopped.pendingTool == nil)
        #expect(try apply(ev("UserPromptSubmit"), 1, to: waiting).state == .working)
    }

    // Checks that an event older than the stored one is ignored and an event at the same time is applied.
    @Test func olderEventIsIgnored() throws {
        let done = stored(.done, at: 5)
        #expect(ClaudeSessionMapper.apply(ev("PreToolUse", tool: "Bash"), at: t(4), terminal: nil, to: done) == .ignore)
        let same = try apply(ev("PreToolUse", tool: "Bash"), 5, to: done)
        #expect(same.state == .working)
        #expect(same.since == t(5))
    }

    // Checks the outcome for a session that is not stored yet.
    @Test func unknownSessionIsCreated() throws {
        let created = try apply(ev("PostToolUse", tool: "Read"), 1, to: nil)
        #expect(created.state == .working)
        #expect(created.since == t(1))
        #expect(created.sessionId == "S1")
        #expect(ClaudeSessionMapper.apply(ev("Notification", type: "idle_prompt"), at: t(1), terminal: nil, to: nil) == .ignore)
        #expect(ClaudeSessionMapper.apply(ev("SessionEnd"), at: t(1), terminal: nil, to: nil) == .delete)
        let waiting = try apply(ev("Notification", type: "permission_prompt", message: "Allow?"), 1, to: nil)
        #expect(waiting.state == .needsYou)
        #expect(waiting.message == "Allow?")
        #expect(try apply(ev("PostCompact"), 1, to: nil).state == .working)
    }

    // Checks that title, folder, project and terminal follow the newest event that has them.
    @Test func titleProjectAndTerminal() throws {
        var titled = ev("UserPromptSubmit")
        titled.sessionTitle = "Fix login"
        let first = try apply(titled, 1, terminal: "com.example.term", to: nil)
        #expect(first.title == "Fix login")
        #expect(first.terminal == "com.example.term")

        var moved = ev("PreToolUse", tool: "Bash")
        moved.cwd = "/a/other"
        let second = try apply(moved, 2, terminal: nil, to: first)
        #expect(second.title == "Fix login")
        #expect(second.cwd == "/a/other")
        #expect(second.project == "proj")
        #expect(second.terminal == "com.example.term")

        var noFolder = ev("PostToolUse", tool: "Bash")
        noFolder.cwd = nil
        let third = try apply(noFolder, 3, to: second)
        #expect(third.cwd == "/a/other")
        #expect(third.project == "proj")

        let bare = try apply(ClaudeHookEvent(sessionID: "S2", eventName: "SessionStart"), 1, to: nil)
        #expect(bare.cwd == nil)
        #expect(bare.project == "session")
        #expect(bare.title == nil)
        #expect(bare.terminal == nil)
    }

    // Checks that an unknown event keeps the state and gives a new at.
    @Test func unknownEventKeepsState() throws {
        let working = try apply(ev("PostCompact"), 3, to: stored(.working))
        #expect(working.state == .working)
        #expect(working.since == t0)
        #expect(working.at == t(3))
        #expect(try apply(ev("SubagentStop"), 3, to: stored(.done)).state == .done)
    }

    // Checks the JSON of a session: the state name, dates as numbers, no nil fields, and a round trip.
    @Test func sessionJSON() throws {
        let session = stored(.needsYou, pendingTool: "Bash", at: 7)
        let data = try LedgeJSON.encoder().encode(session)
        let value = try LedgeJSON.decoder().decode(JSONValue.self, from: data)
        guard case .object(let members) = value else {
            Issue.record("not an object")
            return
        }
        #expect(Set(members.keys) == ["sessionId", "cwd", "project", "state", "since", "at", "pendingTool"])
        #expect(members["state"] == .string("needs-you"))
        #expect(members["since"] == .number(t(7).timeIntervalSince1970))
        #expect(members["at"] == .number(t(7).timeIntervalSince1970))
        #expect(try LedgeJSON.decoder().decode(ClaudeSession.self, from: data) == session)
    }

    // Checks that the name comes from the first event with a folder and a later folder only moves `cwd`.
    @Test func nameKeepsTheFirstFolder() throws {
        let bare = try apply(ClaudeHookEvent(sessionID: "S", eventName: "SessionStart"), 1, to: nil)
        #expect(bare.project == "session")
        var first = ev("UserPromptSubmit")
        first.cwd = "/a/repo"
        let named = try apply(first, 2, to: bare)
        #expect(named.project == "repo")
        var moved = ev("PreToolUse", tool: "Bash")
        moved.cwd = "/a/repo/.worktrees/feature"
        let later = try apply(moved, 3, to: named)
        #expect(later.cwd == "/a/repo/.worktrees/feature")
        #expect(later.project == "repo")
        var empty = ev("PostToolUse", tool: "Bash")
        empty.cwd = ""
        #expect(try apply(empty, 4, to: bare).project == "session")
    }

    // Checks that the tmux name follows the newest event that has one and a missing name keeps the old one.
    @Test func tmuxNameFollowsTheLatestValue() throws {
        let first = try apply(ev("UserPromptSubmit"), 1, tmux: "work", to: nil)
        #expect(first.tmux == "work")
        #expect(try apply(ev("PostToolUse", tool: "Bash"), 2, to: first).tmux == "work")
        #expect(try apply(ev("PostToolUse", tool: "Bash"), 3, tmux: "play", to: first).tmux == "play")
        #expect(try apply(ev("Stop"), 1, to: nil).tmux == nil)
    }

    // Checks the tmux name rule: 1 to 64 printable characters, no control characters, and a bounded byte size.
    @Test func tmuxNameValidator() {
        for good in ["work", "my session", "a", String(repeating: "x", count: 64), "café", "日本語"] {
            #expect(ClaudeSession.isValidTmuxName(good), "\(good)")
        }
        let combining = "a" + String(repeating: "\u{0301}", count: 300)
        let bad = ["", String(repeating: "x", count: 65), "a\nb", "a\u{1B}[0m", "a\u{7F}", "a\u{85}b", "a\u{2028}b", "\t", combining,
                   String(repeating: "😀", count: 65)]
        for text in bad {
            #expect(!ClaudeSession.isValidTmuxName(text), "\(text.debugDescription)")
        }
    }

    // Checks that the tmux output loses one trailing newline and any bad or empty output gives no name.
    @Test func tmuxNameFromOutput() {
        #expect(ClaudeSession.tmuxName(fromOutput: "work\n") == "work")
        #expect(ClaudeSession.tmuxName(fromOutput: "work") == "work")
        #expect(ClaudeSession.tmuxName(fromOutput: "a\nb\n") == nil)
        #expect(ClaudeSession.tmuxName(fromOutput: "\n") == nil)
        #expect(ClaudeSession.tmuxName(fromOutput: "") == nil)
        #expect(ClaudeSession.tmuxName(fromOutput: String(repeating: "x", count: 65) + "\n") == String(repeating: "x", count: 64))
    }

    // Checks the row text: the tmux name goes first in square brackets.
    @Test func displayName() {
        #expect(ClaudeSession.displayName(project: "repo", tmux: "work") == "[work] repo")
        #expect(ClaudeSession.displayName(project: "repo", tmux: nil) == "repo")
        #expect(ClaudeSession.displayName(project: "repo", tmux: "bad\nname") == "repo")
        #expect(ClaudeSession.displayName(project: "repo", tmux: "") == "repo")
    }
}
