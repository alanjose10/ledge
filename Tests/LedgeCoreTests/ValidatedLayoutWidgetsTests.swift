import Testing
@testable import LedgeCore

@Suite struct ValidatedLayoutWidgetsTests {
    private func placed(_ id: String, _ type: String, problem: WidgetProblem? = nil) -> PlacedWidget {
        PlacedWidget(spec: WidgetSpec(id: id, type: type, frame: GridFrame(x: 0, y: 0, w: 1, h: 1)), problem: problem)
    }

    // Checks that the helper filters by type across pages, keeps the order and keeps problem widgets.
    @Test func widgetsOfType() {
        let layout = ValidatedLayout(grid: GridSize(columns: 4, rows: 4), pages: [
            ValidatedPage(name: "a", widgets: [placed("a1", "core.timer"), placed("a2", "core.button"), placed("a3", "core.timer", problem: .outOfBounds)]),
            ValidatedPage(name: "b", widgets: [placed("b1", "core.timer")]),
        ])
        let timers = layout.widgets(ofType: "core.timer")
        #expect(timers.map(\.spec.id) == ["a1", "a3", "b1"])
        #expect(timers[1].problem == .outOfBounds)
        #expect(layout.widgets(ofType: "core.none").isEmpty)
    }
}
