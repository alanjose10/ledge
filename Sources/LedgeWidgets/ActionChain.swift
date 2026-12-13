import LedgeCore

/// Runs the actions of one tile one after the other, in the order of the sends. The runner leaves the main actor at
/// once, so a task for each action can arrive out of order, and a late drag set could land after the final set.
@MainActor final class ActionChain {
    private var tail: Task<Void, Never>?

    func send(_ action: Action, to actions: any ActionDispatching) {
        let previous = tail
        tail = Task {
            await previous?.value
            _ = await actions.run(action)
        }
    }
}
