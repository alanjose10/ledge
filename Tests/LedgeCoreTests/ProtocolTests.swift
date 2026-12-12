import Foundation
import Testing
@testable import LedgeCore

@Suite struct ProtocolTests {
    private func parse(_ line: Data) throws -> JSONValue {
        #expect(line.last == 0x0A)
        #expect(line.dropLast().contains(0x0A) == false)
        return try LedgeJSON.decoder().decode(JSONValue.self, from: line)
    }

    private func entry(expires: Bool = false) -> StateEntry {
        StateEntry(
            topic: Topic("a.b")!, value: .object(["n": .number(1), "s": .string("line\nbreak")]),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000.5),
            expiresAt: expires ? Date(timeIntervalSince1970: 1_700_000_600) : nil)
    }

    private func decodeFailure(_ text: String) -> ProtocolError? {
        if case .failure(let error) = WireCodec.decodeRequest(Data(text.utf8)) { return error }
        return nil
    }

    // Each of the 8 requests survives encode then decode, with and without an id.
    @Test func requestRoundTrip() throws {
        let requests: [Request] = [
            .ping,
            .publish(topic: "a.b", value: .object(["k": .array([.null, .bool(true)])]), ttl: 600),
            .publish(topic: "a.b", value: .null, ttl: nil),
            .delete(topic: "a.b"), .get(topic: "a.b"),
            .list(prefix: "a."), .list(prefix: nil),
            .subscribe(pattern: "a.*"),
            .action(.object(["type": .string("page"), "id": .string("home")])),
            .reload,
            .layoutProblems,
        ]
        for request in requests {
            for id in [JSONValue.number(7), nil] {
                let line = WireCodec.encode(request, id: id)
                _ = try parse(line)
                let decoded = try WireCodec.decodeRequest(line).get()
                #expect(decoded == RequestEnvelope(id: id, request: request))
            }
        }
        let stringId = try WireCodec.decodeRequest(Data(#"{"id":"x","op":"ping"}"#.utf8)).get()
        #expect(stringId.id == .string("x"))
    }

    // A publish line holds the op, topic, value, ttl and id as plain JSON on one line.
    @Test func requestWireShape() throws {
        let line = WireCodec.encode(.publish(topic: "a.b", value: .number(1), ttl: 600), id: .number(1))
        let json = try parse(line)
        #expect(json == .object(["op": .string("publish"), "topic": .string("a.b"), "value": .number(1), "ttl": .number(600), "id": .number(1)]))
    }

    // Malformed requests give bad_request; an unknown op gives unknown_op.
    @Test func badRequests() {
        let bad = [
            "[]", "nope", "{}", #"{"op":5}"#, #"{"op":"publish","topic":"a"}"#, #"{"op":"get"}"#,
            #"{"op":"publish","topic":1,"value":1}"#, #"{"op":"publish","topic":"a","value":1,"ttl":"x"}"#,
            #"{"op":"list","prefix":3}"#, #"{"op":"subscribe"}"#, #"{"op":"action"}"#,
        ]
        for text in bad {
            #expect(decodeFailure(text)?.code == .badRequest, "\(text)")
        }
        #expect(decodeFailure(#"{"op":"dance"}"#)?.code == .unknownOp)
    }

    // A claude-hook request survives encode then decode, with and without a terminal; `at` is a number on the wire.
    @Test func claudeHookRoundTrip() throws {
        let event = ClaudeHookEvent(sessionID: "s1", cwd: "/Users/example/proj", eventName: "PreToolUse", toolName: "Bash")
        let at = Date(timeIntervalSince1970: 1_700_000_000.25)
        for terminal: String? in ["com.example.term", nil] {
            let request = Request.claudeHook(event: event, at: at, terminal: terminal)
            let line = WireCodec.encode(request, id: .number(2))
            let json = try parse(line)
            #expect(json["op"] == .string("claude-hook"))
            #expect(json["at"] == .number(1_700_000_000.25))
            #expect(json["event"] == .object([
                "session_id": .string("s1"), "cwd": .string("/Users/example/proj"),
                "hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"),
            ]))
            #expect(json["terminal"] == terminal.map(JSONValue.string))
            #expect(try WireCodec.decodeRequest(line).get() == RequestEnvelope(id: .number(2), request: request))
        }
        // A terminal of 255 characters passes, and a null terminal counts as absent.
        let long = String(repeating: "a", count: 255)
        let text = #"{"op":"claude-hook","event":{"session_id":"s","hook_event_name":"Stop"},"at":5,"terminal":"\#(long)"}"#
        #expect(try WireCodec.decodeRequest(Data(text.utf8)).get().request
            == .claudeHook(event: ClaudeHookEvent(sessionID: "s", eventName: "Stop"), at: Date(timeIntervalSince1970: 5), terminal: long))
        let null = #"{"op":"claude-hook","event":{"session_id":"s","hook_event_name":"Stop"},"at":5,"terminal":null}"#
        #expect(try WireCodec.decodeRequest(Data(null.utf8)).get().request
            == .claudeHook(event: ClaudeHookEvent(sessionID: "s", eventName: "Stop"), at: Date(timeIntervalSince1970: 5), terminal: nil))
    }

    // A claude-hook request carries a valid tmux name, and a bad tmux name gives bad_request.
    @Test func claudeHookTmux() throws {
        let event = ClaudeHookEvent(sessionID: "s", eventName: "Stop")
        let request = Request.claudeHook(event: event, at: Date(timeIntervalSince1970: 5), terminal: nil, tmux: "work")
        let line = WireCodec.encode(request, id: .number(1))
        #expect(try parse(line)["tmux"] == .string("work"))
        #expect(try WireCodec.decodeRequest(line).get().request == request)
        let base = #"{"op":"claude-hook","event":{"session_id":"s","hook_event_name":"Stop"},"at":5,"tmux":"#
        for bad in [#""""#, #""a\nb""#, #"5"#, "\"" + String(repeating: "x", count: 65) + "\""] {
            #expect(decodeFailure(base + bad + "}")?.code == .badRequest, "\(bad)")
        }
        #expect(try WireCodec.decodeRequest(Data((base + "null}").utf8)).get().request
            == .claudeHook(event: event, at: Date(timeIntervalSince1970: 5), terminal: nil, tmux: nil))
    }

    // A claude-hook request with no event, a bad event, a bad `at` or a bad terminal gives bad_request.
    @Test func claudeHookBadRequests() {
        let event = #"{"session_id":"s","hook_event_name":"Stop"}"#
        let bad = [
            #"{"op":"claude-hook"}"#,
            #"{"op":"claude-hook","event":{"hook_event_name":"Stop"},"at":1}"#,
            #"{"op":"claude-hook","event":{"session_id":"s"},"at":1}"#,
            #"{"op":"claude-hook","event":5,"at":1}"#,
            #"{"op":"claude-hook","event":null,"at":1}"#,
            #"{"op":"claude-hook","event":\#(event),"at":"x"}"#,
            #"{"op":"claude-hook","event":\#(event)}"#,
            #"{"op":"claude-hook","event":\#(event),"at":1,"terminal":5}"#,
            #"{"op":"claude-hook","event":\#(event),"at":1,"terminal":"\#(String(repeating: "a", count: 256))"}"#,
        ]
        for text in bad {
            #expect(decodeFailure(text)?.code == .badRequest, "\(text)")
        }
        // A terminal follows the rule of ledgectl: 1 to 255 bytes of A-Za-z0-9.-. One character of many
        // combining marks has a count of 1 but more than 255 bytes.
        let badTerminals = ["", "bad id!", "com.example_term", "com.é", "a" + String(repeating: "\u{0301}", count: 300)]
        for terminal in badTerminals {
            let text = #"{"op":"claude-hook","event":\#(event),"at":1,"terminal":"\#(terminal)"}"#
            #expect(decodeFailure(text)?.code == .badRequest, "\(terminal.utf8.count) bytes")
        }
    }

    // A null or absent ttl and prefix both mean nil.
    @Test func nullOptionalFields() throws {
        let publish = try WireCodec.decodeRequest(Data(#"{"op":"publish","topic":"a","value":1,"ttl":null}"#.utf8)).get()
        #expect(publish.request == .publish(topic: "a", value: .number(1), ttl: nil))
        let list = try WireCodec.decodeRequest(Data(#"{"op":"list","prefix":null}"#.utf8)).get()
        #expect(list.request == .list(prefix: nil))
    }

    // Error messages name the field and never echo its value.
    @Test func errorMessagesDoNotEchoValues() {
        let error = decodeFailure(#"{"op":"publish","topic":"secret-value","value":1,"ttl":"secret-ttl"}"#)
        #expect(error?.message == "bad field: ttl")
        #expect(decodeFailure(#"{"op":"get"}"#)?.message == "missing field: topic")
        #expect(decodeFailure(#"{"op":"secret-op"}"#)?.message.contains("secret") == false)
    }

    // Each Reply case survives encode then decodeServerMessage, with and without an id.
    @Test func replyRoundTrip() throws {
        let replies: [Reply] = [
            .ok, .version(1), .entry(entry()), .entry(entry(expires: true)),
            .entries([entry(), entry(expires: true)]), .entries([]),
            .problems([]),
            .problems([
                LayoutProblem(code: .unsupportedSize, widgetID: "clock", page: 0),
                LayoutProblem(code: .fileNotValid),
                LayoutProblem(code: .fileDuplicateID, widgetID: "d"),
                LayoutProblem(code: .more),
            ]),
            .failure(ProtocolError(code: .notFound, message: "no such topic")),
        ]
        for reply in replies {
            for id in [JSONValue.number(3), JSONValue.string("q"), nil] {
                let line = WireCodec.encode(reply, id: id)
                _ = try parse(line)
                #expect(try WireCodec.decodeServerMessage(line) == .reply(id: id, reply))
            }
        }
    }

    // A failure line has ok false and an error object with code and message.
    @Test func failureWireShape() throws {
        let line = WireCodec.encode(.failure(ProtocolError(code: .notFound, message: "gone")), id: .number(1))
        #expect(try parse(line) == .object([
            "id": .number(1), "ok": .bool(false),
            "error": .object(["code": .string("not_found"), "message": .string("gone")]),
        ]))
    }

    // Both event kinds survive encode then decodeServerMessage.
    @Test func eventRoundTrip() throws {
        let set = StateChange.set(entry(expires: true))
        let removed = StateChange.removed(Topic("a.b")!)
        #expect(try WireCodec.decodeServerMessage(WireCodec.encode(set)) == .event(set))
        #expect(try WireCodec.decodeServerMessage(WireCodec.encode(removed)) == .event(removed))
        #expect(try parse(WireCodec.encode(removed)) == .object(["event": .string("removed"), "topic": .string("a.b")]))
    }

    // Server lines with a bad shape, an unknown event or an invalid topic throw.
    @Test func badServerMessagesThrow() {
        let bad = [
            "[]", "nope", "{}", #"{"event":"other"}"#, #"{"event":"removed","topic":"BAD TOPIC"}"#,
            #"{"event":"removed"}"#, #"{"ok":false}"#, #"{"ok":false,"error":{"code":"zzz","message":"m"}}"#,
        ]
        for text in bad {
            #expect(throws: (any Error).self, "\(text)") { try WireCodec.decodeServerMessage(Data(text.utf8)) }
        }
    }

    // Dates are numbers of seconds since 1970 on the wire.
    @Test func entryDatesAreSecondsOnTheWire() throws {
        let e = entry(expires: true)
        let json = try parse(WireCodec.encode(.entry(e), id: nil))
        #expect(json["entry"]?["updatedAt"] == .number(e.updatedAt.timeIntervalSince1970))
        #expect(json["entry"]?["expiresAt"] == .number(e.expiresAt!.timeIntervalSince1970))
    }

    // The layout-problems request has only the op, and a problem holds the code, the widget id and the page.
    @Test func layoutProblemsWireShape() throws {
        #expect(try parse(WireCodec.encode(.layoutProblems, id: nil)) == .object(["op": .string("layout-problems")]))
        let line = WireCodec.encode(.problems([LayoutProblem(code: .overlap, widgetID: "w", page: 1)]), id: nil)
        #expect(try parse(line) == .object([
            "ok": .bool(true),
            "problems": .array([.object(["code": .string("overlap"), "widget": .string("w"), "page": .number(1)])]),
        ]))
    }

    // A problem with a code outside the fixed list, or with a bad field, makes the whole reply bad.
    @Test func badProblemsThrow() {
        let bad = [
            #"{"ok":true,"problems":{}}"#,
            #"{"ok":true,"problems":[{"code":"other"}]}"#,
            #"{"ok":true,"problems":[{}]}"#,
            #"{"ok":true,"problems":[{"code":"overlap","widget":3}]}"#,
            #"{"ok":true,"problems":[{"code":"overlap","page":-1}]}"#,
            #"{"ok":true,"problems":[{"code":"overlap","page":1.5}]}"#,
        ]
        for text in bad {
            #expect(throws: (any Error).self, "\(text)") { try WireCodec.decodeServerMessage(Data(text.utf8)) }
        }
    }
}
