import CoreGraphics
import Testing
import EdgeCore
@testable import EdgeServices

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
}
