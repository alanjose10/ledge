import Foundation
import Testing
@testable import LedgeCore

@Suite struct TypingGateTests {
    private typealias Gate = TypingGate<String>

    /// A gate with the tiles "a" and "b" opted in, and "c" not.
    private func gate() -> Gate {
        var gate = Gate()
        _ = gate.setOptIn("a", true)
        _ = gate.setOptIn("b", true)
        _ = gate.setOptIn("c", false)
        return gate
    }

    /// A gate in typing mode on tile "a", started at time 100.
    private func typing() -> Gate {
        var gate = gate()
        _ = gate.tap(on: "a", at: 99.5)
        _ = gate.focusIn("a", at: 100)
        return gate
    }

    // Checks that a focus 0.5 s after a tap on the same tile starts typing mode on that tile.
    @Test func focusSoonAfterTapStarts() {
        var gate = gate()
        #expect(gate.tap(on: "a", at: 10) == nil)
        #expect(gate.focusIn("a", at: 10.5) == .started("a"))
        #expect(gate.activeTile == "a")
    }

    // Checks that a focus exactly 1 s after the tap still starts typing mode.
    @Test func focusAtOneSecondStarts() {
        var gate = gate()
        _ = gate.tap(on: "a", at: 10)
        #expect(gate.focusIn("a", at: 11) == .started("a"))
    }

    // Checks that a focus 1.2 s after the tap does not start typing mode.
    @Test func focusAfterOnePointTwoSecondsDoesNotStart() {
        var gate = gate()
        _ = gate.tap(on: "a", at: 10)
        #expect(gate.focusIn("a", at: 11.2) == nil)
        #expect(gate.activeTile == nil)
    }

    // Checks that a page that focuses a field with no tap gets nothing.
    @Test func focusWithoutTapDoesNotStart() {
        var gate = gate()
        #expect(gate.focusIn("a", at: 10) == nil)
        #expect(gate.activeTile == nil)
    }

    // Checks that a tap on one tile does not let a different tile start typing mode.
    @Test func tapOnOtherTileDoesNotStart() {
        var gate = gate()
        _ = gate.tap(on: "b", at: 10)
        #expect(gate.focusIn("a", at: 10.2) == nil)
        _ = gate.tap(on: nil, at: 20)
        #expect(gate.focusIn("a", at: 20.2) == nil)
    }

    // Checks that a focus time before the tap time does not start typing mode.
    @Test func focusBeforeTapDoesNotStart() {
        var gate = gate()
        _ = gate.tap(on: "a", at: 10)
        #expect(gate.focusIn("a", at: 9.5) == nil)
    }

    // Checks that a tile without opt-in never starts, also with a tap just before the focus.
    @Test func tileWithoutOptInNeverStarts() {
        var gate = gate()
        _ = gate.tap(on: "c", at: 10)
        #expect(gate.focusIn("c", at: 10.1) == nil)
        _ = gate.tap(on: "unknown", at: 20)
        #expect(gate.focusIn("unknown", at: 20.1) == nil)
        #expect(gate.activeTile == nil)
    }

    // Checks that one tap starts typing mode once only: a later focus needs a new tap.
    @Test func tapIsUsedOnce() {
        var gate = gate()
        _ = gate.tap(on: "a", at: 10)
        #expect(gate.focusIn("a", at: 10.1) == .started("a"))
        #expect(gate.focusOut("a") == .ended("a", .focusOut))
        #expect(gate.focusIn("a", at: 10.3) == nil)
    }

    // Checks that a focus out of the active tile ends typing mode, and a focus out of another tile does not.
    @Test func focusOutEnds() {
        var gate = typing()
        #expect(gate.focusOut("b") == nil)
        #expect(gate.focusOut("a") == .ended("a", .focusOut))
        #expect(gate.activeTile == nil)
    }

    // Checks that Esc and Return end typing mode, and that another key does not.
    @Test func escapeAndReturnEnd() {
        var escape = typing()
        #expect(escape.key(.other, at: 101) == nil)
        #expect(escape.key(.escape, at: 102) == .ended("a", .escape))
        var enter = typing()
        #expect(enter.key(.return, at: 101) == .ended("a", .returnKey))
        #expect(enter.activeTile == nil)
    }

    // Checks that a tap outside each web tile ends typing mode, and a tap on the active tile does not.
    @Test func tapOutsideEnds() {
        var gate = typing()
        #expect(gate.tap(on: "a", at: 101) == nil)
        #expect(gate.activeTile == "a")
        #expect(gate.tap(on: nil, at: 102) == .ended("a", .tapOutside))
    }

    // Checks that a tap on another tile ends typing mode, and that tile can then start typing mode.
    @Test func tapOnOtherTileEnds() {
        var gate = typing()
        #expect(gate.tap(on: "b", at: 101) == .ended("a", .tapOutside))
        #expect(gate.focusIn("b", at: 101.3) == .started("b"))
    }

    // Checks that a page change that hides the active tile ends typing mode, and a hidden other tile does not.
    @Test func pageChangeEnds() {
        var gate = typing()
        #expect(gate.tileHidden("b") == nil)
        #expect(gate.tileHidden("a") == .ended("a", .pageChange))
    }

    // Checks that the screen lock or sleep ends typing mode, and that an end with no typing mode gives nothing.
    @Test func lockEnds() {
        var gate = typing()
        #expect(gate.end(.sessionLocked) == .ended("a", .sessionLocked))
        #expect(gate.end(.sessionLocked) == nil)
    }

    // Checks that a keystroke button ends typing mode.
    @Test func keystrokeButtonEnds() {
        var gate = typing()
        #expect(gate.end(.keystrokeButton) == .ended("a", .keystrokeButton))
    }

    // Checks that Dashboard Off ends typing mode, and that a second end gives nothing.
    @Test func dashboardOffEnds() {
        var gate = typing()
        #expect(gate.end(.dashboardOff) == .ended("a", .dashboardOff))
        #expect(gate.end(.dashboardOff) == nil)
    }

    // Checks that a layout reload that removes the active tile ends typing mode, and the tile cannot start again.
    @Test func removedTileEnds() {
        var gate = typing()
        #expect(gate.remove("b") == nil)
        #expect(gate.remove("a") == .ended("a", .tileRemoved))
        _ = gate.tap(on: "a", at: 200)
        #expect(gate.focusIn("a", at: 200.1) == nil)
    }

    // Checks that a config change that turns off the opt-in of the active tile ends typing mode.
    @Test func optOutEnds() {
        var gate = typing()
        #expect(gate.setOptIn("a", true) == nil)
        #expect(gate.setOptIn("a", false) == .ended("a", .tileRemoved))
    }

    // Checks that 60 s with no key press ends typing mode, and that each key press starts the 60 s again.
    @Test func idleEnds() {
        var gate = typing()
        #expect(gate.tick(now: 159.9) == nil)
        #expect(gate.key(.other, at: 159.9) == nil)
        #expect(gate.tick(now: 219.8) == nil)
        #expect(gate.tick(now: 219.9) == .ended("a", .idle))
        #expect(gate.tick(now: 400) == nil)
    }

    // Checks that the key codes of Esc, Return and keypad Enter map to their keys, and each other code is a plain key.
    @Test func keyCodesMapToKeys() {
        #expect(Gate.Key(keyCode: 53) == .escape)
        #expect(Gate.Key(keyCode: 36) == .return)
        #expect(Gate.Key(keyCode: 76) == .return)
        for code: UInt16 in [0, 48, 51, 52, 75, 77, 117, UInt16.max] {
            #expect(Gate.Key(keyCode: code) == .other, "\(code)")
        }
    }
}
