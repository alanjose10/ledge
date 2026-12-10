import Foundation

/// The nesting depth of arrays and objects. The JSON decoder, the encoder and `JSONValue` recurse once
/// for each level, so a deep value overflows the stack. Each check here is a loop, with no recursion.
public enum JSONDepth {
    /// The most levels in one request line or one state value. A scalar has depth 0, `[]` has depth 1.
    public static let limit = 32

    /// Scans raw JSON text. Brackets in strings do not count. Text that is not JSON gives a depth too;
    /// the decoder then rejects the text.
    ///
    /// The scan reads UTF-8 only, but the decoder also reads UTF-16 and UTF-32, where a byte of a
    /// character can be `"`. So data that is not plain UTF-8 gives `Int.max`: a byte order mark, or
    /// a NUL byte, which UTF-16 and UTF-32 text of ASCII JSON always has and valid UTF-8 JSON never has.
    public static func maximum(in data: Data) -> Int {
        let marks: [[UInt8]] = [[0xEF, 0xBB, 0xBF], [0xFE, 0xFF], [0xFF, 0xFE]]
        if marks.contains(where: { data.starts(with: $0) }) || data.contains(0x00) { return Int.max }
        var depth = 0
        var deepest = 0
        var inString = false
        var escaped = false
        for byte in data {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""):
                inString = true
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                depth += 1
                deepest = max(deepest, depth)
            case UInt8(ascii: "]"), UInt8(ascii: "}"):
                depth = max(0, depth - 1)
            default:
                break
            }
        }
        return deepest
    }

    /// Walks a value with a stack of its own.
    public static func maximum(of value: JSONValue) -> Int {
        var deepest = 0
        var pending: [(value: JSONValue, depth: Int)] = [(value, 0)]
        while let (next, depth) = pending.popLast() {
            switch next {
            case .array(let items):
                deepest = max(deepest, depth + 1)
                pending.append(contentsOf: items.map { ($0, depth + 1) })
            case .object(let members):
                deepest = max(deepest, depth + 1)
                pending.append(contentsOf: members.values.map { ($0, depth + 1) })
            case .null, .bool, .number, .string:
                break
            }
        }
        return deepest
    }
}
