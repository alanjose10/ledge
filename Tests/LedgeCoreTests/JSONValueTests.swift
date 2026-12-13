import Foundation
import Testing
@testable import LedgeCore

@Suite struct JSONValueTests {
    // Checks that every case survives decode, encode and decode again.
    @Test func roundTripsAllCases() throws {
        let text = #"{"a":null,"b":true,"c":1.5,"d":"x","e":[1,"y"],"f":{"g":2}}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value["c"] == .number(1.5))
        #expect(value["e"] == .array([.number(1), .string("y")]))
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(again == value)
    }

    // Checks that an object value decodes into a typed struct.
    @Test func decodesTypedValue() throws {
        struct P: Decodable, Equatable { var name: String; var n: Int }
        let v = JSONValue.object(["name": .string("a"), "n": .number(3)])
        #expect(try v.decode(P.self) == P(name: "a", n: 3))
    }

    // Checks that a JSON true decodes as a bool, not a number.
    @Test func boolIsNotNumber() throws {
        let v = try JSONDecoder().decode(JSONValue.self, from: Data("true".utf8))
        #expect(v == .bool(true))
    }
}
