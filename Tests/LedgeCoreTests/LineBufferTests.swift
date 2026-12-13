import Foundation
import Testing
@testable import LedgeCore

@Suite struct LineBufferTests {
    private func strings(_ lines: [Data]) -> [String] {
        lines.map { String(decoding: $0, as: UTF8.self) }
    }

    // Complete lines come out without the newline, and chunks join across calls.
    @Test func splitsLines() throws {
        var buffer = LineBuffer()
        #expect(strings(try buffer.append(Data("a\nb\n".utf8))) == ["a", "b"])
        #expect(strings(try buffer.append(Data("a".utf8))) == [])
        #expect(strings(try buffer.append(Data("b\nc".utf8))) == ["ab"])
        var other = LineBuffer()
        #expect(strings(try other.append(Data("\n\n".utf8))) == [])
    }

    // A partial line stays in the buffer until its newline arrives.
    @Test func keepsPartialLine() throws {
        var buffer = LineBuffer()
        #expect(strings(try buffer.append(Data("abc".utf8))) == [])
        #expect(strings(try buffer.append(Data("\n".utf8))) == ["abc"])
    }

    // A pending line over the limit throws; a line of exactly the limit is fine.
    @Test func rejectsLongLine() throws {
        var buffer = LineBuffer(maxLineBytes: 8)
        #expect(throws: LineBuffer.Overflow.lineTooLong) { try buffer.append(Data("123456789".utf8)) }
        var exact = LineBuffer(maxLineBytes: 8)
        #expect(strings(try exact.append(Data("12345678\n".utf8))) == ["12345678"])
        var split = LineBuffer(maxLineBytes: 8)
        #expect(strings(try split.append(Data("12345678".utf8))) == [])
        #expect(throws: LineBuffer.Overflow.lineTooLong) { try split.append(Data("9".utf8)) }
        var complete = LineBuffer(maxLineBytes: 8)
        #expect(throws: LineBuffer.Overflow.lineTooLong) { try complete.append(Data("123456789\n".utf8)) }
    }

    // A 4-byte character split over two appends comes out whole.
    @Test func handlesUTF8SplitAcrossChunks() throws {
        let bytes = Array("a😀b\n".utf8)
        var buffer = LineBuffer()
        #expect(strings(try buffer.append(Data(bytes[0..<3]))) == [])
        #expect(strings(try buffer.append(Data(bytes[3...]))) == ["a😀b"])
    }
}
