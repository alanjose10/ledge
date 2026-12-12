import CoreGraphics
import Foundation
import Testing
@testable import EdgeCore

@Suite struct MomentumTests {
    private func window(_ samples: [(CGFloat, TimeInterval)]) -> VelocityWindow {
        var window = VelocityWindow()
        for (y, time) in samples { window.add(y: y, time: time) }
        return window
    }

    // Checks that the velocity is the slope between the oldest and the newest sample.
    @Test func velocityFromSamples() {
        let window = window([(0, 0), (10, 0.008), (20, 0.016)])
        #expect(abs(window.velocity(unit: 1) - 1250) < 0.001)
    }

    // Checks that a sample exactly 0.1 s old stays, and an older one drops.
    @Test func windowBoundary() {
        var window = window([(0, 0), (100, 0.1)])
        #expect(abs(window.velocity(unit: 1) - 1000) < 0.001)
        window.add(y: 100, time: 0.1001)
        #expect(window.velocity(unit: 1) == 0)
    }

    // Checks that fewer than two samples, or a span of 0, give 0 and not NaN.
    @Test func tooFewSamples() {
        #expect(VelocityWindow().velocity(unit: 1) == 0)
        #expect(window([(5, 1)]).velocity(unit: 1) == 0)
        let same = window([(0, 1), (50, 1)]).velocity(unit: 1)
        #expect(same == 0)
        #expect(!same.isNaN)
    }

    // Checks that the speed is limited to 6000 points/s times the unit, in both directions.
    @Test func speedLimit() {
        let down = window([(0, 0), (1000, 0.01)])
        #expect(down.velocity(unit: 1) == 6000)
        #expect(down.velocity(unit: 2) == 12000)
        let up = window([(1000, 0), (0, 0.01)])
        #expect(up.velocity(unit: 1) == -6000)
    }

    // Checks that a sample with an earlier time clears the window and stays alone.
    @Test func timeGoesBack() {
        let window = window([(0, 0.1), (10, 0.2), (20, 0.05)])
        let velocity = window.velocity(unit: 1)
        #expect(velocity == 0)
        #expect(velocity.isFinite)
    }

    // Checks that the window keeps at most 32 samples and drops the oldest first.
    @Test func sampleLimit() {
        var window = VelocityWindow()
        for index in 0..<40 {
            window.add(y: CGFloat(index), time: Double(index) * 0.001)
        }
        // 32 samples left: index 8 to 39, so 31 points over 0.031 s.
        #expect(abs(window.velocity(unit: 1) - 1000) < 0.001)
    }

    // Checks the closed-form distance for a velocity of 1000, in both directions.
    @Test func curveDistance() throws {
        let curve = try #require(MomentumCurve(velocity: 1000, unit: 1))
        #expect(abs(curve.distance(at: 1.0 / 60) - 16.392) < 0.01)
        #expect(abs(curve.distance(at: curve.duration) - 489.51) < 0.01)
        let up = try #require(MomentumCurve(velocity: -1000, unit: 1))
        #expect(abs(up.distance(at: up.duration) + 489.51) < 0.01)
        #expect(curve.distance(at: -1) == 0)
    }

    // Checks that the curve ends when the speed falls below 20 points/s.
    @Test func endsBelowStopSpeed() throws {
        let slow = try #require(MomentumCurve(velocity: 1000, unit: 1))
        #expect(abs(slow.duration - 1.9541) < 0.001)
        let fast = try #require(MomentumCurve(velocity: 6000, unit: 1))
        #expect(abs(fast.duration - 2.8490) < 0.001)
    }

    // Checks that the curve never lasts longer than 4 s.
    @Test func fourSecondLimit() throws {
        let curve = try #require(MomentumCurve(velocity: 100_000, unit: 1))
        #expect(curve.duration == 4)
        #expect(curve.distance(at: 5) == curve.distance(at: 4))
    }

    // Checks that a fling under 150 points/s times the unit gives no curve, in both directions.
    @Test func startThreshold() {
        #expect(MomentumCurve(velocity: 149, unit: 1) == nil)
        #expect(MomentumCurve(velocity: 150, unit: 1) != nil)
        #expect(MomentumCurve(velocity: 299, unit: 2) == nil)
        #expect(MomentumCurve(velocity: 300, unit: 2) != nil)
        #expect(MomentumCurve(velocity: -150, unit: 1) != nil)
    }
}
