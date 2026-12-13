import Testing
import Foundation
@testable import LedgeCore

@Suite struct WindowPickTests {
    private func raw(
        number: Any? = 1, pid: Any? = 501, layer: Any? = 0,
        x: Any? = 2800, y: Any? = 1440, width: Any? = 800, height: Any? = 600,
        bounds: Bool = true
    ) -> [String: Any] {
        var entry: [String: Any] = [:]
        if let number { entry["kCGWindowNumber"] = number }
        if let pid { entry["kCGWindowOwnerPID"] = pid }
        if let layer { entry["kCGWindowLayer"] = layer }
        if bounds {
            var b: [String: Any] = [:]
            if let x { b["X"] = x }
            if let y { b["Y"] = y }
            if let width { b["Width"] = width }
            if let height { b["Height"] = height }
            entry["kCGWindowBounds"] = b
        }
        return entry
    }

    private let point = CGPoint(x: 3000, y: 1500)

    // Checks that the first window in the list wins and the location is relative to its origin.
    @Test func frontToBack() {
        let list = WindowPick.entries(from: [raw(number: 10, pid: 501), raw(number: 11, pid: 502)])
        #expect(WindowPick.pick(list, at: point, ownPID: 1)
            == .window(number: 10, pid: 501, location: CGPoint(x: 200, y: 60)))
    }

    // Checks that a top window of the dashboard drops the touch, also with an app window behind it.
    @Test func ownWindowDrops() {
        let list = WindowPick.entries(from: [raw(number: 10, pid: 77), raw(number: 11, pid: 502)])
        #expect(WindowPick.pick(list, at: point, ownPID: 77) == .drop(.ownWindow))
    }

    // Checks that a top window with a layer other than 0 drops the touch.
    @Test func layerDrops() {
        let list = WindowPick.entries(from: [raw(number: 10, layer: 25), raw(number: 11, layer: 0)])
        #expect(WindowPick.pick(list, at: point, ownPID: 1) == .drop(.notNormalLayer))
    }

    // Checks that an empty list, and a list with no window at the point, give no window.
    @Test func noWindow() {
        #expect(WindowPick.pick([], at: point, ownPID: 1) == .drop(.noWindow))
        let list = WindowPick.entries(from: [raw(x: 0, y: 0)])
        #expect(WindowPick.pick(list, at: point, ownPID: 1) == .drop(.noWindow))
    }

    // Checks that malformed entries are skipped and a good entry after them is picked.
    @Test func badEntries() {
        let bad: [[String: Any]] = [
            raw(number: nil),
            raw(pid: "501"),
            raw(bounds: false),
            raw(width: "x"),
            raw(width: -5),
            raw(x: Double.nan),
        ]
        #expect(WindowPick.entries(from: bad).isEmpty)
        let list = WindowPick.entries(from: bad + [raw(number: 99, pid: 503)])
        #expect(WindowPick.pick(list, at: point, ownPID: 1)
            == .window(number: 99, pid: 503, location: CGPoint(x: 200, y: 60)))
    }

    // Checks that only the first 500 raw entries are read.
    @Test func entryLimit() {
        func list(target: Int) -> [[String: Any]] {
            (0..<600).map { $0 == target ? raw(number: 7) : raw(number: 1, x: 0, y: 0) }
        }
        let late = WindowPick.entries(from: list(target: 550))
        #expect(WindowPick.pick(late, at: point, ownPID: 1) == .drop(.noWindow))
        let edge = WindowPick.entries(from: list(target: 499))
        #expect(WindowPick.pick(edge, at: point, ownPID: 1)
            == .window(number: 7, pid: 501, location: CGPoint(x: 200, y: 60)))
    }
}
