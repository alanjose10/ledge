import CoreGraphics
import Foundation
import Testing
import EdgeCore
@testable import EdgeWidgets

@MainActor @Suite struct SliderWidgetTests {
    private func placed(_ config: String, w: Int = 2, h: Int = 1) throws -> PlacedWidget {
        PlacedWidget(
            spec: WidgetSpec(
                id: "s", type: "core.slider", frame: GridFrame(x: 0, y: 0, w: w, h: h),
                config: try JSONDecoder().decode(JSONValue.self, from: Data(config.utf8))),
            problem: nil)
    }

    // Checks that the registry size rules refuse 1x1 and accept 2x1, 3x1 and 4x2.
    @Test func sizeRule() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        func layout(_ w: Int, _ h: Int) -> Data {
            Data(#"{"version":1,"grid":{"columns":16,"rows":4},"pages":[{"name":"a","widgets":[{"id":"s","type":"core.slider","frame":[0,0,\#(w),\#(h)],"config":{"control":"volume"}}]}]}"#.utf8)
        }
        func problem(_ w: Int, _ h: Int) throws -> WidgetProblem? {
            try LayoutLoader.load(layout(w, h), sizeRule: registry.sizeRule(for:)).get().pages[0].widgets[0].problem
        }
        #expect(try problem(1, 1) == .unsupportedSize)
        #expect(try problem(2, 1) == nil)
        #expect(try problem(3, 1) == nil)
        #expect(try problem(4, 2) == nil)
    }

    // Checks that a control that is not a level control gives an error tile.
    @Test func badConfigIsErrorTile() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        guard case .badConfig? = registry.problem(for: try placed(#"{"control":"x"}"#)) else {
            Issue.record("Expected badConfig for the control x")
            return
        }
        #expect(registry.problem(for: try placed(#"{"control":"volume"}"#)) == nil)
    }

    // Checks the icon of each volume range, the muted icon and the brightness icon.
    @Test func symbols() {
        #expect(SliderWidget.symbol(control: .volume, level: 0.1, muted: false) == "speaker.wave.1")
        #expect(SliderWidget.symbol(control: .volume, level: 0.5, muted: false) == "speaker.wave.2")
        #expect(SliderWidget.symbol(control: .volume, level: 0.9, muted: false) == "speaker.wave.3")
        #expect(SliderWidget.symbol(control: .volume, level: 0.9, muted: true) == "speaker.slash")
        #expect(SliderWidget.symbol(control: .edgeBrightness, level: 0.2, muted: false) == "sun.max")
    }

    // Checks the percent text at the rounding point and at both ends.
    @Test func percent() {
        #expect(SliderWidget.percentText(0.424) == "42%")
        #expect(SliderWidget.percentText(1) == "100%")
        #expect(SliderWidget.percentText(0) == "0%")
    }

    // Checks that a drag level replaces the reading level and that a problem shows the text of the control.
    @Test func displayRule() {
        let reading = LevelReading.level(0.42, muted: false)
        #expect(SliderWidget.display(reading: reading, dragLevel: nil, control: .volume)
            == .init(level: 0.42, muted: false, problem: nil))
        #expect(SliderWidget.display(reading: reading, dragLevel: 0.7, control: .volume)
            == .init(level: 0.7, muted: false, problem: nil))
        #expect(SliderWidget.display(reading: .problem, dragLevel: nil, control: .volume).problem == "No volume control")
        #expect(SliderWidget.display(reading: .problem, dragLevel: 0.7, control: .edgeBrightness).problem == "Edge does not answer")
    }
}

@Suite struct SliderGestureTests {
    private let tile = CGSize(width: 600, height: 120)
    private let dead: CGFloat = 4

    private func gesture(onIcon: Bool, muteTap: Bool = true, level: Double = 0.4) -> SliderGesture {
        SliderGesture(
            start: CGPoint(x: onIcon ? 30 : 300, y: 60), startLevel: level, onIcon: onIcon, muteTap: muteTap,
            trackLength: 500, deadZone: dead)
    }

    // Checks that a tap off the icon sends nothing and never offers a level.
    @Test func tapOnTrackSendsNothing() {
        var g = gesture(onIcon: false)
        #expect(g.change(to: CGPoint(x: 302, y: 61)) == nil)
        #expect(g.end(at: CGPoint(x: 302, y: 61), tile: tile) == .nothing)
        var still = gesture(onIcon: false)
        #expect(still.end(at: CGPoint(x: 300, y: 60), tile: tile) == .nothing)
    }

