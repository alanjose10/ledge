import CoreGraphics
import Foundation
import Testing
@testable import LedgeCore

@Suite struct SliderTests {
    private func config(_ json: String) throws -> SliderConfig {
        try JSONDecoder().decode(SliderConfig.self, from: Data(json.utf8))
    }

    // Checks the defaults of the label and of muteTap, the label cut and an empty label.
    @Test func configDecode() throws {
        let volume = try config(#"{"control":"volume","label":"Volume","muteTap":true}"#)
        #expect(volume == SliderConfig(control: .volume, label: "Volume", muteTap: true))
        let edge = try config(#"{"control":"edgeBrightness"}"#)
        #expect(edge.label == "Edge")
        #expect(edge.muteTap == false)
        #expect(try config(#"{"control":"volume"}"#).muteTap == true)
        let long = String(repeating: "a", count: 60)
        #expect(try config(#"{"control":"volume","label":"\#(long)"}"#).label.count == SliderConfig.maxLabelLength)
        #expect(try config(#"{"control":"volume","label":""}"#).label == "")
    }

    // Checks that each wrong config fails to decode.
    @Test(arguments: [
        "{}",
        #"{"control":"brightness"}"#,
        #"{"control":3}"#,
        #"{"control":"volume","label":5}"#,
        #"{"control":"volume","muteTap":"yes"}"#,
        #"{"control":"edgeBrightness","muteTap":true}"#,
    ])
    func configErrors(json: String) {
        #expect(throws: (any Error).self) { try config(json) }
    }

    // Checks that a tall tile is vertical, and that a wide tile and a square tile are horizontal.
    @Test func axisFromSize() {
        #expect(SliderMath.axis(for: CGSize(width: 120, height: 240)) == .vertical)
        #expect(SliderMath.axis(for: CGSize(width: 240, height: 120)) == .horizontal)
        #expect(SliderMath.axis(for: CGSize(width: 150, height: 150)) == .horizontal)
    }

    // Checks that a move up is positive on the vertical axis, and that the other axis has no effect.
    @Test func alongVertical() {
        #expect(SliderMath.along(CGPoint(x: 60, y: 200), CGPoint(x: 90, y: 150), axis: .vertical) == 50)
        #expect(SliderMath.along(CGPoint(x: 60, y: 200), CGPoint(x: 60, y: 230), axis: .vertical) == -30)
    }

    // Checks that a move right is positive on the horizontal axis, and that the other axis has no effect.
    @Test func alongHorizontal() {
        #expect(SliderMath.along(CGPoint(x: 100, y: 60), CGPoint(x: 140, y: 10), axis: .horizontal) == 40)
        #expect(SliderMath.along(CGPoint(x: 100, y: 60), CGPoint(x: 75, y: 60), axis: .horizontal) == -25)
    }

    // Checks the relative change with the dead zone taken off the drag distance.
    @Test func relativeChange() {
        #expect(SliderMath.level(start: 0.5, dx: 104, trackLength: 400, deadZone: 4) == 0.75)
    }

    // Checks that a drag inside the dead zone gives no jump and that the value grows after it.
    @Test func deadZoneNoJump() {
        for dx: CGFloat in [3, 4, -4] {
            #expect(SliderMath.level(start: 0.5, dx: dx, trackLength: 400, deadZone: 4) == 0.5)
        }
        #expect(abs(SliderMath.level(start: 0.5, dx: 5, trackLength: 400, deadZone: 4) - 0.5025) < 1e-9)
    }

    // Checks the clamp to 0...1 and the way back from the clamp.
    @Test func clampAndReturn() {
        #expect(SliderMath.level(start: 0.9, dx: 204, trackLength: 400, deadZone: 4) == 1.0)
        #expect(SliderMath.level(start: 0.9, dx: 1000, trackLength: 400, deadZone: 4) == 1)
        #expect(abs(SliderMath.level(start: 0.9, dx: 24, trackLength: 400, deadZone: 4) - 0.95) < 1e-9)
        #expect(SliderMath.level(start: 0.9, dx: -1000, trackLength: 400, deadZone: 4) == 0)
    }

    // Checks that a track length that is not usable gives the start value.
    @Test(arguments: [CGFloat(0), -5, .nan, .infinity])
    func badTrack(track: CGFloat) {
        #expect(SliderMath.level(start: 0.3, dx: 100, trackLength: track, deadZone: 4) == 0.3)
    }

    // Checks that a move of 4 points is a tap and a move of 5 points is not.
    @Test func tapRule() {
        #expect(SliderMath.isTap(from: .zero, to: CGPoint(x: 4, y: 0), deadZone: 4))
        #expect(!SliderMath.isTap(from: .zero, to: CGPoint(x: 5, y: 0), deadZone: 4))
        #expect(SliderMath.isTap(from: CGPoint(x: 1, y: 1), to: CGPoint(x: 1, y: 5), deadZone: 4))
    }

    private func layout(_ widgets: [PlacedWidget], second: [PlacedWidget]? = nil) -> ValidatedLayout {
        var pages = [ValidatedPage(name: "a", widgets: widgets)]
        if let second { pages.append(ValidatedPage(name: "b", widgets: second)) }
        return ValidatedLayout(grid: GridSize(columns: 16, rows: 4), pages: pages)
    }

    private func slider(_ json: String = #"{"control":"volume"}"#, problem: WidgetProblem? = nil, type: String = "core.slider") throws -> PlacedWidget {
        PlacedWidget(
            spec: WidgetSpec(id: "s", type: type, frame: GridFrame(x: 10, y: 3, w: 3, h: 1), config: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))),
            problem: problem)
    }

    private let metrics = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 16, rows: 4))

    // Checks the hit test inside the slider rectangle, outside it and in the 4-point inset.
    @Test func dragTargetHit() throws {
        let l = layout([try slider()])
        #expect(DragTargets.contains(CGPoint(x: 1700, y: 600), layout: l, pageIndex: 0, metrics: metrics))
        #expect(!DragTargets.contains(CGPoint(x: 1500, y: 600), layout: l, pageIndex: 0, metrics: metrics))
        #expect(!DragTargets.contains(CGPoint(x: 1602, y: 600), layout: l, pageIndex: 0, metrics: metrics))
    }

    // Checks that a bad config, a placed problem and another widget type are no drag target.
    @Test func dragTargetProblems() throws {
        let point = CGPoint(x: 1700, y: 600)
        #expect(!DragTargets.contains(point, layout: layout([try slider(#"{"control":"x"}"#)]), pageIndex: 0, metrics: metrics))
        #expect(!DragTargets.contains(point, layout: layout([try slider(problem: .overlaps("a"))]), pageIndex: 0, metrics: metrics))
        #expect(!DragTargets.contains(point, layout: layout([try slider(type: "core.button")]), pageIndex: 0, metrics: metrics))
    }

    // Checks that only the slider of the asked page counts and that a nil layout gives false.
    @Test func dragTargetPages() throws {
        let l = layout([], second: [try slider()])
        let point = CGPoint(x: 1700, y: 600)
        #expect(!DragTargets.contains(point, layout: l, pageIndex: 0, metrics: metrics))
        #expect(DragTargets.contains(point, layout: l, pageIndex: 1, metrics: metrics))
        #expect(!DragTargets.contains(point, layout: l, pageIndex: 5, metrics: metrics))
        #expect(!DragTargets.contains(point, layout: l, pageIndex: -1, metrics: metrics))
        #expect(!DragTargets.contains(point, layout: nil, pageIndex: 1, metrics: metrics))
    }
}
