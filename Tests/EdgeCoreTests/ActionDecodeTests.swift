import Foundation
import Testing
@testable import EdgeCore

private func decode(_ json: String) throws -> Action {
    try JSONDecoder().decode(Action.self, from: Data(json.utf8))
}

@Suite struct ActionDecodeTests {
    // Checks that each supported kind, and each unsupported kind, decodes to the right case.
    @Test func decodesKinds() throws {
        #expect(try decode(#"{"kind":"open-app","bundleId":"com.apple.Safari"}"#) == .openApp(bundleID: "com.apple.Safari", path: nil))
        #expect(try decode(#"{"kind":"open-app","path":"/Applications/Safari.app"}"#) == .openApp(bundleID: nil, path: "/Applications/Safari.app"))
        #expect(try decode(#"{"kind":"open-url","url":"https://example.com"}"#) == .openURL(URL(string: "https://example.com")!))
        #expect(try decode(#"{"kind":"open-url","url":"file:///tmp/a.txt"}"#) == .openURL(URL(string: "file:///tmp/a.txt")!))
        #expect(try decode(#"{"kind":"open-url","url":"obsidian://open?vault=a"}"#) == .openURL(URL(string: "obsidian://open?vault=a")!))
        #expect(try decode(#"{"kind":"page","name":"Work"}"#) == .page(.name("Work")))
        #expect(try decode(#"{"kind":"page","index":1}"#) == .page(.index(1)))
        #expect(try decode(#"{"kind":"page","to":"next"}"#) == .page(.next))
        #expect(try decode(#"{"kind":"page","to":"previous"}"#) == .page(.previous))
        #expect(try decode(#"{"kind":"keystroke","keys":"cmd+b"}"#) == .unsupported(kind: "keystroke"))
        for kind in ["shortcut", "shell", "media", "multi"] {
            #expect(try decode(#"{"kind":"\#(kind)"}"#) == .unsupported(kind: kind))
        }
        #expect(try decode(#"{"kind":"warp"}"#) == .unsupported(kind: "warp"))
    }

    // Checks that the kind property returns the JSON kind string for every case.
    @Test func kindStrings() {
        #expect(Action.openApp(bundleID: "a", path: nil).kind == "open-app")
        #expect(Action.openURL(URL(string: "https://example.com")!).kind == "open-url")
        #expect(Action.page(.next).kind == "page")
        #expect(Action.unsupported(kind: "warp").kind == "warp")
    }

    // Checks that missing or invalid fields throw a DecodingError.
    @Test func rejectsBadFields() {
        let bad = [
            #"{"kind":"open-app"}"#,
            #"{"kind":"open-url","url":"no scheme here"}"#,
            #"{"kind":"open-url","url":""}"#,
            #"{"kind":"page"}"#,
            #"{"kind":"page","to":"sideways"}"#,
            #"{"url":"https://example.com"}"#,
        ]
        for json in bad {
            #expect(throws: DecodingError.self) { try decode(json) }
        }
    }
}
