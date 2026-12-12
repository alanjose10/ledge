import CoreGraphics
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

private enum Call: Sendable, Equatable {
    case activate(Int32)
    case setFrontmost(Int32)
    case post(OtherAppEvent)
}

/// One ordered log of the calls of all three fakes.
private final class SinkCallLog: Sendable {
    private let calls = Mutex<[Call]>([])
    var all: [Call] { calls.withLock { $0 } }
    func add(_ call: Call) { calls.withLock { $0.append(call) } }
    func clear() { calls.withLock { $0.removeAll() } }
}

@MainActor private final class FakeWindows: WindowListing {
    var list: [WindowEntry]
    init(_ list: [WindowEntry]) { self.list = list }
    func windows() -> [WindowEntry] { list }
}

private final class FakeFronting: AppFronting {
    private struct State {
        var result = true
        var held = false
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let log: SinkCallLog
    private let state = Mutex(State())

    init(log: SinkCallLog) { self.log = log }

    func setResult(_ result: Bool) { state.withLock { $0.result = result } }
    func hold() { state.withLock { $0.held = true } }
    func release() {
        state.withLock {
            $0.held = false
            let waiter = $0.waiter
            $0.waiter = nil
            return waiter
        }?.resume()
    }

    func activate(pid: Int32, limit: Duration) async -> Bool {
        log.add(.activate(pid))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let waits = state.withLock {
                guard $0.held else { return false }
                $0.waiter = continuation
                return true
            }
            if !waits { continuation.resume() }
        }
        return state.withLock { $0.result }
    }

    func setFrontmost(pid: Int32) async { log.add(.setFrontmost(pid)) }
}

private final class FakePoster: OtherAppPosting {
    private struct State {
        var available = true
        var results: [Bool] = []
    }

    private let log: SinkCallLog
    private let state = Mutex(State())

    init(log: SinkCallLog) { self.log = log }

    func setAvailable(_ available: Bool) { state.withLock { $0.available = available } }
    /// The next posts return these results in order. Each post after them returns true.
    func setResults(_ results: [Bool]) { state.withLock { $0.results = results } }

    var isAvailable: Bool { state.withLock { $0.available } }
    func post(_ event: OtherAppEvent) -> Bool {
        log.add(.post(event))
        return state.withLock { $0.results.isEmpty ? true : $0.results.removeFirst() }
    }
}

@MainActor @Suite struct OtherAppSinkTests {
    private static let ownPID: Int32 = 900
    private static let appWindow = WindowEntry(
        number: 77, pid: 501, layer: 0, bounds: CGRect(x: 2800, y: 1440, width: 800, height: 600))
    private static let otherWindow = WindowEntry(
        number: 88, pid: 502, layer: 0, bounds: CGRect(x: 2700, y: 1400, width: 900, height: 700))
    private static let point = CGPoint(x: 3000, y: 1500)

    private let log = SinkCallLog()
    private let windows: FakeWindows
    private let fronting: FakeFronting
    private let poster: FakePoster
    private let sink: OtherAppSink

    init() {
        windows = FakeWindows([Self.appWindow])
        fronting = FakeFronting(log: log)
        poster = FakePoster(log: log)
        sink = OtherAppSink(windows: windows, fronting: fronting, poster: poster, ownPID: Self.ownPID)
    }

    private func click(_ kind: OtherAppEvent.Kind, number: UInt32 = 77, pid: Int32 = 501) -> Call {
        .post(OtherAppEvent(
            kind: kind, pid: pid, windowNumber: number, globalPoint: Self.point,
            windowLocation: CGPoint(x: 200, y: 60)))
    }

    private func scroll(
        _ dy: Int32, _ scrollPhase: Int64, _ momentumPhase: Int64, number: UInt32 = 77, pid: Int32 = 501,
        at point: CGPoint = Self.point, location: CGPoint = CGPoint(x: 200, y: 60)
    ) -> Call {
        .post(OtherAppEvent(
            kind: .scroll(dy: dy, scrollPhase: scrollPhase, momentumPhase: momentumPhase), pid: pid,
            windowNumber: number, globalPoint: point, windowLocation: location))
    }

    // Checks that a tap activates the app of the window, then posts a down and an up with the window values.
    @Test func tapActivatesThenClicks() async {
        sink.send(.release(.zero), at: Self.point)
        await sink.drain()
        #expect(log.all == [.activate(501), click(.mouseDown), click(.mouseUp)])
    }

    // Checks that a failed activation sets the app frontmost once, then posts the click anyway.
    @Test func activationFallback() async {
        fronting.setResult(false)
        sink.send(.release(.zero), at: Self.point)
        await sink.drain()
        #expect(log.all == [.activate(501), .setFrontmost(501), click(.mouseDown), click(.mouseUp)])
    }

