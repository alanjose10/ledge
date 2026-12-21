import Foundation
import Testing
@testable import LedgeCore

private func decode(_ json: String) throws -> Action {
    try JSONDecoder().decode(Action.self, from: Data(json.utf8))
}

@Suite struct ActionDecodeTests {
    // The layout action accepts no target from the button config.
    @Test func openLayoutHasNoTarget() throws {
        let action = try decode(#"{"kind":"open-layout"}"#)
        #expect(action == .openLayout)
        #expect(action.kind == "open-layout")
        #expect(try decode(#"{"kind":"open-layout","path":"/tmp/other","url":"https://example.com"}"#) == action)
    }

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
        #expect(try decode(#"{"kind":"calendar"}"#) == .unsupported(kind: "calendar"))
        #expect(try decode(#"{"kind":"warp"}"#) == .unsupported(kind: "warp"))
    }

    // Checks that the kind property returns the JSON kind string for every case.
    @Test func kindStrings() {
        #expect(Action.openApp(bundleID: "a", path: nil).kind == "open-app")
        #expect(Action.openURL(URL(string: "https://example.com")!).kind == "open-url")
        #expect(Action.page(.next).kind == "page")
        #expect(Action.unsupported(kind: "warp").kind == "warp")
        #expect(Action.keystroke(try! KeyChord(parsing: "cmd+b")).kind == "keystroke")
        #expect(Action.shortcut(name: "x").kind == "shortcut")
        #expect(Action.shell(command: "x", cwd: nil).kind == "shell")
        #expect(Action.multi(actions: [], delayMs: 0).kind == "multi")
    }

    // Checks that the four new kinds decode to the right cases.
    @Test func decodesNewKinds() throws {
        #expect(try decode(#"{"kind":"keystroke","keys":"cmd+b"}"#) == .keystroke(try KeyChord(parsing: "cmd+b")))
        #expect(try decode(#"{"kind":"shortcut","name":"Toggle Focus"}"#) == .shortcut(name: "Toggle Focus"))
        #expect(try decode(#"{"kind":"shell","command":"echo hi"}"#) == .shell(command: "echo hi", cwd: nil))
        #expect(try decode(#"{"kind":"shell","command":"echo hi","cwd":"/tmp"}"#) == .shell(command: "echo hi", cwd: "/tmp"))
        let multi = #"{"kind":"multi","delayMs":100,"actions":[{"kind":"page","to":"next"},{"kind":"shortcut","name":"A"}]}"#
        #expect(try decode(multi) == .multi(actions: [.page(.next), .shortcut(name: "A")], delayMs: 100))
        #expect(try decode(#"{"kind":"multi","actions":[{"kind":"page","to":"next"}]}"#) == .multi(actions: [.page(.next)], delayMs: 0))
        #expect(try decode(#"{"kind":"multi","actions":[{"kind":"calendar"}]}"#) == .multi(actions: [.unsupported(kind: "calendar")], delayMs: 0))
    }

    // Checks that bad fields in the new kinds throw a DecodingError.
    @Test func rejectsBadNewKinds() {
        let bad = [
            #"{"kind":"keystroke","keys":"cmd+"}"#,
            #"{"kind":"keystroke","keys":"cmd+cmd+a"}"#,
            #"{"kind":"keystroke"}"#,
            #"{"kind":"shortcut","name":""}"#,
            #"{"kind":"shell","command":""}"#,
            #"{"kind":"multi","actions":[]}"#,
            #"{"kind":"multi","delayMs":0}"#,
            #"{"kind":"multi","delayMs":-1,"actions":[{"kind":"page","to":"next"}]}"#,
            #"{"kind":"multi","delayMs":10001,"actions":[{"kind":"page","to":"next"}]}"#,
        ]
        for json in bad {
            #expect(throws: DecodingError.self) { try decode(json) }
        }
    }

