import Foundation
import Testing
import EdgeCore
@testable import EdgeServices

@Suite struct PrivateModeExecutorsTests {
    private func runner() -> ActionRunner {
        ActionRunner(
            workspace: RecordingWorkspace(), keys: PrivateModeKeystrokes(), commands: FakeCommands(),
            media: PrivateModeMedia(), pages: { nil })
    }

    private func failure(_ result: Result<Void, ActionError>) -> ActionError? {
        if case .failure(let error) = result { return error }
        return nil
    }

    // Checks that a keystroke action fails with a fixed cause in private mode.
    @Test func keystrokeFails() async {
        let result = await runner().run(.keystroke(KeyChord(modifiers: [], key: .character("a"))), origin: .layout)
        #expect(failure(result) == .failed("off in private mode"))
    }

    // Checks that a media action from the socket fails with a fixed cause in private mode.
    @Test func mediaFails() async {
        let result = await runner().run(.media(.toggle), origin: .socket)
        #expect(failure(result) == .failed("off in private mode"))
        // The permission request does nothing and returns.
        await PrivateModeMedia().requestPermission()
    }
}
