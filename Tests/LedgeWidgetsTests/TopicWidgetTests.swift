import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

private func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite struct TopicWidgetTests {
    // Each topic widget needs a valid topic name in its config.
    @Test func configNeedsValidTopic() throws {
        #expect(throws: DecodingError.self) { try decode(TextWidget.Config.self, "{}") }
        #expect(throws: DecodingError.self) { try decode(TextWidget.Config.self, #"{"topic":"A b"}"#) }
        #expect(throws: DecodingError.self) { try decode(ProgressWidget.Config.self, "{}") }
        #expect(throws: DecodingError.self) { try decode(ProgressWidget.Config.self, #"{"topic":"A b"}"#) }
        #expect(throws: DecodingError.self) { try decode(StatusListWidget.Config.self, "{}") }
        #expect(throws: DecodingError.self) { try decode(StatusListWidget.Config.self, #"{"topic":"A b"}"#) }

        let text = try decode(TextWidget.Config.self, #"{"topic":"a.b","placeholder":"wait"}"#)
        #expect(text.topic == Topic("a.b"))
        #expect(text.placeholder == "wait")
        #expect(try decode(ProgressWidget.Config.self, #"{"topic":"a.b"}"#).topic == Topic("a.b"))
        #expect(try decode(StatusListWidget.Config.self, #"{"topic":"a.b"}"#).topic == Topic("a.b"))
    }

    // A string or an object with a string text gives content; any other value gives nil.
    @Test func textContent() {
        #expect(TextWidget.content(from: .string("hi")) == TextWidget.Content(title: nil, text: "hi", colorHex: nil))
        #expect(TextWidget.content(from: json(##"{"title":"T","text":"x","color":"#FF0000"}"##))
            == TextWidget.Content(title: "T", text: "x", colorHex: "#FF0000"))
        #expect(TextWidget.content(from: json(#"{"title":"T"}"#)) == nil)
        #expect(TextWidget.content(from: .number(1)) == nil)
        #expect(TextWidget.content(from: nil) == nil)
    }

    // The value is clamped to 0...1, and an absent or unknown state is running.
    @Test func progressContent() {
        #expect(ProgressWidget.content(from: json(#"{"value":0.4,"label":"api","state":"ok"}"#))
            == ProgressWidget.Content(label: "api", fraction: 0.4, state: .ok))
        #expect(ProgressWidget.content(from: json(#"{"value":7}"#))
            == ProgressWidget.Content(label: nil, fraction: 1, state: .running))
        #expect(ProgressWidget.content(from: json(#"{"value":-1}"#))?.fraction == 0)
        #expect(ProgressWidget.content(from: json(#"{"value":"x"}"#)) == nil)
        #expect(ProgressWidget.content(from: json(#"{"value":0.5,"state":"weird"}"#))?.state == .running)
        #expect(ProgressWidget.content(from: .number(0.5)) == nil)
        #expect(ProgressWidget.content(from: nil) == nil)
    }

    // Items with no string label are skipped, and an unknown state is idle.
    @Test func statusItems() {
        let value = json(#"{"items":[{"label":"a","state":"ok","detail":"d"},{"state":"ok"},{"label":"b","state":"??"}]}"#)
        #expect(StatusListWidget.items(from: value) == [
            StatusListWidget.Item(label: "a", state: .ok, detail: "d"),
            StatusListWidget.Item(label: "b", state: .idle, detail: nil),
        ])
        #expect(StatusListWidget.items(from: json(#"{"items":5}"#)) == nil)
        #expect(StatusListWidget.items(from: nil) == nil)
        #expect(StatusListWidget.items(from: json(#"{"items":[]}"#)) == [])
    }

    // When the items do not fit, the last visible row is the "+N more" row.
    @Test func visibleRows() {
        #expect(StatusListWidget.visibleRows(itemCount: 3, capacity: 5) == (shown: 3, more: 0))
        #expect(StatusListWidget.visibleRows(itemCount: 5, capacity: 5) == (shown: 5, more: 0))
        #expect(StatusListWidget.visibleRows(itemCount: 8, capacity: 5) == (shown: 4, more: 4))
        #expect(StatusListWidget.visibleRows(itemCount: 3, capacity: 1) == (shown: 0, more: 3))
        #expect(StatusListWidget.visibleRows(itemCount: 3, capacity: 0) == (shown: 0, more: 0))
    }

    // A badge number has no fraction when it is whole, else at most one decimal.
    @Test func badgeText() {
        #expect(ButtonWidget.badgeText(3) == "3")
        #expect(ButtonWidget.badgeText(-2) == "-2")
        #expect(ButtonWidget.badgeText(2.5) == "2.5")
        #expect(ButtonWidget.badgeText(2.25) == "2.3")
        #expect(ButtonWidget.badgeText(2.96) == "3")
    }

    // A hex color is #RRGGBB or RRGGBB in any case; other text gives nil.
    @Test func hexColors() {
        #expect(WidgetTheme.color(hex: "#FF0000") != nil)
        #expect(WidgetTheme.color(hex: "#FF0000") == WidgetTheme.color(hex: "ff0000"))
        #expect(WidgetTheme.color(hex: "red") == nil)
        #expect(WidgetTheme.color(hex: "#FFF") == nil)
        #expect(WidgetTheme.color(hex: "#GG0000") == nil)
        #expect(WidgetTheme.color(hex: "#+FFFFF") == nil)
        #expect(WidgetTheme.color(hex: nil) == nil)
    }

    // registerBuiltIns adds the three topic widgets with their size rules.
    @MainActor @Test func builtInsAreRegistered() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let text = registry.sizeRule(for: "core.text")
        let progress = registry.sizeRule(for: "core.progress")
        let list = registry.sizeRule(for: "core.status-list")
        #expect(text?.allows(GridSize(columns: 2, rows: 2)) == true)
        #expect(text?.allows(GridSize(columns: 1, rows: 1)) == false)
        #expect(text?.allows(GridSize(columns: 2, rows: 1)) == false)
        #expect(progress?.allows(GridSize(columns: 4, rows: 2)) == true)
        #expect(progress?.allows(GridSize(columns: 3, rows: 2)) == false)
        #expect(progress?.allows(GridSize(columns: 4, rows: 1)) == false)
        #expect(list?.allows(GridSize(columns: 6, rows: 4)) == true)
        #expect(list?.allows(GridSize(columns: 12, rows: 9)) == true)
        #expect(list?.allows(GridSize(columns: 5, rows: 4)) == false)
        #expect(list?.allows(GridSize(columns: 6, rows: 3)) == false)
    }
}
