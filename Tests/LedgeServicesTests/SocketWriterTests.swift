import Darwin
import Dispatch
import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

/// Two connected stream sockets. The writer end has the options that the server gives each connection.
private final class SocketPair {
    let writerEnd: Int32
    private(set) var readerEnd: Int32

    init() throws {
        var ends: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw SocketClientError.system(errno) }
        writerEnd = ends[0]
        readerEnd = ends[1]
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(readerEnd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        if let code = SocketServer.configure(writerEnd) { throw SocketClientError.system(code) }
    }

    deinit {
        close(writerEnd)
        closeReader()
    }

    func closeReader() {
        guard readerEnd >= 0 else { return }
        close(readerEnd)
        readerEnd = -1
    }

    /// Reads until `count` bytes are there. Stops before that if one read waits 2 s or the writer end is shut.
    func read(_ count: Int) -> Data {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while data.count < count {
            let got = Darwin.read(readerEnd, &chunk, min(chunk.count, count - data.count))
            if got < 0, errno == EINTR { continue }
            if got <= 0 { break }
            data.append(contentsOf: chunk[0..<got])
        }
        return data
    }
}

private final class FailureLog: Sendable {
    private let failures = Mutex<[SocketWriter.Failure]>([])

    var all: [SocketWriter.Failure] { failures.withLock { $0 } }

    func add(_ failure: SocketWriter.Failure) { failures.withLock { $0.append(failure) } }
}

/// Stops the writer and waits until it no longer uses the descriptor, so the test can close the descriptor.
private func stop(_ writer: SocketWriter) {
    let done = DispatchSemaphore(value: 0)
    writer.cancel { done.signal() }
    _ = done.wait(timeout: .now() + 10)
}

private let megabyte = 1_048_576

/// A test holds it only through a weak reference, so it is free when no block holds it.
private final class HeldObject: Sendable {}

@Suite struct SocketWriterTests {
    // Checks issue 28: lines for a reader that does not read never hold the queue of the writer.
    @Test func queueStaysFreeWhileTheReaderDoesNotRead() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let writer = SocketWriter(
            descriptor: pair.writerEnd, queue: queue, maxPendingBytes: 8 * megabyte, now: { .now }, onStall: {})
        defer { stop(writer) }

        // 2 MB is far more than the socket buffers hold, and the reader reads nothing.
        for _ in 0..<20 { writer.send(Data(repeating: 0x61, count: 100_000)) }