    // Checks that a drag past the dead zone offers a level and sends the last level at the end.
    @Test func dragOnTrackSetsLevel() {
        var g = gesture(onIcon: false)
        let step = g.change(to: CGPoint(x: 354, y: 60))
        #expect(step != nil && abs(step! - 0.5) < 1e-9)
        let end = g.end(at: CGPoint(x: 404, y: 60), tile: tile)
        guard case .final(let value) = end else {
            Issue.record("Expected final, got \(end)")
            return
        }
        #expect(abs(value - 0.6) < 1e-9)
    }

    // Checks that a drag that leaves the dead zone and comes back still sends a final level.
    @Test func dragBackIntoDeadZoneStillFinal() {
        var g = gesture(onIcon: false)
        _ = g.change(to: CGPoint(x: 340, y: 60))
        _ = g.change(to: CGPoint(x: 301, y: 60))
        let end = g.end(at: CGPoint(x: 301, y: 60), tile: tile)
        guard case .final(let value) = end else {
            Issue.record("Expected final, got \(end)")
            return
        }
        #expect(abs(value - 0.4) < 1e-9)
    }

    // Checks that a drag to the left lowers the level and that the level stays in 0...1.
    @Test func dragClamps() {
        var g = gesture(onIcon: false, level: 0.1)
        #expect(g.change(to: CGPoint(x: 0, y: 60)) == 0)
        var h = gesture(onIcon: false, level: 0.9)
        #expect(h.change(to: CGPoint(x: 600, y: 60)) == 1)
    }

    // Checks that a vertical move alone sends nothing.
    @Test func verticalMoveSendsNothing() {
        var g = gesture(onIcon: false)
        #expect(g.change(to: CGPoint(x: 300, y: 110)) == nil)
        #expect(g.end(at: CGPoint(x: 300, y: 110), tile: tile) == .nothing)
    }

    // Checks that a tap on the icon with muteTap toggles the mute and offers no level.
    @Test func iconTapTogglesMute() {
        var g = gesture(onIcon: true)
        #expect(g.change(to: CGPoint(x: 31, y: 60)) == nil)
        #expect(g.end(at: CGPoint(x: 31, y: 60), tile: tile) == .toggleMute)
    }

    // Checks that a drag that starts on the icon with muteTap changes nothing, also when it returns to the icon.
    @Test func iconDragSendsNothing() {
        var g = gesture(onIcon: true)
        #expect(g.change(to: CGPoint(x: 200, y: 60)) == nil)
        #expect(g.end(at: CGPoint(x: 200, y: 60), tile: tile) == .nothing)
        var back = gesture(onIcon: true)
        _ = back.change(to: CGPoint(x: 200, y: 60))
        #expect(back.end(at: CGPoint(x: 30, y: 60), tile: tile) == .nothing)
    }

    // Checks that a tap on the icon ends outside the tile sends nothing.
    @Test func iconTapEndingOutsideTileSendsNothing() {
        var g = SliderGesture(
            start: CGPoint(x: 2, y: 60), startLevel: 0.4, onIcon: true, muteTap: true, trackLength: 500, deadZone: 4)
        #expect(g.end(at: CGPoint(x: -1, y: 60), tile: tile) == .nothing)
    }

    // Checks that a start on the icon without muteTap acts as a track drag, and that its tap sends nothing.
    @Test func iconWithoutMuteTapIsTrack() {
        var tap = gesture(onIcon: true, muteTap: false)
        #expect(tap.end(at: CGPoint(x: 30, y: 60), tile: tile) == .nothing)
        var drag = gesture(onIcon: true, muteTap: false)
        #expect(drag.change(to: CGPoint(x: 130, y: 60)) != nil)
        if case .final = drag.end(at: CGPoint(x: 130, y: 60), tile: tile) {} else { Issue.record("Expected final") }
    }

    // Checks that a bad track length gives no change of the level.
    @Test func zeroTrackKeepsLevel() {
        var g = SliderGesture(
            start: CGPoint(x: 300, y: 60), startLevel: 0.4, onIcon: false, muteTap: true, trackLength: 0, deadZone: 4)
        let step = g.change(to: CGPoint(x: 400, y: 60))
        #expect(step == 0.4)
    }

    // Checks that a stale dragged gesture does not own a new touch, so a tap at another point sends nothing.
    @Test func staleGestureDoesNotOwnNewTouch() {
        var stale = gesture(onIcon: false)
        _ = stale.change(to: CGPoint(x: 400, y: 60))
        let newStart = CGPoint(x: 100, y: 60)
        #expect(!stale.continues(touchStartingAt: newStart))
        #expect(stale.continues(touchStartingAt: CGPoint(x: 300, y: 60)))
        var fresh = SliderGesture(
            start: newStart, startLevel: 0.4, onIcon: false, muteTap: true, trackLength: 500, deadZone: dead)
        #expect(fresh.change(to: newStart) == nil)
        #expect(fresh.end(at: newStart, tile: tile) == .nothing)
    }
}
