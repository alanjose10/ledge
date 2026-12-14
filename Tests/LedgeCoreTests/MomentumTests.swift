import CoreGraphics
import Foundation
import Testing
@testable import LedgeCore

@Suite struct MomentumTests {
    private func window(_ samples: [(CGFloat, TimeInterval)]) -> VelocityWindow {
        var window = VelocityWindow()
        for (y, time) in samples { window.add(position: y, time: time) }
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
        window.add(position: 100, time: 0.1001)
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

    // Checks that the window drops the oldest samples first when it holds more than 32.
    @Test func sampleLimitDropsOldest() {
        var window = VelocityWindow()
        // Only the first 8 samples have y 0. All samples are inside the 0.1 s window.
        for index in 0..<40 {
            window.add(position: index < 8 ? 0 : 1000, time: Double(index) * 0.001)
        }
        // The 32 newest samples all have y 1000, so the velocity is 0.
        #expect(window.velocity(unit: 1) == 0)
    }

    // Checks that exactly 32 samples all stay, and that the 33rd drops the first.
    @Test func sampleLimitKeepsExactly32() {
        var window = VelocityWindow()
        for index in 0..<32 {
            window.add(position: index == 0 ? 0 : 100, time: Double(index) * 0.001)
        }
        #expect(abs(window.velocity(unit: 1) - 100 / 0.031) < 0.01)
        window.add(position: 100, time: 0.032)
        #expect(window.velocity(unit: 1) == 0)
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
