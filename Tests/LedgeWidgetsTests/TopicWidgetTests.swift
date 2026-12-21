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
    // Status List and Usage require valid topics. Both accept a placeholder.
    @Test func configNeedsValidTopic() throws {
        #expect(throws: DecodingError.self) { try decode(StatusListWidget.Config.self, "{}") }
        #expect(throws: DecodingError.self) { try decode(StatusListWidget.Config.self, #"{"topic":"A b"}"#) }
        #expect(throws: DecodingError.self) { try decode(UsageWidget.Config.self, "{}") }
        #expect(throws: DecodingError.self) { try decode(UsageWidget.Config.self, #"{"topic":"A b"}"#) }
        let list = try decode(StatusListWidget.Config.self, #"{"topic":"dev.services","placeholder":"No services"}"#)
        #expect(list.topic == Topic("dev.services"))
        #expect(list.placeholder == "No services")
        let usage = try decode(UsageWidget.Config.self, #"{"topic":"usage.ai","placeholder":"No data"}"#)
        #expect(usage.topic == Topic("usage.ai"))
        #expect(usage.placeholder == "No data")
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

    // Status List needs at least six columns and four rows.
    @MainActor @Test func builtInsAreRegistered() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let list = registry.sizeRule(for: "core.status-list")
        #expect(list?.allows(GridSize(columns: 6, rows: 4)) == true)
        #expect(list?.allows(GridSize(columns: 12, rows: 9)) == true)
        #expect(list?.allows(GridSize(columns: 5, rows: 4)) == false)
        #expect(list?.allows(GridSize(columns: 6, rows: 3)) == false)
    }
}
