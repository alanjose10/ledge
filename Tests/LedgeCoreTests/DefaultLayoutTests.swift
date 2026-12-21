import Foundation
import Testing
@testable import LedgeCore

private func loadDefault() throws -> ValidatedLayout {
    try LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: { _ in .any }).get()
}

@Suite struct DefaultLayoutTests {
    // The initial page has one button at the center of the grid.
    @Test func firstPageHasOnlyTheLayoutButton() throws {
        let layout = try loadDefault()
        #expect(layout.grid == GridSize(columns: 32, rows: 9))
        #expect(layout.pages.map(\.name) == ["Main"])
        let placed = try #require(layout.pages.first).widgets
        try #require(placed.count == 1)
        #expect(placed[0].problem == nil)
        let button = placed[0].spec
        #expect(button.type == "core.button")
        #expect(button.frame == GridFrame(x: 13, y: 3, w: 6, h: 3))
        #expect(button.config["action"] == .object(["kind": .string("open-layout")]))
    }

    // A first start needs no timer, level control or Accessibility access.
    @Test func defaultNeedsNoControlsOrKeyEvents() throws {
        let layout = try loadDefault()
        #expect(LevelServices.wanted(layout).isEmpty)
        #expect(TimerRoster.entries(layout) == [:])
        #expect(!layout.needsAccessibility)
    }

    // The initial file has no command, external URL or app path.
    @Test func defaultLayoutHasNoExternalActions() throws {
        let layout = try loadDefault()
        for kind in ["open-app", "shell", "keystroke", "open-url", "multi", "shortcut"] {
            #expect(!layout.usesActionKind(kind), "The default layout uses the action kind \(kind).")
        }
    }
}
