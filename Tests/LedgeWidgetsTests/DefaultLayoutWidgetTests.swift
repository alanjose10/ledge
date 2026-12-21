import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor @Suite struct DefaultLayoutWidgetTests {
    // The initial button has a valid size, a visible symbol and the same label as the menu item.
    @Test func defaultLayoutButton() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let layout = try LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let placed = layout.pages.flatMap(\.widgets)
        try #require(placed.count == 1)
        #expect(registry.problem(for: placed[0]) == nil)
        let config = try placed[0].spec.config.decode(ButtonWidget.Config.self)
        #expect(ButtonWidget.symbolName(config.icon) != nil)
        #expect(config.label == "Open Layout File")
        #expect(config.action == .openLayout)
        #expect(config.holdAction == nil)
        #expect(config.stateTopic == nil)
    }
}
