import Foundation
import ServiceManagement
import Synchronization
import Testing
@testable import LedgeServices

/// A login item in memory. It records each call and never touches the system.
private final class FakeLoginItem: LoginItemControlling {
    struct Failure: Error {}

    private struct Values {
        var state: LoginItemState
        var calls: [Bool] = []
        var fails = false
    }

    private let values: Mutex<Values>

    init(_ state: LoginItemState, fails: Bool = false) {
        values = Mutex(Values(state: state, fails: fails))
    }

    var state: LoginItemState { values.withLock { $0.state } }
    var calls: [Bool] { values.withLock { $0.calls } }

    func setEnabled(_ enabled: Bool) throws {
        try values.withLock { values in
            values.calls.append(enabled)
            if values.fails { throw Failure() }
            values.state = enabled ? .enabled : .disabled
        }
    }
}

@Suite struct LoginItemTests {
    // The title, the check mark and the enabled flag of the menu item for each state.
    @Test func menuText() {
        #expect(LoginItemMenu.title(for: .enabled) == "Start at Login")
        #expect(LoginItemMenu.isChecked(.enabled))
        #expect(LoginItemMenu.isAvailable(.enabled))

        #expect(LoginItemMenu.title(for: .disabled) == "Start at Login")
        #expect(!LoginItemMenu.isChecked(.disabled))
        #expect(LoginItemMenu.isAvailable(.disabled))

        #expect(LoginItemMenu.title(for: .needsApproval) == "Start at Login (Approve in System Settings)")
        #expect(LoginItemMenu.isChecked(.needsApproval))
        #expect(LoginItemMenu.isAvailable(.needsApproval))

        #expect(LoginItemMenu.title(for: .unavailable) == "Start at Login")
        #expect(!LoginItemMenu.isChecked(.unavailable))
        #expect(!LoginItemMenu.isAvailable(.unavailable))
    }

    // Each system status maps to one state; a status before the first register counts as off.
    @Test func systemStatusMapping() {
        #expect(SystemLoginItem.state(for: .enabled) == .enabled)
        #expect(SystemLoginItem.state(for: .requiresApproval) == .needsApproval)
        #expect(SystemLoginItem.state(for: .notRegistered) == .disabled)
        #expect(SystemLoginItem.state(for: .notFound) == .disabled)
    }

    // The menu shows the system state until a register call fails, then unavailable.
    @Test func shownState() {
        let item = FakeLoginItem(.needsApproval)
        #expect(LoginItemMenu.state(of: item, registerFailed: false) == .needsApproval)
        #expect(LoginItemMenu.state(of: item, registerFailed: true) == .unavailable)
    }

    // A click on an item that is off turns it on.
    @Test func clickTurnsOn() {
        let item = FakeLoginItem(.disabled)
        let failed = LoginItemMenu.click(item, shown: .disabled)
        #expect(item.calls == [true])
        #expect(!failed)
        #expect(item.state == .enabled)
    }

    // A click on an item that is on, or that waits for approval, turns it off.
    @Test(arguments: [LoginItemState.enabled, .needsApproval])
    func clickTurnsOff(state: LoginItemState) {
        let item = FakeLoginItem(state)
        let failed = LoginItemMenu.click(item, shown: state)
        #expect(item.calls == [false])
        #expect(!failed)
        #expect(item.state == .disabled)
    }

    // A click on an unavailable item calls nothing.
    @Test func clickOnUnavailableDoesNothing() {
        let item = FakeLoginItem(.disabled)
        let failed = LoginItemMenu.click(item, shown: .unavailable)
        #expect(item.calls.isEmpty)
        #expect(!failed)
    }

    // A register call that throws makes the item unavailable; the error does not reach the caller.
    @Test func failedRegisterIsReported() {
        let item = FakeLoginItem(.disabled, fails: true)
        let failed = LoginItemMenu.click(item, shown: .disabled)
        #expect(item.calls == [true])
        #expect(failed)
        #expect(LoginItemMenu.state(of: item, registerFailed: failed) == .unavailable)
    }

    // An unregister call that throws is not a register failure: the menu shows the system state after it.
    @Test func failedUnregisterKeepsSystemState() {
        let item = FakeLoginItem(.enabled, fails: true)
        let failed = LoginItemMenu.click(item, shown: .enabled)
        #expect(item.calls == [false])
        #expect(!failed)
        #expect(LoginItemMenu.state(of: item, registerFailed: failed) == .enabled)
    }
}
