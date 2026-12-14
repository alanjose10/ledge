import CoreGraphics
import Foundation
import Testing
@testable import LedgeCore

@Suite struct SideScrollTargetsTests {
    private let metrics = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 16, rows: 4))
    /// Inside the tile at x 10 to 13, row 3: the rectangle runs from x 1604 to 2076 and from y 544 to 716.
    private let inside = CGPoint(x: 1700, y: 600)

    private func layout(_ widgets: [PlacedWidget], second: [PlacedWidget]? = nil) -> ValidatedLayout {
        var pages = [ValidatedPage(name: "a", widgets: widgets)]
        if let second { pages.append(ValidatedPage(name: "b", widgets: second)) }
        return ValidatedLayout(grid: GridSize(columns: 16, rows: 4), pages: pages)
    }

    private func web(
        _ json: String = #"{"url":"https://a.b","sideScroll":true}"#, problem: WidgetProblem? = nil,
        type: String = "core.web"
    ) throws -> PlacedWidget {
        PlacedWidget(
            spec: WidgetSpec(
                id: "w", type: type, frame: GridFrame(x: 10, y: 3, w: 3, h: 1),
                config: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))),
            problem: problem)
    }

    // Checks the hit test inside the tile, outside it, in the 4-point inset and on the first point inside the inset.
    @Test func hitInsideOutsideAndEdge() throws {
        let l = layout([try web()])
        #expect(SideScrollTargets.contains(inside, layout: l, pageIndex: 0, metrics: metrics))
        #expect(SideScrollTargets.contains(CGPoint(x: 1604, y: 544), layout: l, pageIndex: 0, metrics: metrics))
        #expect(!SideScrollTargets.contains(CGPoint(x: 1500, y: 600), layout: l, pageIndex: 0, metrics: metrics))
        #expect(!SideScrollTargets.contains(CGPoint(x: 1602, y: 600), layout: l, pageIndex: 0, metrics: metrics))
        #expect(!SideScrollTargets.contains(CGPoint(x: 2076, y: 600), layout: l, pageIndex: 0, metrics: metrics))
    }

    // Checks that sideScroll false, an absent value and a value of the wrong type give no target.
    @Test(arguments: [
        #"{"url":"https://a.b","sideScroll":false}"#, #"{"url":"https://a.b"}"#,
        #"{"url":"https://a.b","sideScroll":"true"}"#, #"{"url":"https://a.b","sideScroll":1}"#, "[true]",
    ])
    func noTargetWithoutSwitch(json: String) throws {
        #expect(!SideScrollTargets.contains(inside, layout: layout([try web(json)]), pageIndex: 0, metrics: metrics))
    }

    // Checks that a tile with a placed problem and a tile of another type give no target.
    @Test func problemAndOtherTypeGiveNoTarget() throws {
        let overlap = layout([try web(problem: .overlaps("a"))])
        #expect(!SideScrollTargets.contains(inside, layout: overlap, pageIndex: 0, metrics: metrics))
        let button = layout([try web(type: "core.button")])
        #expect(!SideScrollTargets.contains(inside, layout: button, pageIndex: 0, metrics: metrics))
    }

    // Checks that only the tile of the asked page counts, and that a nil layout or a bad page index gives false.
    @Test func onlyCurrentPage() throws {
        let l = layout([], second: [try web()])
        #expect(!SideScrollTargets.contains(inside, layout: l, pageIndex: 0, metrics: metrics))
        #expect(SideScrollTargets.contains(inside, layout: l, pageIndex: 1, metrics: metrics))
        #expect(!SideScrollTargets.contains(inside, layout: l, pageIndex: 2, metrics: metrics))
        #expect(!SideScrollTargets.contains(inside, layout: l, pageIndex: -1, metrics: metrics))
        #expect(!SideScrollTargets.contains(inside, layout: nil, pageIndex: 1, metrics: metrics))
    }
}
