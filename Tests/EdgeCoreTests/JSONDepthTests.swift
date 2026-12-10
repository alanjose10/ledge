import Foundation
import Testing
@testable import EdgeCore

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
    if case .failure(let error) = WireCodec.decodeRequest(Data(text.utf8)) { return error }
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
}
