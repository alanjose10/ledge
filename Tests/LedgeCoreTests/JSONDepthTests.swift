import Foundation
import Testing
@testable import LedgeCore

/// `depth` arrays, one inside the other, with a number in the middle.
private func nested(_ depth: Int) -> String {
    String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
}

private func nestedValue(_ depth: Int) -> JSONValue {
    var value = JSONValue.number(1)
    for _ in 0..<depth { value = .array([value]) }
    return value
}

private func decodeFailure(_ text: String) -> ProtocolError? {
    decodeFailure(Data(text.utf8))
}

private func decodeFailure(_ data: Data) -> ProtocolError? {
    if case .failure(let error) = WireCodec.decodeRequest(data) { return error }
    return nil
}

@Suite struct JSONDepthTests {
    // Checks the depth of plain values, arrays and objects.
    @Test func countsArraysAndObjects() {
        #expect(JSONDepth.maximum(in: Data("1".utf8)) == 0)
        #expect(JSONDepth.maximum(in: Data("[]".utf8)) == 1)
        #expect(JSONDepth.maximum(in: Data(#"{"a":[1,{"b":2}],"c":[]}"#.utf8)) == 3)
        #expect(JSONDepth.maximum(in: Data(nested(400).utf8)) == 400)
    }

    // Checks that brackets inside strings do not count, also after an escaped quote or backslash.
    @Test func skipsBracketsInStrings() {
        #expect(JSONDepth.maximum(in: Data(#"["[[[{{{"]"#.utf8)) == 1)
        #expect(JSONDepth.maximum(in: Data(#"["\"[[[{{{"]"#.utf8)) == 1)
        #expect(JSONDepth.maximum(in: Data(#"["\\",[[1]]]"#.utf8)) == 3)
        #expect(JSONDepth.maximum(in: Data(#"{"k\"[":"[["}"#.utf8)) == 1)
    }

    // Checks the depth of a value in memory, with no recursion.
    @Test func countsValues() {
        #expect(JSONDepth.maximum(of: .null) == 0)
        #expect(JSONDepth.maximum(of: .object(["a": .array([.number(1)]), "b": .null])) == 2)
        #expect(JSONDepth.maximum(of: nestedValue(400)) == 400)
    }

    // Checks the request limit at 32, 33 and 400 levels; the line object is one level.
    @Test func requestDepthLimit() throws {
        let publish = { (depth: Int) in #"{"op":"publish","topic":"a","value":"# + nested(depth - 1) + "}" }
        let accepted = try WireCodec.decodeRequest(Data(publish(32).utf8)).get()
        #expect(accepted.request == .publish(topic: "a", value: nestedValue(31), ttl: nil))
        #expect(decodeFailure(publish(33)) == ProtocolError(code: .badRequest, message: "too deep"))
        #expect(decodeFailure(publish(400)) == ProtocolError(code: .badRequest, message: "too deep"))
    }

    // Checks that the id and action fields count too.
    @Test func idAndActionCount() {
        #expect(decodeFailure(#"{"op":"ping","id":"# + nested(32) + "}")?.message == "too deep")
        #expect(decodeFailure(#"{"op":"action","action":"# + nested(400) + "}")?.message == "too deep")
        #expect(decodeFailure(#"{"op":"ping","id":"# + nested(31) + "}") == nil)
    }

    // Checks that deep brackets in a string value do not make a request too deep.
    @Test func bracketsInStringValueAreAccepted() throws {
        let text = String(repeating: "[", count: 400)
        let line = #"{"op":"publish","topic":"a","value":"\""# + text + #""}"#
        let request = try WireCodec.decodeRequest(Data(line.utf8)).get()
        #expect(request.request == .publish(topic: "a", value: .string("\"" + text), ttl: nil))
    }

    // Checks that a UTF-16 or UTF-32 line of 400 levels, with U+2241 (bytes 41 22) in a string, is refused with no crash.
    @Test func wideEncodingsAreRefused() throws {
        let line = #"{"op":"publish","topic":"a\#u{2241}","value":"# + nested(400) + "}"
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian] {
            let data = try #require(line.data(using: encoding), "\(encoding)")
            // The scanner result guards the decode: a wrong result here would crash the test run.
            try #require(JSONDepth.maximum(in: data) > JSONDepth.limit, "\(encoding)")
            #expect(decodeFailure(data)?.code == .badRequest, "\(encoding)")
        }
    }

    // Checks that a leading byte order mark of any encoding is over the limit.
    @Test func byteOrderMarksAreRefused() {
        let marks: [[UInt8]] = [[0xEF, 0xBB, 0xBF], [0xFE, 0xFF], [0xFF, 0xFE], [0xFF, 0xFE, 0x00, 0x00], [0x00, 0x00, 0xFE, 0xFF]]
        for mark in marks {
            #expect(JSONDepth.maximum(in: Data(mark) + Data(#"{"op":"ping"}"#.utf8)) == Int.max, "\(mark)")
        }
        #expect(decodeFailure(Data([0xEF, 0xBB, 0xBF]) + Data(#"{"op":"ping"}"#.utf8))?.code == .badRequest)
    }

    // Checks that a raw NUL byte in a string refuses the line.
    @Test func rawNulIsRefused() {
        let data = Data(#"{"op":"ping","id":"a"#.utf8) + Data([0x00]) + Data(#"b"}"#.utf8)
        #expect(JSONDepth.maximum(in: data) == Int.max)
        #expect(decodeFailure(data)?.code == .badRequest)
    }

    // Checks that the escape \u0000 and non-ASCII UTF-8 text are still accepted.
    @Test func escapedNulAndNonASCIIAreAccepted() throws {
        let escaped = try WireCodec.decodeRequest(Data(#"{"op":"publish","topic":"a","value":"x\u0000y"}"#.utf8)).get()
        #expect(escaped.request == .publish(topic: "a", value: .string("x\u{0}y"), ttl: nil))
        let text = "caf\u{E9} \u{1F680} \u{2241}"
        let line: String = #"{"op":"publish","topic":"a","value":[""# + text + #""]}"#
        let unicode = try WireCodec.decodeRequest(Data(line.utf8)).get()
        #expect(unicode.request == .publish(topic: "a", value: .array([.string(text)]), ttl: nil))
    }
}
