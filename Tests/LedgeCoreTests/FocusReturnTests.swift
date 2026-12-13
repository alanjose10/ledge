import Foundation
import Testing
@testable import LedgeCore

@Suite struct FocusReturnTests {
    private typealias Return = FocusReturn<String>
    private let dashboard = "dashboard"

    /// Typing mode ended at time 100, and gives the keyboard back to "chrome".
    private func endedForChrome() -> Return {
        var focus = Return()
        focus.ended(returningTo: "chrome", at: 100)
        return focus
    }

    // Checks that a keystroke button 1 s after the end waits for the noted app, and only one button uses the return.
    @Test func keystrokeSoonAfterEndWaitsOnce() {
        var focus = endedForChrome()
        #expect(focus.takeKeystrokeTarget(at: 101) == "chrome")
        #expect(focus.takeKeystrokeTarget(at: 101.1) == nil)
    }

    // Checks that a keystroke button during typing mode, which ends typing mode at once, waits for the noted app.
    @Test func keystrokeAtEndWaits() {
        var focus = endedForChrome()
        #expect(focus.takeKeystrokeTarget(at: 100) == "chrome")
    }

    // Checks that the return stays pending for exactly 2 s after the end.
    @Test func returnExpiresAfterLimit() {
        var atLimit = endedForChrome()
        #expect(atLimit.takeKeystrokeTarget(at: 102) == "chrome")
        var late = endedForChrome()
        #expect(late.takeKeystrokeTarget(at: 102.1) == nil)
    }

    // Checks that a time before the end, from a wrong clock, gives no wait.
    @Test func timeBeforeEndGivesNothing() {
        var focus = endedForChrome()
        #expect(focus.takeKeystrokeTarget(at: 99) == nil)
    }

    // Checks that the activation of the noted app clears the return, so a later button does not wait for nothing.
    @Test func activationOfNotedAppClears() {
        var focus = endedForChrome()
        focus.activated("chrome", dashboard: dashboard)
        #expect(focus.takeKeystrokeTarget(at: 100.5) == nil)
    }

    // Checks that the activation of a third app also clears the return: the keys then go to that app.
    @Test func activationOfOtherAppClears() {
        var focus = endedForChrome()
        focus.activated("notes", dashboard: dashboard)
        #expect(focus.takeKeystrokeTarget(at: 100.5) == nil)
    }

    // Checks that the activation of the dashboard itself does not clear the return.
    @Test func activationOfDashboardKeeps() {
        var focus = endedForChrome()
        focus.activated(dashboard, dashboard: dashboard)
        #expect(focus.takeKeystrokeTarget(at: 100.5) == "chrome")
    }

    // Checks that a later end with no app to go back to replaces the earlier return and gives no wait.
    @Test func endWithNoAppGivesNothing() {
        var focus = endedForChrome()
        focus.ended(returningTo: nil, at: 100.5)
        #expect(focus.takeKeystrokeTarget(at: 100.6) == nil)
    }

    // Checks that a start notes the front app when it is not the dashboard, and that the start clears the return.
    @Test func startNotesFrontApp() {
        var focus = endedForChrome()
        #expect(focus.noteAtStart(front: "notes", dashboard: dashboard, at: 100.8) == "notes")
        #expect(focus.takeKeystrokeTarget(at: 100.9) == nil)
    }

    // Checks that a second tile that starts 0.9 s after the end, with the dashboard still in front, keeps the noted app.
    @Test func secondTileKeepsPendingApp() {
        var focus = endedForChrome()
        #expect(focus.noteAtStart(front: dashboard, dashboard: dashboard, at: 100.9) == "chrome")
    }

    // Checks that a start with no front app also keeps the pending app.
    @Test func startWithNoFrontKeepsPendingApp() {
        var focus = endedForChrome()
        #expect(focus.noteAtStart(front: nil, dashboard: dashboard, at: 100.9) == "chrome")
    }

    // Checks that a start with the dashboard in front and a stale return notes no app.
    @Test func startAfterStaleReturnNotesNothing() {
        var focus = endedForChrome()
        #expect(focus.noteAtStart(front: dashboard, dashboard: dashboard, at: 103) == nil)
    }
}
