import Foundation

/// Splits a byte stream into lines. It works on bytes, so a UTF-8 character split across chunks stays whole.
public struct LineBuffer: Sendable {
    public enum Overflow: Error, Sendable { case lineTooLong }

    private let maxLineBytes: Int
    private var pending = Data()

    public init(maxLineBytes: Int = LedgeProtocol.maxLineBytes) {
        self.maxLineBytes = maxLineBytes
    }

    /// Returns the complete lines without "\n"; empty lines are skipped. After a throw, the state is undefined.
    public mutating func append(_ data: Data) throws -> [Data] {
        var lines: [Data] = []
        var start = data.startIndex
        while let newline = data[start...].firstIndex(of: 0x0A) {
            var line = pending
            line.append(data[start..<newline])
            pending = Data()
            guard line.count <= maxLineBytes else { throw Overflow.lineTooLong }
            if !line.isEmpty { lines.append(line) }
            start = newline + 1
        }
        pending.append(data[start...])
        guard pending.count <= maxLineBytes else { throw Overflow.lineTooLong }
        return lines
    }
}
