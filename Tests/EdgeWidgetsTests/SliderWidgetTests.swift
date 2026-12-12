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

    // Checks that the registry size rule refuses 1x1 and accepts the tall and the wide sizes.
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
        for (w, h) in [(1, 2), (2, 1), (1, 3), (3, 1), (2, 2), (4, 2)] {
            #expect(try problem(w, h) == nil, "\(w)x\(h)")
        }
    }

    // Checks that the icon zone is the square of the short side at the bottom end of a tall pill.
    @Test func iconHitVerticalAtBottom() {
        let hit = SliderWidget.iconHit(tile: CGSize(width: 152, height: 352), axis: .vertical)
        #expect(hit == CGRect(x: 0, y: 200, width: 152, height: 152))
        #expect(hit.contains(CGPoint(x: 76, y: 300)))
        #expect(!hit.contains(CGPoint(x: 76, y: 40)))
    }

    // Checks that the icon zone is the square of the short side at the left end of a wide pill.
    @Test func iconHitHorizontalAtLeft() {
        let hit = SliderWidget.iconHit(tile: CGSize(width: 472, height: 172), axis: .horizontal)
        #expect(hit == CGRect(x: 0, y: 0, width: 172, height: 172))
        #expect(!hit.contains(CGPoint(x: 400, y: 86)))
    }

    // Checks that 1x2 and 3x1 tiles of the default grid are full pills, and that a 2x2 tile gets the cap, not a circle.
    @Test func cornerRadius() {
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 152, height: 352), unit: 1) == 76)
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 472, height: 172), unit: 1) == 86)
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 312, height: 352), unit: 1) == 86)
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 624, height: 704), unit: 2) == 172)
    }

    // Checks that the fill grows from the bottom of a tall pill and from the left of a wide pill.
    @Test func fillRect() {
        #expect(SliderWidget.fillRect(level: 0.42, in: CGSize(width: 100, height: 200), axis: .vertical)
            == CGRect(x: 0, y: 116, width: 100, height: 84))
        #expect(SliderWidget.fillRect(level: 0.25, in: CGSize(width: 400, height: 100), axis: .horizontal)
            == CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    // Checks that a level out of 0...1 or not a number gives a fill inside the pill.
    @Test func fillRectClamps() {
        let size = CGSize(width: 100, height: 200)
        #expect(SliderWidget.fillRect(level: 1.5, in: size, axis: .vertical) == CGRect(origin: .zero, size: size))
        #expect(SliderWidget.fillRect(level: -1, in: size, axis: .vertical).height == 0)
        #expect(SliderWidget.fillRect(level: .nan, in: size, axis: .horizontal).width == 0)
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
            axis: .horizontal, trackLength: 500, deadZone: dead)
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
            start: CGPoint(x: 2, y: 60), startLevel: 0.4, onIcon: true, muteTap: true, axis: .horizontal,
            trackLength: 500, deadZone: 4)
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
            start: CGPoint(x: 300, y: 60), startLevel: 0.4, onIcon: false, muteTap: true, axis: .horizontal,
            trackLength: 0, deadZone: 4)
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
            start: newStart, startLevel: 0.4, onIcon: false, muteTap: true, axis: .horizontal, trackLength: 500,
            deadZone: dead)
        #expect(fresh.change(to: newStart) == nil)
        #expect(fresh.end(at: newStart, tile: tile) == .nothing)
    }

    // A tall pill of 152x352 with the touch in the middle of the track.
    private func vertical(onIcon: Bool = false, level: Double = 0.4) -> SliderGesture {
        SliderGesture(
            start: CGPoint(x: 76, y: onIcon ? 280 : 150), startLevel: level, onIcon: onIcon, muteTap: true,
            axis: .vertical, trackLength: 312, deadZone: dead)
    }

    // Checks that a drag up past the dead zone raises the level of a vertical slider.
    @Test func verticalDragUpRaises() {
        var g = vertical()
        let step = g.change(to: CGPoint(x: 76, y: 150 - 4 - 78))
        #expect(step != nil && abs(step! - 0.65) < 1e-9)
        guard case .final(let value) = g.end(at: CGPoint(x: 76, y: 150 - 4 - 78), tile: CGSize(width: 152, height: 352))
        else {
            Issue.record("Expected final")
            return
        }
        #expect(abs(value - 0.65) < 1e-9)
    }

    // Checks that a drag down past the dead zone lowers the level of a vertical slider.
    @Test func verticalDragDownLowers() {
        var g = vertical()
        let step = g.change(to: CGPoint(x: 76, y: 150 + 4 + 78))
        #expect(step != nil && abs(step! - 0.15) < 1e-9)
    }

    // Checks that a tap on a vertical slider sends nothing and offers no level.
    @Test func verticalTapSendsNothing() {
        var g = vertical()
        #expect(g.change(to: CGPoint(x: 78, y: 147)) == nil)
        #expect(g.end(at: CGPoint(x: 78, y: 147), tile: CGSize(width: 152, height: 352)) == .nothing)
    }

    // Checks that a sideways move alone on a vertical slider sends nothing.
    @Test func verticalSidewaysMoveSendsNothing() {
        var g = vertical()
        #expect(g.change(to: CGPoint(x: 140, y: 150)) == nil)
        #expect(g.end(at: CGPoint(x: 140, y: 150), tile: CGSize(width: 152, height: 352)) == .nothing)
    }

    // Checks that a tap on the icon at the bottom of a vertical volume slider toggles the mute.
    @Test func verticalIconTapTogglesMute() {
        let tile = CGSize(width: 152, height: 352)
        let start = CGPoint(x: 76, y: 280)
        #expect(SliderWidget.iconHit(tile: tile, axis: .vertical).contains(start))
        var g = vertical(onIcon: true)
        #expect(g.change(to: CGPoint(x: 77, y: 281)) == nil)
        #expect(g.end(at: CGPoint(x: 77, y: 281), tile: tile) == .toggleMute)
    }
}