    // Old commands follow the same path as any unsupported action.
    @Test func retiredMediaActions() throws {
        for command in ["toggle", "next", "previous"] {
            let value = #"{"kind":"media","command":"\#(command)"}"#
            #expect(try decode(value) == .unsupported(kind: "media"))
        }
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

    // Checks that the timer action decodes, and that a bad id or op is a decode error.
    @Test func decodesTimer() throws {
        #expect(try decode(#"{"kind":"timer","id":"focus","op":"toggle"}"#) == .timer(id: "focus", op: .toggle))
        #expect(try decode(#"{"kind":"timer","id":"focus","op":"reset"}"#) == .timer(id: "focus", op: .reset))
        #expect(Action.timer(id: "a", op: .reset).kind == "timer")
        #expect(throws: (any Error).self) { try decode(#"{"kind":"timer","op":"toggle"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"kind":"timer","id":"","op":"toggle"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"kind":"timer","id":"focus","op":"stop"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"kind":"timer","id":"focus","op":"select","minutes":5}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"kind":"timer","id":"focus"}"#) }
    }

    // Checks that the level action decodes the spec examples, defaults final to true, and accepts 0 and 1.
    @Test func decodesLevel() throws {
        #expect(
            try decode(#"{"kind":"level","control":"volume","op":"set","value":0.4}"#)
                == .level(control: .volume, op: .set(value: 0.4, final: true)))
        #expect(try decode(#"{"kind":"level","control":"volume","op":"toggle-mute"}"#) == .level(control: .volume, op: .toggleMute))
        #expect(
            try decode(#"{"kind":"level","control":"edgeBrightness","op":"set","value":0.3,"final":false}"#)
                == .level(control: .edgeBrightness, op: .set(value: 0.3, final: false)))
        #expect(
            try decode(#"{"kind":"level","control":"volume","op":"set","value":0}"#)
                == .level(control: .volume, op: .set(value: 0, final: true)))
        #expect(
            try decode(#"{"kind":"level","control":"volume","op":"set","value":1}"#)
                == .level(control: .volume, op: .set(value: 1, final: true)))
        #expect(Action.level(control: .volume, op: .toggleMute).kind == "level")
    }

    // Checks that a level action with a missing, bad or out-of-range field is a decode error.
    @Test func levelErrors() throws {
        let bad = [
            #"{"kind":"level","control":"volume","op":"set"}"#,
            #"{"kind":"level","control":"volume","op":"set","value":-0.1}"#,
            #"{"kind":"level","control":"volume","op":"set","value":1.1}"#,
            #"{"kind":"level","control":"volume","op":"set","value":1e999}"#,
            #"{"kind":"level","control":"volume","op":"set","value":"x"}"#,
            #"{"kind":"level","op":"set","value":0.5}"#,
            #"{"kind":"level","control":"brightness","op":"set","value":0.5}"#,
            #"{"kind":"level","control":"volume","op":"mute"}"#,
            #"{"kind":"level","control":"volume"}"#,
            #"{"kind":"level","control":"edgeBrightness","op":"toggle-mute"}"#,
        ]
        for json in bad {
            #expect(throws: (any Error).self, "\(json)") { try decode(json) }
        }
        let nan = JSONValue.object(["kind": .string("level"), "control": .string("volume"), "op": .string("set"), "value": .number(.nan)])
        #expect(throws: (any Error).self) { try nan.decode(Action.self) }
    }

    // Checks that each level control has its topic, label and problem text.
    @Test func levelControlNames() {
        #expect(LevelControl.volume.topic.name == "core.volume")
        #expect(LevelControl.edgeBrightness.topic.name == "core.edge-brightness")
        #expect(LevelControl.volume.defaultLabel == "Volume")
        #expect(LevelControl.edgeBrightness.defaultLabel == "Edge")
        #expect(LevelControl.volume.problemText == "No volume control")
        #expect(LevelControl.edgeBrightness.problemText == "Edge does not answer")
    }
}
