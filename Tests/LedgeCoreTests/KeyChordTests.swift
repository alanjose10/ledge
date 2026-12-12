import Testing
@testable import LedgeCore

private func chord(_ text: String) throws -> KeyChord { try KeyChord(parsing: text) }

private func error(_ text: String) -> KeyChordError? {
    do { _ = try KeyChord(parsing: text); return nil } catch { return error as? KeyChordError }
}

@Suite struct KeyChordTests {
    // Checks that valid chord text gives the right modifiers and key.
    @Test func parsesChords() throws {
        #expect(try chord("cmd+b").modifiers == [.cmd])
        #expect(try chord("cmd+b").key == .character("b"))
        #expect(try chord("Cmd + Shift + P").modifiers == [.cmd, .shift])
        #expect(try chord("Cmd + Shift + P").key == .character("p"))
        #expect(try chord("f5").modifiers == [])
        #expect(try chord("f5").key == .named(.f5))
        #expect(try chord("ctrl+opt+delete").modifiers == [.ctrl, .opt])
        #expect(try chord("ctrl+opt+delete").key == .named(.delete))
        #expect(try chord("cmd+plus").key == .named(.plus))
        #expect(try chord("cmd+1").key == .character("1"))
        #expect(try chord("fn+up").modifiers == [.fn])
        #expect(try chord("fn+up").key == .named(.up))
        #expect(try chord("cmd+/").key == .character("/"))
    }

    // Checks that bad chord text throws the right error.
    @Test func rejectsHostileText() {
        #expect(error("") == .empty)
        #expect(error("cmd+") == .empty)
        #expect(error("+a") == .empty)
        #expect(error("cmd+cmd+a") == .duplicateModifier("cmd"))
        #expect(error("a+b") == .unknownModifier("a"))
        #expect(error("hyper+a") == .unknownModifier("hyper"))
        #expect(error("cmd+ab") == .unknownKey("ab"))
        #expect(error("cmd+f21") == .unknownKey("f21"))
        #expect(error("cmd+\n") == .empty)
    }
}
