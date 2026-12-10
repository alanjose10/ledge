import Foundation

public struct KeyChord: Sendable, Hashable {
    public enum Modifier: String, Sendable, CaseIterable { case cmd, shift, opt, ctrl, fn }

    public enum NamedKey: String, Sendable, CaseIterable {
        case `return`, tab, space, escape, delete, up, down, left, right, home, end, pageup, pagedown, plus
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12, f13, f14, f15, f16, f17, f18, f19, f20
    }

    public enum Key: Sendable, Hashable {
        case character(Character)
        case named(NamedKey)
    }

    public var modifiers: Set<Modifier>
    public var key: Key

    public init(modifiers: Set<Modifier>, key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    public init(parsing text: String) throws {
        let parts = text.split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard !parts.contains(where: \.isEmpty) else { throw KeyChordError.empty }
        var modifiers: Set<Modifier> = []
        for part in parts.dropLast() {
            guard let modifier = Modifier(rawValue: part) else { throw KeyChordError.unknownModifier(part) }
            guard modifiers.insert(modifier).inserted else { throw KeyChordError.duplicateModifier(part) }
        }
        let last = parts[parts.count - 1]
        let key: Key
        if let named = NamedKey(rawValue: last) {
            key = .named(named)
        } else if last.count == 1, let character = last.first {
            key = .character(character)
        } else {
            throw KeyChordError.unknownKey(last)
        }
        self.init(modifiers: modifiers, key: key)
    }
}

/// The text of a case can hold part of the chord, so do not log it above the debug level.
public enum KeyChordError: Error, Sendable, Equatable, CustomStringConvertible {
    case empty
    case unknownModifier(String)
    case duplicateModifier(String)
    case unknownKey(String)

    public var description: String {
        switch self {
        case .empty: "The key chord is empty or has an empty part."
        case .unknownModifier(let part): "The key chord has an unknown modifier: \(part)."
        case .duplicateModifier(let part): "The key chord has the modifier \(part) two times."
        case .unknownKey(let part): "The key chord has an unknown key: \(part)."
        }
    }
}
