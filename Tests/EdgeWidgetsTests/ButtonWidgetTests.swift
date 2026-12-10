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
        let c = try config(#"{"action":{"kind":"keystroke","keys":"cmd+c"}}"#)
        #expect(c.action == .unsupported(kind: "keystroke"))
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
        #expect(ButtonWidget.tileColor(c.color) == ButtonWidget.defaultTileColor)
        #expect(ButtonWidget.tileColor("#FF0000") != ButtonWidget.defaultTileColor)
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
