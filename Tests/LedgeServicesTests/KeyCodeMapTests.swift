import CoreGraphics
import Testing
import LedgeCore
@testable import LedgeServices

private func code(_ character: Character) -> CGKeyCode? { KeyCodeMap.keyCode(for: .character(character)) }
private func code(_ name: KeyChord.NamedKey) -> CGKeyCode? { KeyCodeMap.keyCode(for: .named(name)) }

@Suite struct KeyCodeMapTests {
    // Checks the US ANSI codes of letters, digits, a symbol and named keys.
    @Test func lettersDigitsAndNames() {
        #expect(code("a") == 0)
        #expect(code("s") == 1)
        #expect(code("b") == 11)
        #expect(code("p") == 35)
        #expect(code("1") == 18)
        #expect(code("0") == 29)
        #expect(code("/") == 44)
        #expect(code(.return) == 36)
        #expect(code(.tab) == 48)
        #expect(code(.space) == 49)
        #expect(code(.escape) == 53)
        #expect(code(.delete) == 51)
        #expect(code(.left) == 123)
        #expect(code(.right) == 124)
        #expect(code(.down) == 125)
        #expect(code(.up) == 126)
        #expect(code(.f1) == 122)
        #expect(code(.f5) == 96)
        #expect(code(.f12) == 111)
        #expect(code(.plus) == 24)
    }

    // Checks that a character with no key on the US ANSI layout has no code.
    @Test func unknownCharacterIsNil() {
        #expect(code("é") == nil)
        #expect(code("€") == nil)
    }

    // Checks that each named key has a code.
    @Test func everyNamedKeyHasACode() {
        for name in KeyChord.NamedKey.allCases {
            #expect(code(name) != nil, "no code for \(name.rawValue)")
        }
    }

    // Checks that each modifier gives its event flag and no other.
    @Test func flags() {
        let commandShift = KeyCodeMap.flags(for: [.cmd, .shift])
        #expect(commandShift.contains(.maskCommand))
        #expect(commandShift.contains(.maskShift))
        #expect(!commandShift.contains(.maskControl))
        #expect(KeyCodeMap.flags(for: []).isEmpty)
        #expect(KeyCodeMap.flags(for: [.fn]) == .maskSecondaryFn)
        #expect(KeyCodeMap.flags(for: [.opt]) == .maskAlternate)
        #expect(KeyCodeMap.flags(for: [.ctrl]) == .maskControl)
    }

    // Checks that the key events are made with the flags, and none is posted.
    @Test func keyEventsGetFlags() throws {
        let events = try SystemKeystrokes.keyEvents(flags: .maskCommand) { isDown in
            CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
        }
        #expect(events.count == 2)
        #expect(events.allSatisfy { $0.flags.contains(.maskCommand) })
        #expect(events.map { $0.type } == [.keyDown, .keyUp])
    }

    // Checks that a failed event creation throws a fixed cause before any event is posted.
    @Test func failedEventThrows() {
        var asked: [Bool] = []
        do {
            _ = try SystemKeystrokes.keyEvents(flags: []) { isDown in
                asked.append(isDown)
                return isDown ? CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) : nil
            }
            Issue.record("no error was thrown")
        } catch let error as any FixedCauseError {
            #expect(error.cause == "cannot make event")
        } catch {
            Issue.record("the error has no fixed cause")
        }
        #expect(asked == [true, false])
    }
}