    // Checks that an absent private symbol or permission gives no activation and no post.
    @Test func absentSymbolDrops() async {
        poster.setAvailable(false)
        sink.send(.release(.zero), at: Self.point)
        sink.send(.scroll(dy: 10, phase: .began), at: Self.point)
        sink.send(.scroll(dy: 10, phase: .changed), at: Self.point)
        await sink.drain()
        #expect(log.all.isEmpty)
    }

    // Checks that press, cancel, page and drag outputs post nothing.
    @Test func othersPostNothing() async {
        sink.send(.press(Self.point), at: Self.point)
        sink.send(.cancelPress, at: Self.point)
        sink.send(.page(.next), at: Self.point)
        sink.send(.dragChanged(Self.point), at: Self.point)
        sink.send(.dragEnded(Self.point), at: Self.point)
        await sink.drain()
        #expect(log.all.isEmpty)
    }

    // Checks that each event of a scroll gesture goes to the window of its began, and a momentum end lets a new began pick.
    @Test func scrollToGestureWindow() async {
        sink.send(.scroll(dy: 10, phase: .began), at: Self.point)
        await sink.drain()
        windows.list = [Self.otherWindow, Self.appWindow]
        let moved = CGPoint(x: 3010, y: 1520)
        sink.send(.scroll(dy: 0.6, phase: .changed), at: moved)
        sink.send(.scroll(dy: 0.6, phase: .changed), at: moved)
        sink.send(.scroll(dy: 0, phase: .ended), at: moved)
        sink.send(.momentum(dy: 3, phase: .begin), at: moved)
        sink.send(.momentum(dy: 2, phase: .continue), at: moved)
        sink.send(.momentum(dy: 0, phase: .end), at: moved)
        await sink.drain()
        let movedLocation = CGPoint(x: 210, y: 80)
        #expect(log.all == [
            scroll(10, 1, 0),
            scroll(1, 2, 0, at: moved, location: movedLocation),
            scroll(0, 2, 0, at: moved, location: movedLocation),
            scroll(0, 4, 0, at: moved, location: movedLocation),
            scroll(3, 0, 1, at: moved, location: movedLocation),
            scroll(2, 0, 2, at: moved, location: movedLocation),
            scroll(0, 0, 3, at: moved, location: movedLocation),
        ])

        log.clear()
        sink.send(.scroll(dy: 5, phase: .began), at: Self.point)
        await sink.drain()
        #expect(log.all == [scroll(5, 1, 0, number: 88, pid: 502, location: CGPoint(x: 300, y: 100))])
    }

    // Checks that a new began after an ended with no momentum picks the new top window.
    @Test func endedThenNewBegan() async {
        sink.send(.scroll(dy: 10, phase: .began), at: Self.point)
        sink.send(.scroll(dy: 0, phase: .ended), at: Self.point)
        await sink.drain()
        windows.list = [Self.otherWindow, Self.appWindow]
        log.clear()
        sink.send(.scroll(dy: 5, phase: .began), at: Self.point)
        await sink.drain()
        #expect(log.all == [scroll(5, 1, 0, number: 88, pid: 502, location: CGPoint(x: 300, y: 100))])
    }

    // Checks that a began on a window of the dashboard gives no event for the whole gesture.
    @Test func scrollDropsOnOwnWindow() async {
        windows.list = [
            WindowEntry(number: 5, pid: Self.ownPID, layer: 0, bounds: CGRect(x: 2800, y: 1440, width: 800, height: 600)),
            Self.appWindow,
        ]
        sink.send(.scroll(dy: 10, phase: .began), at: Self.point)
        sink.send(.scroll(dy: 10, phase: .changed), at: Self.point)
        sink.send(.scroll(dy: 0, phase: .ended), at: Self.point)
        sink.send(.momentum(dy: 3, phase: .begin), at: Self.point)
        sink.send(.momentum(dy: 0, phase: .end), at: Self.point)
        sink.send(.release(.zero), at: Self.point)
        await sink.drain()
        #expect(log.all.isEmpty)
    }

    // Checks that a failed down post gives no up, and that the next tap posts its down and up.
    @Test func appGoneQuiet() async {
        poster.setResults([false])
        sink.send(.release(.zero), at: Self.point)
        await sink.drain()
        #expect(log.all == [.activate(501), click(.mouseDown)])

        log.clear()
        sink.send(.release(.zero), at: Self.point)
        await sink.drain()
        #expect(log.all == [.activate(501), click(.mouseDown), click(.mouseUp)])
    }

    // Checks that a scroll sent while an activation waits posts only after the click of the tap.
    @Test func orderKeptDuringActivation() async {
        fronting.hold()
        sink.send(.release(.zero), at: Self.point)
        let activated = await waitUntil { log.all == [.activate(501)] }
        #expect(activated)
        sink.send(.scroll(dy: 10, phase: .began), at: Self.point)
        let postedEarly = await waitUntil(timeout: .milliseconds(100)) { log.all.count > 1 }
        #expect(!postedEarly)
        fronting.release()
        await sink.drain()
        #expect(log.all == [.activate(501), click(.mouseDown), click(.mouseUp), scroll(10, 1, 0)])
    }
}
