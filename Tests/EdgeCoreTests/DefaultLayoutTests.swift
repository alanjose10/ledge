import Foundation
import Testing
@testable import EdgeCore

@Suite struct DefaultLayoutTests {
    // Checks that the default layout loads with no problem and that each button has a supported action.
    @Test func defaultLayoutIsValid() throws {
        let result = LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: { _ in .any })
        let layout = try result.get()
        #expect(layout.grid == GridSize(columns: 16, rows: 4))
        #expect(layout.pages.map(\.name) == ["Main"])

        let widgets = try #require(layout.pages.first).widgets
        #expect(widgets.allSatisfy { $0.problem == nil })
        #expect(widgets.map(\.spec.type) == ["core.clock", "core.button", "core.button"])
        #expect(widgets.map(\.spec.frame) == [
            GridFrame(x: 0, y: 0, w: 4, h: 2),
            GridFrame(x: 4, y: 0, w: 1, h: 1),
            GridFrame(x: 5, y: 0, w: 1, h: 1),
        ])

        let buttons = widgets.filter { $0.spec.type == "core.button" }.map(\.spec.config)
        let actions = try buttons.map { try #require($0["action"]).decode(Action.self) }
        for action in actions {
            if case .unsupported = action { Issue.record("The action kind \(action.kind) is not supported.") }
        }
        #expect(actions == [
            .openApp(bundleID: "com.apple.Safari", path: nil),
            .openApp(bundleID: "com.apple.Terminal", path: nil),
        ])
        #expect(buttons.map { $0["icon"] } == [.string("safari"), .string("terminal")])
    }
}
