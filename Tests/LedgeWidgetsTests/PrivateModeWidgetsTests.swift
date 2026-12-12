import CoreGraphics
import SwiftUI
import Testing
import LedgeCore
@testable import LedgeWidgets

private struct NoActions: ActionDispatching {
    func run(_ action: Action) async -> Result<Void, ActionError> { .success(()) }
}

private func web(_ config: JSONValue) -> PlacedWidget {
    PlacedWidget(
        spec: WidgetSpec(id: "web", type: WebWidget.type, frame: GridFrame(x: 0, y: 0, w: 2, h: 1), config: config),
        problem: nil)
}

@MainActor @Suite struct PrivateModeWidgetsTests {
    private let metrics = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 16, rows: 4))

    // Checks that with no web pages the web type keeps its size rule and its config check, and makes a view.
    @Test func webTypeStaysWithNoPages() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        guard case .atLeast(let minimum)? = registry.sizeRule(for: WebWidget.type) else {
            Issue.record("the web type has no atLeast size rule")
            return
        }
        #expect(minimum == GridSize(columns: 2, rows: 1))
        let good = web(.object(["url": .string("https://example.com")]))
        #expect(registry.problem(for: good) == nil)
        let result = registry.makeView(for: good, metrics: metrics, actions: NoActions(), state: StateStore())
        if case .failure(let problem) = result { Issue.record("Unexpected problem \(problem)") }
        // A bad config is still a layout problem, as with the real widget.
        guard case .badConfig? = registry.problem(for: web(.object(["url": .string("ftp://x")]))) else {
            Issue.record("Expected badConfig")
            return
        }
    }

    // Only a real web tile stays loaded on a page that does not show; the private-mode tile and other types do not.
    @Test func onlyRealWebTileStaysLoadedOffPage() {
        let real = WidgetRegistry()
        registerBuiltIns(real)
        let off = WidgetRegistry()
        registerBuiltIns(off, loadsWebPages: false)
        #expect(real.keepsLoaded(type: WebWidget.type))
        #expect(!off.keepsLoaded(type: WebWidget.type))
        #expect(!real.keepsLoaded(type: ClockWidget.type))
        #expect(!real.keepsLoaded(type: "core.none"))
    }

    // Checks the fixed text of the tile.
    @Test func offText() {
        #expect(WebWidget.offText == "Web pages are off in private mode.")
    }
}
