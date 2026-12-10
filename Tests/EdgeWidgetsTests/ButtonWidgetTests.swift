import Foundation
import Testing
import EdgeCore
@testable import EdgeWidgets

private func config(_ json: String) throws -> ButtonWidget.Config {
    try JSONDecoder().decode(ButtonWidget.Config.self, from: Data(json.utf8))
}

@MainActor @Suite struct ButtonWidgetTests {
    // The icon, label and action fields decode.
    @Test func decodesConfig() throws {
        let c = try config(#"{"icon":"hammer","label":"Build","action":{"kind":"open-url","url":"https://example.com"}}"#)
        #expect(c.icon == "hammer")
        #expect(c.label == "Build")
        #expect(c.color == nil)
        #expect(c.action == .openURL(URL(string: "https://example.com")!))
    }

    // A button with no action fails the decode.
    @Test func actionIsNecessary() {
        #expect(throws: DecodingError.self) { try config(#"{"label":"x"}"#) }
    }

    // An action kind with no executor still decodes.
    @Test func unsupportedActionStillDecodes() throws {
        let c = try config(#"{"action":{"kind":"calendar"}}"#)
        #expect(c.action == .unsupported(kind: "calendar"))
    }

    // Only real system symbols pass the icon check.
    @Test func symbolFallback() {
        #expect(ButtonWidget.symbolName("hammer") == "hammer")
        #expect(ButtonWidget.symbolName("not-a-real-symbol-xyz") == nil)
        #expect(ButtonWidget.symbolName(nil) == nil)
    }

    // A bad color string is not a config error.
    @Test func badColorStillDecodes() throws {
        let c = try config(#"{"color":"red","action":{"kind":"page","to":"next"}}"#)
        #expect(WidgetTheme.color(hex: c.color) == nil)
        #expect(WidgetTheme.color(hex: "#FF0000") != nil)
    }

    // The state topic is optional, and a bad topic name fails the decode.
    @Test func stateTopicIsOptionalAndChecked() throws {
        #expect(try config(#"{"action":{"kind":"page","to":"next"}}"#).stateTopic == nil)
        #expect(try config(#"{"stateTopic":"a.b","action":{"kind":"page","to":"next"}}"#).stateTopic == Topic("a.b"))
        #expect(throws: DecodingError.self) {
            try config(#"{"stateTopic":"A b","action":{"kind":"page","to":"next"}}"#)
        }
    }

    // The string fields of an object state replace the config values, and a number badge becomes integer text.
    @Test func appearanceMergesState() throws {
        let c = try config(#"{"icon":"mic","label":"Mute","action":{"kind":"page","to":"next"}}"#)
        let state: JSONValue = .object(["icon": .string("mic.slash"), "color": .string("#FF0000"), "badge": .number(3)])
        #expect(ButtonWidget.appearance(config: c, state: state)
            == ButtonWidget.Appearance(icon: "mic.slash", label: "Mute", colorHex: "#FF0000", badge: "3"))
    }

    // A state value that is not an object, or no state value, keeps the config values.
    @Test func appearanceIgnoresNonObjectState() throws {
        let c = try config(##"{"icon":"mic","label":"Mute","color":"#00FF00","action":{"kind":"page","to":"next"}}"##)
        let expected = ButtonWidget.Appearance(icon: "mic", label: "Mute", colorHex: "#00FF00", badge: nil)
        #expect(ButtonWidget.appearance(config: c, state: .string("x")) == expected)
        #expect(ButtonWidget.appearance(config: c, state: nil) == expected)
    }

    // An empty label counts as absent, in the config and in the state.
    @Test func emptyLabelCountsAsAbsent() throws {
        let empty = try config(#"{"icon":"mic","label":"","action":{"kind":"page","to":"next"}}"#)
        #expect(ButtonWidget.appearance(config: empty, state: nil).label == nil)
        let full = try config(#"{"label":"Mute","action":{"kind":"page","to":"next"}}"#)
        #expect(ButtonWidget.appearance(config: full, state: .object(["label": .string("")])).label == "Mute")
    }

    // registerBuiltIns adds both widgets with their size rules.
    @Test func builtInsAreRegistered() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let clock = registry.sizeRule(for: "core.clock")
        let button = registry.sizeRule(for: "core.button")
        #expect(clock?.allows(GridSize(columns: 3, rows: 2)) == true)
        #expect(clock?.allows(GridSize(columns: 1, rows: 1)) == false)
        #expect(button?.allows(GridSize(columns: 1, rows: 1)) == true)
        #expect(button?.allows(GridSize(columns: 3, rows: 1)) == false)
    }
}
