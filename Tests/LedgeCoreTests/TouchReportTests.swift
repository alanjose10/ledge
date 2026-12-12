import Foundation
import Testing
@testable import LedgeCore

@Suite struct TouchReportTests {
    // Checks a touch report from the spike: 8617 and 3511 on the logical ranges.
    @Test func parsesDownReport() throws {
        let s = try #require(TouchReport.parse([0x07, 0x01, 0xA9, 0x21, 0xB7, 0x0D, 0x00], time: 5))
        #expect(s.down == true)
        #expect(abs(s.x - 8617.0 / 16383) < 1e-9)
        #expect(abs(s.y - 3511.0 / 9599) < 1e-9)
        #expect(s.time == 5)
    }

    // Checks that bit 0 clear is a release.
    @Test func parsesRelease() {
        #expect(TouchReport.parse([0x07, 0x00, 0, 0, 0, 0, 0], time: 0)?.down == false)
    }

    // Checks that a different report ID or a short report gives no sample.
    @Test func rejectsOtherReports() {
        #expect(TouchReport.parse([0x0D, 0x01, 0, 0, 0, 0, 0], time: 0) == nil)
        #expect(TouchReport.parse([0x07, 0x01, 0, 0], time: 0) == nil)
    }

    // Checks that Y above 9599 (the spike saw 9600) clamps to 1.
    @Test func clampsAboveRange() {
        #expect(TouchReport.parse([0x07, 0x01, 0, 0, 0x80, 0x25, 0], time: 0)?.y == 1)
    }

    // Checks the corners and the clamp of the map to a 2560 × 720 screen.
    @Test func mapsCorners() {
        let size = CGSize(width: 2560, height: 720)
        #expect(TouchMapping.point(TouchSample(down: true, x: 0, y: 0, time: 0), screenSize: size) == CGPoint(x: 0, y: 0))
        #expect(TouchMapping.point(TouchSample(down: true, x: 1, y: 1, time: 0), screenSize: size) == CGPoint(x: 2559, y: 719))
        #expect(TouchMapping.point(TouchSample(down: true, x: 0.5, y: 0.5, time: 0), screenSize: size) == CGPoint(x: 1280, y: 360))
    }

    // Checks that the window point flips the y axis.
    @Test func mapsToWindowPoint() {
        #expect(TouchMapping.windowPoint(CGPoint(x: 100, y: 0), height: 720) == CGPoint(x: 100, y: 720))
        #expect(TouchMapping.windowPoint(CGPoint(x: 100, y: 700), height: 720) == CGPoint(x: 100, y: 20))
    }

    // Checks the Quartz point for an Edge below a primary display of height 1117.
    @Test func mapsToQuartzPointBelowPrimary() {
        let frame = CGRect(x: -200, y: -720, width: 2560, height: 720)
        let point = TouchMapping.quartzPoint(CGPoint(x: 10, y: 20), screenFrame: frame, primaryHeight: 1117)
        #expect(point == CGPoint(x: -190, y: 1137))
    }

    // Checks that the top-left corner of the primary display maps to the Quartz origin.
    @Test func mapsToQuartzPointOnPrimary() {
        let frame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        #expect(TouchMapping.quartzPoint(.zero, screenFrame: frame, primaryHeight: 1117) == .zero)
    }
}
