import Testing
@testable import LedgeCore

@Suite struct KeystrokeGateTests {
    // Checks that a key posts at once when no dashboard window has the keyboard.
    @Test func noKeyWindowPosts() {
        #expect(KeystrokeGate.step(dashboardWindowIsKey: false, afterHandBack: false) == .post)
    }

    // Checks that an open web tile window or typing panel with the keyboard first gives the keyboard back.
    @Test func keyWindowHandsBackFirst() {
        #expect(KeystrokeGate.step(dashboardWindowIsKey: true, afterHandBack: false) == .handBack)
    }

    // Checks that the key posts after a hand-back that took the keyboard from the dashboard.
    @Test func successfulHandBackPosts() {
        #expect(KeystrokeGate.step(dashboardWindowIsKey: false, afterHandBack: true) == .post)
    }

    // Checks that a window that keeps or takes back the keyboard after the hand-back stops the key.
    @Test func keyWindowAfterHandBackRefuses() {
        #expect(KeystrokeGate.step(dashboardWindowIsKey: true, afterHandBack: true) == .refuse)
    }
}
