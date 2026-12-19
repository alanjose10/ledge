import CoreGraphics
import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor @Suite struct SliderWidgetTests {
    private func placed(_ config: String, w: Int = 2, h: Int = 1) throws -> PlacedWidget {
        PlacedWidget(
            spec: WidgetSpec(
                id: "s", type: "core.slider", frame: GridFrame(x: 0, y: 0, w: w, h: h),
                config: try JSONDecoder().decode(JSONValue.self, from: Data(config.utf8))),
            problem: nil)
    }

    // Checks that the registry size rule accepts the tall (2x4 or larger) and the wide (4x2 or larger) sizes only.
    @Test func sizeRule() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        func layout(_ w: Int, _ h: Int) -> Data {
            Data(#"{"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"a","widgets":[{"id":"s","type":"core.slider","frame":[0,0,\#(w),\#(h)],"config":{"control":"volume"}}]}]}"#.utf8)
        }
        func problem(_ w: Int, _ h: Int) throws -> WidgetProblem? {
            try LayoutLoader.load(layout(w, h), sizeRule: registry.sizeRule(for:)).get().pages[0].widgets[0].problem
        }
        for (w, h) in [(1, 1), (2, 2), (3, 3), (2, 3), (3, 2), (1, 4), (4, 1)] {
            #expect(try problem(w, h) == .unsupportedSize, "\(w)x\(h)")
        }
        for (w, h) in [(2, 4), (4, 2), (2, 6), (6, 2), (4, 4), (8, 4), (2, 9)] {
            #expect(try problem(w, h) == nil, "\(w)x\(h)")
        }
    }

    // Checks that the icon zone is at the bottom and excludes the edge of the pill.
    @Test func iconHitVerticalAtBottom() {
        let hit = SliderWidget.iconHit(tile: CGSize(width: 152, height: 352), axis: .vertical)
        #expect(!hit.contains(CGPoint(x: 12, y: 276)))
        #expect(hit.contains(CGPoint(x: 76, y: 300)))
        #expect(!hit.contains(CGPoint(x: 76, y: 40)))
    }

    // Checks that the icon zone is on the left and excludes the edge of the pill.
    @Test func iconHitHorizontalAtLeft() {
        let hit = SliderWidget.iconHit(tile: CGSize(width: 472, height: 172), axis: .horizontal)
        #expect(hit.contains(CGPoint(x: 86, y: 86)))
        #expect(!hit.contains(CGPoint(x: 86, y: 12)))
        #expect(!hit.contains(CGPoint(x: 400, y: 86)))
    }

    // Checks that 1x2 and 3x1 tiles of the default grid are full pills, and that a 2x2 tile gets the cap, not a circle.
    @Test func cornerRadius() {
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 152, height: 352), unit: 1) == 76)
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 472, height: 172), unit: 1) == 86)
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 312, height: 352), unit: 1) == 86)
        #expect(SliderGeometry.cornerRadius(for: CGSize(width: 624, height: 704), unit: 2) == 172)
    }

    // Checks handle travel, drag feedback and space for the percent at both display scales.
    @Test func handleAndReadout() {
        for unit: CGFloat in [1, 0.5] {
            for (width, height) in [(312, 152), (152, 312), (72, 232)] {
                let size = CGSize(width: CGFloat(width) * unit, height: CGFloat(height) * unit)
                let axis = SliderMath.axis(for: size)
                let vertical = axis == .vertical
                let bounds = CGRect(origin: .zero, size: size)
                for level in [0.0, 0.25, 0.5, 0.66, 0.67, 0.68, 0.95, 1.0] {
                    let marks = SliderWidget.Marks(level: level, size: size, axis: axis, unit: unit)
                    let handle = marks.handle(active: true)
                    let idle = marks.handle(active: false)
                    #expect(bounds.contains(handle))
                    #expect(handle.contains(idle))
                    #expect(handle != idle)
                    #expect(!handle.intersects(marks.readout))
                    #expect(bounds.contains(marks.readout))
                    if level == 0.25 {
                        #expect((vertical ? handle.midY : handle.midX) == (vertical ? size.height * 0.75 : size.width * 0.25))
                    }
                }
            }
        }
    }

    // Checks that a tap on the handle cannot mute audio where the handle crosses the speaker.
    @Test func handleOverSpeaker() {
        let size = CGSize(width: 312, height: 152)
        let marks = SliderWidget.Marks(level: 0.25, size: size, axis: .horizontal, unit: 1)
        let icon = SliderWidget.iconHit(tile: size, axis: .horizontal)
        #expect(!marks.hitsSpeaker(CGPoint(x: 78, y: 76), icon: icon))
        #expect(marks.hitsSpeaker(CGPoint(x: 58, y: 76), icon: icon))
    }

    // Checks that VoiceOver distinguishes mute from zero volume and a device error.
    @Test func accessibleLevel() {
        let muted = entry(LevelTopicValue.volume(level: 0.42, muted: true), at: 1)
        let silent = entry(LevelTopicValue.volume(level: 0, muted: false), at: 1)
        #expect(display(muted).accessibilityValue == "Muted, 42%")
        #expect(display(silent).accessibilityValue == "0%")
        #expect(display(nil, control: .edgeBrightness).accessibilityValue == "Edge does not answer")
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

    private func brightness(_ level: Double) -> JSONValue {
        .object(["level": .number(level)])
    }

    private func entry(_ value: JSONValue, at seconds: TimeInterval) -> StateEntry {
        StateEntry(topic: LevelControl.edgeBrightness.topic, value: value, updatedAt: Date(timeIntervalSince1970: seconds))
    }

    private func display(
        _ entry: StateEntry?, drag: Double? = nil, lift: SliderLift? = nil, now: TimeInterval = 100,
        control: LevelControl = .volume
    ) -> SliderWidget.Display {
        SliderWidget.display(entry: entry, dragLevel: drag, lift: lift, now: now, control: control)
    }

    // Checks that a drag level replaces the reading level and that a problem shows the text of the control.
    @Test func displayRule() {
        let reading = entry(LevelTopicValue.volume(level: 0.42, muted: false), at: 1)
        let problem = entry(LevelTopicValue.noVolumeControl, at: 1)
        #expect(display(reading) == .init(level: 0.42, muted: false, problem: nil))
        #expect(display(reading, drag: 0.7) == .init(level: 0.7, muted: false, problem: nil))
        #expect(display(problem).problem == "No volume control")
        #expect(display(problem, drag: 0.7, control: .edgeBrightness).problem == "Edge does not answer")
    }

    // Checks that after the lift the pill keeps the drag level up to 1 s while the topic does not change.
    @Test func liftHoldsUntilLimit() {
        let before = entry(brightness(0.3), at: 1)
        let lift = SliderLift(level: 0.8, time: 50, entry: before)
        #expect(display(before, lift: lift, now: 50).level == 0.8)
        #expect(display(before, lift: lift, now: 50.999).level == 0.8)
        #expect(display(before, lift: lift, now: 51).level == 0.3)
        #expect(display(before, lift: lift, now: 49).level == 0.3)
    }

    // Checks that the next topic update ends the hold at once, also with the same level text in a new entry.
    @Test func topicUpdateEndsHold() {
        let before = entry(brightness(0.3), at: 1)
        let lift = SliderLift(level: 0.8, time: 50, entry: before)
        let readBack = entry(brightness(0.79), at: 2)
        #expect(display(readBack, lift: lift, now: 50.2).level == 0.79)
        let again = entry(brightness(0.3), at: 3)
        #expect(display(again, lift: lift, now: 50.2).level == 0.3)
        #expect(display(nil, lift: lift, now: 50.2).problem != nil)
    }

    // Checks that a new drag level wins over the hold, and that a problem shows over the hold.
    @Test func dragAndProblemWinOverHold() {
        let before = entry(brightness(0.3), at: 1)
        #expect(display(before, drag: 0.5, lift: SliderLift(level: 0.8, time: 50, entry: before), now: 50.1).level == 0.5)
        let problem = entry(LevelTopicValue.noAnswer, at: 1)
        let held = display(problem, lift: SliderLift(level: 0.8, time: 50, entry: problem), now: 50.1)
        #expect(held.problem != nil)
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

    // Checks that a drag that starts on the icon with muteTap sets the level as a track drag does, and does not mute.
    @Test func iconDragSetsLevel() {
        var g = gesture(onIcon: true)
        let step = g.change(to: CGPoint(x: 84, y: 60))
        #expect(step != nil && abs(step! - 0.5) < 1e-9)
        let end = g.end(at: CGPoint(x: 134, y: 60), tile: tile)
        guard case .final(let value) = end else {
            Issue.record("Expected final, got \(end)")
            return
        }
        #expect(abs(value - 0.6) < 1e-9)
    }

    // Checks that a move across the axis from the icon neither mutes nor sets a level.
    @Test func iconCrossMoveSendsNothing() {
        var g = gesture(onIcon: true)
        #expect(g.change(to: CGPoint(x: 30, y: 110)) == nil)
        #expect(g.end(at: CGPoint(x: 30, y: 110), tile: tile) == .nothing)
        var back = gesture(onIcon: true)
        #expect(back.change(to: CGPoint(x: 30, y: 110)) == nil)
        #expect(back.end(at: CGPoint(x: 31, y: 60), tile: tile) == .nothing)
    }

    // Checks a drag from low volume outside the speaker target on both axes.
    @Test(arguments: [
        (CGSize(width: 152, height: 352), SliderAxis.vertical, CGPoint(x: 76, y: 330), CGPoint(x: 76, y: 230)),
        (CGSize(width: 472, height: 172), SliderAxis.horizontal, CGPoint(x: 29, y: 86), CGPoint(x: 129, y: 86)),
    ])
    func lowVolumeDragFromFillEnd(tile: CGSize, axis: SliderAxis, start: CGPoint, to: CGPoint) {
        #expect(SliderMath.axis(for: tile) == axis)
        let onIcon = SliderWidget.iconHit(tile: tile, axis: axis).contains(start)
        #expect(!onIcon)
        let length = axis == .vertical ? tile.height : tile.width
        var g = SliderGesture(
            start: start, startLevel: 0.0625, onIcon: onIcon, muteTap: true, axis: axis, trackLength: length - 40,
            deadZone: dead)
        let step = g.change(to: to)
        #expect(step != nil && step! > 0.2)
        guard case .final(let value) = g.end(at: to, tile: tile) else {
            Issue.record("Expected final")
            return
        }
        #expect(value > 0.2)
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

    /// The point of the mouse up that cancels a held press (`PanelTouchSink`, `.cancelPress`).
    private let far = CGPoint(x: -10000, y: -10000)

    // Checks that a held press that ends at the far cancel point sets no level on a wide pill.
    @Test func farEndSetsNothingHorizontal() {
        var g = gesture(onIcon: false)
        #expect(g.end(at: far, tile: tile) == .nothing)
        var wiggle = gesture(onIcon: false)
        #expect(wiggle.change(to: CGPoint(x: 302, y: 61)) == nil)
        #expect(wiggle.end(at: far, tile: tile) == .nothing)
    }

    // Checks that a held press that ends at the far cancel point sets no level on a tall pill.
    @Test func farEndSetsNothingVertical() {
        let tall = CGSize(width: 152, height: 352)
        var g = vertical()
        #expect(g.end(at: far, tile: tall) == .nothing)
        var wiggle = vertical()
        #expect(wiggle.change(to: CGPoint(x: 77, y: 148)) == nil)
        #expect(wiggle.end(at: far, tile: tall) == .nothing)
    }

    // Checks that a held press on the speaker icon that ends at the far cancel point does not toggle the mute.
    @Test func farEndOnIconTogglesNothing() {
        var wide = gesture(onIcon: true)
        #expect(wide.end(at: far, tile: tile) == .nothing)
        var tall = vertical(onIcon: true)
        #expect(tall.end(at: far, tile: CGSize(width: 152, height: 352)) == .nothing)
    }

    // Checks that a still hold with no move sets nothing, also when the end point is past the dead zone in the tile.
    @Test func endPointAloneStartsNoDrag() {
        var g = gesture(onIcon: false)
        #expect(g.end(at: CGPoint(x: 500, y: 60), tile: tile) == .nothing)
        var tall = vertical()
        #expect(tall.end(at: CGPoint(x: 76, y: 20), tile: CGSize(width: 152, height: 352)) == .nothing)
    }

    // Checks that a real drag that ends at a point outside the tile sends the last level of the drag.
    @Test func dragEndingOutsideKeepsLastLevel() {
        var g = gesture(onIcon: false)
        let step = g.change(to: CGPoint(x: 354, y: 60))
        #expect(step != nil && abs(step! - 0.5) < 1e-9)
        let end = g.end(at: far, tile: tile)
        guard case .final(let value) = end else {
            Issue.record("Expected final, got \(end)")
            return
        }
        #expect(abs(value - 0.5) < 1e-9)
    }
}
