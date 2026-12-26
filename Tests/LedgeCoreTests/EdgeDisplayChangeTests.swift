import Testing
@testable import LedgeCore

@Suite struct EdgeDisplayChangeTests {
    let edge = EdgeDisplay(displayID: 4, ids: EDIDIdentity.edge)

    // Checks that a change of a different display, with the same Edge and a connection, gives no new connection.
    @Test func sameEdgeChecksOnly() {
        #expect(EdgeDisplayChange.step(known: edge, current: edge, connected: true) == .check)
    }

    // Checks that an Edge that appears gives a new connection.
    @Test func edgeAppears() {
        #expect(EdgeDisplayChange.step(known: nil, current: edge, connected: false) == .reconnect)
    }

    // Checks that an Edge that disappears drops the connection, also when the connection failed before.
    @Test func edgeDisappears() {
        #expect(EdgeDisplayChange.step(known: edge, current: nil, connected: true) == .reconnect)
        #expect(EdgeDisplayChange.step(known: edge, current: nil, connected: false) == .reconnect)
    }

    // Checks that an Edge with a different display ID gives a new connection.
    @Test func differentDisplayID() {
        let moved = EdgeDisplay(displayID: 5, ids: EDIDIdentity.edge)
        #expect(EdgeDisplayChange.step(known: edge, current: moved, connected: true) == .reconnect)
    }

    // Checks that a different monitor with the same display ID gives a new connection.
    @Test func differentMonitorSameDisplayID() {
        let other = EdgeDisplay(displayID: 4, ids: DisplayIDs(vendor: 0x0E58, product: 0xED01))
        #expect(EdgeDisplayChange.step(known: edge, current: other, connected: true) == .reconnect)
    }

    // Checks that the same Edge with no connection gives a new try, so a failure does not stay.
    @Test func sameEdgeNotConnected() {
        #expect(EdgeDisplayChange.step(known: edge, current: edge, connected: false) == .reconnect)
    }

    // Checks that no Edge before and no Edge now gives no work.
    @Test func noEdgeKeeps() {
        #expect(EdgeDisplayChange.step(known: nil, current: nil, connected: false) == .keep)
    }

    // Checks that a connection with no Edge screen, a state that must not exist, is dropped.
    @Test func connectionWithNoEdgeDrops() {
        #expect(EdgeDisplayChange.step(known: nil, current: nil, connected: true) == .reconnect)
    }
}