        // A block on the queue of the writer runs in less than 1 s. A write that waits holds the queue for 5 s.
        let ran = DispatchSemaphore(value: 0)
        queue.async { ran.signal() }
        #expect(ran.wait(timeout: .now() + 1) == .success)
    }

    // Checks that each byte arrives one time and in order after the socket was full.
    @Test func allBytesArriveInOrderAfterAStall() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let clock = TestClock()
        let stalls = Counter()
        let writer = SocketWriter(
            descriptor: pair.writerEnd, queue: queue, maxPendingBytes: 8 * megabyte, now: { clock.now },
            onStall: { stalls.increment() })
        defer { stop(writer) }

        // 40 lines of 50 KB, each with a byte value of its own. The reader reads nothing.
        var expected = Data()
        for index in 0..<40 {
            let line = Data(repeating: UInt8(index), count: 50_000)
            expected.append(line)
            writer.send(line)
        }

        // The socket is full: the writer reports one stall, with the time of the clock.
        #expect(waitUntilBlocking { writer.stalledSince != nil })
        #expect(writer.stalledSince == clock.now)
        #expect(stalls.value == 1)

        // The block for the end of the lines does not run while lines wait.
        let drained = DispatchSemaphore(value: 0)
        writer.afterPendingLines { drained.signal() }
        queue.sync {}
        #expect(drained.wait(timeout: .now()) == .timedOut)

        // The reader reads all bytes. Then the block runs, and the stall is over.
        #expect(pair.read(expected.count) == expected)
        #expect(drained.wait(timeout: .now() + 2) == .success)
        #expect(writer.stalledSince == nil)
    }

    // Checks the limit of the pending bytes: 1000 bytes are in, and one byte more gives a failure.
    @Test func pendingBytesLimit() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let failures = FailureLog()
        let writer = SocketWriter(descriptor: pair.writerEnd, queue: queue, maxPendingBytes: 1000, now: { .now }, onStall: {})
        writer.setFailureHandler { failures.add($0) }
        defer { stop(writer) }

        // The queue waits, so no byte leaves and the pending count is exact.
        let gate = DispatchSemaphore(value: 0)
        queue.async { _ = gate.wait(timeout: .now() + 2) }
        writer.send(Data(repeating: 0x61, count: 600))
        writer.send(Data(repeating: 0x62, count: 400))
        #expect(failures.all.isEmpty)
        writer.send(Data(repeating: 0x63, count: 1))
        #expect(failures.all == [.tooManyPendingBytes])

        // The 1000 bytes arrive after the queue runs again.
        gate.signal()
        #expect(pair.read(1000) == Data(repeating: 0x61, count: 600) + Data(repeating: 0x62, count: 400))
    }

    // Checks that a reader that went away gives one failure, and that later lines give no second one.
    @Test func closedReaderGivesOneFailure() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let failures = FailureLog()
        let writer = SocketWriter(descriptor: pair.writerEnd, queue: queue, maxPendingBytes: megabyte, now: { .now }, onStall: {})
        writer.setFailureHandler { failures.add($0) }
        defer { stop(writer) }

        // A child process that another suite starts at this moment holds a copy of the reader end until its exec,
        // and a write is then accepted. The test sends lines until one fails.
        pair.closeReader()
        #expect(waitUntilBlocking {
            writer.send(Data("one\n".utf8))
            return !failures.all.isEmpty
        })
        writer.send(Data("two\n".utf8))
        queue.sync {}
        #expect(failures.all == [.system(EPIPE)])
    }

    // Checks a cancel while lines wait for a full socket: the end block runs, and a later line goes nowhere.
    @Test func cancelWhileStalled() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let writer = SocketWriter(
            descriptor: pair.writerEnd, queue: queue, maxPendingBytes: 8 * megabyte, now: { .now }, onStall: {})

        // 2 MB for a reader that reads nothing.
        for _ in 0..<20 { writer.send(Data(repeating: 0x61, count: 100_000)) }
        #expect(waitUntilBlocking { writer.stalledSince != nil })

        // The end block of each cancel runs in less than 2 s.
        for _ in 0..<2 {
            let done = DispatchSemaphore(value: 0)
            writer.cancel { done.signal() }
            #expect(done.wait(timeout: .now() + 2) == .success)
        }

        // The reader gets only bytes from before the cancel: fewer than 2 MB, and no byte of the late line.
        writer.send(Data(repeating: 0x62, count: 10))
        queue.sync {}
        shutdown(pair.writerEnd, SHUT_WR)
        let received = pair.read(3 * megabyte)
        #expect(received.count < 2_000_000)
        #expect(received.allSatisfy { $0 == 0x61 })
    }

    // Checks that a writer after a cancel drops an end block: it does not run the block and does not keep it.
    @Test func endBlockAfterACancelIsDropped() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let writer = SocketWriter(
            descriptor: pair.writerEnd, queue: queue, maxPendingBytes: megabyte, now: { .now }, onStall: {})
        stop(writer)

        // The end block holds the only strong reference to an object.
        let ran = Counter()
        weak var held: HeldObject?
        do {
            let object = HeldObject()
            held = object
            writer.afterPendingLines {
                withExtendedLifetime(object) { ran.increment() }
            }
        }

        // The writer still exists, and the object is free.
        #expect(waitUntilBlocking { held == nil })
        #expect(ran.value == 0)
        withExtendedLifetime(writer) {}
    }

    // Checks that a writer after a write failure drops an end block, also before a cancel.
    @Test func endBlockAfterAFailureIsDropped() throws {
        let pair = try SocketPair()
        let queue = DispatchQueue(label: "SocketWriterTests")
        let failures = FailureLog()
        let writer = SocketWriter(descriptor: pair.writerEnd, queue: queue, maxPendingBytes: megabyte, now: { .now }, onStall: {})
        writer.setFailureHandler { failures.add($0) }
        defer { stop(writer) }

        // The reader went away, so a line fails. A child process that another suite starts at this moment holds
        // a copy of the reader end until its exec, and a write is then accepted. The test sends lines until one fails.
        pair.closeReader()
        #expect(waitUntilBlocking {
            writer.send(Data("one\n".utf8))
            return failures.all == [.system(EPIPE)]
        })

        // The end block holds the only strong reference to an object.
        let ran = Counter()
        weak var held: HeldObject?
        do {
            let object = HeldObject()
            held = object
            writer.afterPendingLines {
                withExtendedLifetime(object) { ran.increment() }
            }
        }

        // No cancel came, and the object is free.
        #expect(waitUntilBlocking { held == nil })
        #expect(ran.value == 0)
    }
}
