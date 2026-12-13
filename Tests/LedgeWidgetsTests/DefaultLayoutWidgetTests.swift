import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor @Suite struct DefaultLayoutWidgetTests {
    // Checks the default layout against the size rules of the built-in widgets: zero problems.
    @Test func defaultLayoutHasNoProblemWithRealSizeRules() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let layout = try LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let placed = layout.pages.flatMap(\.widgets)
        #expect(placed.count == 8)
        for widget in placed {
            #expect(widget.problem == nil, "The widget \(widget.spec.id) has a problem.")
        }
    }

    // Checks that each widget config decodes with the config type of its widget.
    @Test func defaultConfigsDecode() throws {
        let layout = try LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: { _ in .any }).get()
        for spec in layout.pages.flatMap(\.widgets).map(\.spec) {
            switch spec.type {
            case ButtonWidget.type: _ = try spec.config.decode(ButtonWidget.Config.self)
            case TextWidget.type: _ = try spec.config.decode(TextWidget.Config.self)
            case ClockWidget.type: _ = try spec.config.decode(ClockWidget.Config.self)
            case ClaudeSessionsWidget.type: _ = try spec.config.decode(ClaudeSessionsWidget.Config.self)
            case NowPlayingWidget.type: _ = try spec.config.decode(NowPlayingWidget.Config.self)
            default: Issue.record("The default layout has an unexpected type \(spec.type).")
            }
        }
    }

    // Checks that the value from the placeholder command shows as text in the text tile.
    @Test func placeholderValueShowsAsText() {
        #expect(TextWidget.content(from: .string("Hello")) == TextWidget.Content(text: "Hello"))
    }
}
