import Foundation
import Testing
@testable import EdgeCore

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
}
