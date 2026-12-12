import Foundation
import Testing
@testable import LedgeCore

@Suite struct TouchDeviceWatchTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    // Checks that the panel on the Edge with no touch device warns at the grace limit, and not before.
    @Test func warnsAfterGrace() {
        var watch = TouchDeviceWatch()
        watch.panelOnEdge(true, now: at(0))
        watch.devicePresent(false, now: at(0))
        #expect(!watch.warns(now: at(4.9)))
        #expect(watch.warns(now: at(5)))
        #expect(watch.warns(now: at(600)))
    }

    // Checks that no warning shows before the touch input reports, as when Input Monitoring is not granted.
    @Test func silentWhileDeviceUnknown() {
        var watch = TouchDeviceWatch()
        watch.panelOnEdge(true, now: at(0))
        #expect(!watch.warns(now: at(600)))
        #expect(watch.warnTime == nil)
    }

    // Checks that no warning shows when the Edge is not the panel display, as when the Edge is unplugged.
    @Test func silentWhenPanelNotOnEdge() {
        var watch = TouchDeviceWatch()
        watch.devicePresent(false, now: at(0))
        #expect(!watch.warns(now: at(600)))
        watch.panelOnEdge(true, now: at(600))
        watch.panelOnEdge(false, now: at(602))
        #expect(!watch.warns(now: at(700)))
    }

    // Checks that a device that arrives inside the grace, as at a plug-in, gives no warning.
    @Test func deviceInsideGraceNeverWarns() {
        var watch = TouchDeviceWatch()
        watch.devicePresent(false, now: at(0))
        watch.panelOnEdge(true, now: at(0))
        watch.devicePresent(true, now: at(3))
        #expect(!watch.warns(now: at(5)))
        #expect(!watch.warns(now: at(600)))
    }

    // Checks that the warning goes away at once when the device comes back.
    @Test func deviceReturnClearsWarning() {
        var watch = TouchDeviceWatch()
        watch.panelOnEdge(true, now: at(0))
        watch.devicePresent(false, now: at(0))
        #expect(watch.warns(now: at(10)))
        watch.devicePresent(true, now: at(10))
        #expect(!watch.warns(now: at(10)))
    }

    // Checks that the grace starts when the panel moves to the Edge, not at the older device report.
    @Test func graceStartsAtTheLaterInput() {
        var watch = TouchDeviceWatch()
        watch.devicePresent(false, now: at(0))
        watch.panelOnEdge(true, now: at(100))
        #expect(!watch.warns(now: at(104.9)))
        #expect(watch.warns(now: at(105)))
    }

    // Checks that a device removal while the panel is on the Edge warns after the grace.
    @Test func removalWarnsAfterGrace() {
        var watch = TouchDeviceWatch()
        watch.panelOnEdge(true, now: at(0))
        watch.devicePresent(true, now: at(0))
        watch.devicePresent(false, now: at(50))
        #expect(!watch.warns(now: at(54.9)))
        #expect(watch.warns(now: at(55)))
    }

    // Checks that a repeated report of the same value does not start the grace again.
    @Test func repeatDoesNotRestartGrace() {
        var watch = TouchDeviceWatch()
        watch.panelOnEdge(true, now: at(0))
        watch.devicePresent(false, now: at(0))
        watch.devicePresent(false, now: at(3))
        watch.panelOnEdge(true, now: at(4))
        #expect(watch.warns(now: at(5)))
    }

    // Checks that the warn time names the end of the grace, and is nil when no warning can come.
    @Test func warnTime() {
        var watch = TouchDeviceWatch()
        #expect(watch.warnTime == nil)
        watch.panelOnEdge(true, now: at(0))
        watch.devicePresent(false, now: at(2))
        #expect(watch.warnTime == at(7))
        watch.devicePresent(true, now: at(3))
        #expect(watch.warnTime == nil)
    }
}
