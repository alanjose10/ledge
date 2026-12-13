import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeWidgets

/// Holds the first action until `release()`, and records each action when it is done.
private final class HeldFirstActions: ActionDispatching {
    private struct State {
        var started = 0
        var done: [Action] = []
        var held = true
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    var started: Int { state.withLock { $0.started } }
    var done: [Action] { state.withLock { $0.done } }

    func run(_ action: Action) async -> Result<Void, ActionError> {
        let first = state.withLock { state -> Bool in
            state.started += 1
            return state.started == 1
        }
        if first {
            await withCheckedContinuation { continuation in
                let free = state.withLock { state -> Bool in
                    if !state.held { return true }
                    state.waiter = continuation
                    return false
                }
                if free { continuation.resume() }
            }
        }
        state.withLock { $0.done.append(action) }
        return .success(())
    }

    func release() {
        state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.held = false
            let waiter = state.waiter
            state.waiter = nil
            return waiter
        }?.resume()
    }
}

@MainActor @Suite struct ActionChainTests {
    // Checks that a final set waits for a slow set sent before it, so the final set is always the last one done.
    @Test func finalSetGoesLast() async {
        let actions = HeldFirstActions()
        let chain = ActionChain()
        let early = Action.level(control: .edgeBrightness, op: .set(value: 0.5, final: false))
        let final = Action.level(control: .edgeBrightness, op: .set(value: 0.6, final: true))
        chain.send(early, to: actions)
        chain.send(final, to: actions)
        #expect(await waitUntil { actions.started >= 1 })
        #expect(!(await waitUntil(timeout: .milliseconds(200)) { actions.started > 1 }))
        actions.release()
        #expect(await waitUntil { actions.done.count == 2 })
        #expect(actions.done == [early, final])
    }
}
