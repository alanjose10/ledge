import Darwin
import Dispatch
import Foundation
import Synchronization

/// The write side of one connection, for a descriptor that does not block.
///
/// No call waits in the kernel. When the socket is full, a write source continues the work when the reader
/// has read, so a reader that does not read holds no thread. The owner applies the time limit of a stall.
final class SocketWriter: @unchecked Sendable {
    enum Failure: Sendable, Equatable {
        case tooManyPendingBytes
        case system(Int32)
    }

    private struct Shared {
        var pendingBytes = 0
        var stalledSince: ContinuousClock.Instant?
        var cancelled = false
        var onFailure: (@Sendable (Failure) -> Void)?
    }

    /// The written lines leave the array in groups of this count, so the removal does not copy the array for each line.
    private static let compactAtLines = 128

    private let descriptor: Int32
    private let queue: DispatchQueue
    private let maxPendingBytes: Int
    private let now: @Sendable () -> ContinuousClock.Instant
    private let onStall: @Sendable () -> Void
    private let shared: Mutex<Shared>

    // Used only on the queue.
    private var lines: [Data] = []
    private var nextLine = 0
    private var offset = 0
    private var afterLines: (@Sendable () -> Void)?
    /// Set after a failure or a cancel. No byte leaves after that.
    private var stopped = false
    private var source: (any DispatchSourceWrite)?
    /// True while the source waits for space in the socket. A cancel of a suspended source never runs its
    /// cancel handler, and a second resume crashes libdispatch, so each suspend and resume changes this flag.
    private var sourceWaits = false
    private var sourceCancelStarted = false
    private var afterSourceCancel: [@Sendable () -> Void] = []

    /// `onStall` runs on the queue each time the socket becomes full. `maxPendingBytes` bounds the memory
    /// that a reader that does not read can hold.
    init(
        descriptor: Int32, queue: DispatchQueue, maxPendingBytes: Int,
        now: @escaping @Sendable () -> ContinuousClock.Instant, onStall: @escaping @Sendable () -> Void
    ) {
        self.descriptor = descriptor
        self.queue = queue
        self.maxPendingBytes = maxPendingBytes
        self.now = now
        self.onStall = onStall
        shared = Mutex(Shared())
    }

    /// The time from which the socket took no byte while lines wait. Nil when no line waits for the reader.
    var stalledSince: ContinuousClock.Instant? { shared.withLock { $0.stalledSince } }

    /// The handler gets at most one system failure. Set it before the first `send`.
    func setFailureHandler(_ handler: @escaping @Sendable (Failure) -> Void) {
        shared.withLock { $0.onFailure = handler }
    }

    /// Queues one line. Safe from any thread, and it never blocks.
    func send(_ line: Data) {
        let accepted: Bool? = shared.withLock { shared in
            if shared.cancelled { return nil }
            guard shared.pendingBytes + line.count <= maxPendingBytes else { return false }
            shared.pendingBytes += line.count
            return true
        }
        guard let accepted else { return }
        guard accepted else {
            fail(.tooManyPendingBytes)
            return
        }
        queue.async {
            guard !self.stopped else {
                self.shared.withLock { $0.pendingBytes -= line.count }
                return
            }
            self.lines.append(line)
            // While the source waits, the socket is full, so a write now would only fail.
            if !self.sourceWaits { self.flush() }
        }
    }

    /// Runs `body` on the queue after the last byte of the lines that are queued now. A failure or a cancel drops it.
    func afterPendingLines(_ body: @escaping @Sendable () -> Void) {
        queue.async {
            // The owner holds the writer, and `body` can hold the owner. After a stop no code clears the block,
            // so a block that is kept then keeps the owner in memory.
            guard !self.stopped else { return }
            self.afterLines = body
            if !self.sourceWaits { self.flush() }
        }
    }

    /// Drops the lines that wait. Runs `done` on the queue when the writer no longer uses the descriptor,
    /// so the owner can close the descriptor after that.
    func cancel(_ done: @escaping @Sendable () -> Void) {
        shared.withLock { $0.cancelled = true }
        queue.async {
            self.stop()
            guard let source = self.source else {
                done()
                return
            }
            self.afterSourceCancel.append(done)
            guard !self.sourceCancelStarted else { return }
            self.sourceCancelStarted = true
            if !self.sourceWaits { source.resume() }
            self.sourceWaits = false
            source.cancel()
        }
    }

    // MARK: Queue

    private func flush() {
        guard !stopped else { return }
        while nextLine < lines.count {
            let line = lines[nextLine]
            guard offset < line.count else {
                lineDone()
                continue
            }
            let start = offset
            // The errno is read before any other call can change it.
            let (count, code): (Int, Int32) = line.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return (-1, EINVAL) }
                let count = write(descriptor, base + start, buffer.count - start)
                return (count, count < 0 ? errno : 0)
            }
            guard count > 0 else {
                if count < 0, code == EINTR { continue }
                if count < 0, code == EAGAIN {
                    waitForSpace()
                } else {
                    stop()
                    fail(.system(count < 0 ? code : EPIPE))
                }
                return
            }
            offset += count
            shared.withLock { shared in
                shared.pendingBytes -= count
                shared.stalledSince = nil
            }
        }
        lines.removeAll(keepingCapacity: true)
        nextLine = 0
        if sourceWaits {
            source?.suspend()
            sourceWaits = false
        }
        if let afterLines {
            self.afterLines = nil
            afterLines()
        }
    }

    private func lineDone() {
        lines[nextLine] = Data()
        nextLine += 1
        offset = 0
        if nextLine >= Self.compactAtLines {
            lines.removeFirst(nextLine)
            nextLine = 0
        }
    }

    /// The socket is full. The source calls `flush` again when the socket has space.
    private func waitForSpace() {
        let isNewStall = shared.withLock { shared in
            guard shared.stalledSince == nil else { return false }
            shared.stalledSince = now()
            return true
        }
        if !sourceWaits {
            if source == nil {
                let source = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
                source.setEventHandler { self.flush() }
                source.setCancelHandler { self.sourceCancelled() }
                self.source = source
            }
            source?.resume()
            sourceWaits = true
        }
        if isNewStall { onStall() }
    }

    private func stop() {
        stopped = true
        lines = []
        nextLine = 0
        offset = 0
        afterLines = nil
        shared.withLock { $0.stalledSince = nil }
        // After a failure the source must not fire again. A cancel resumes it before it cancels it.
        if sourceWaits, !sourceCancelStarted {
            source?.suspend()
            sourceWaits = false
        }
    }

    private func sourceCancelled() {
        source = nil
        let blocks = afterSourceCancel
        afterSourceCancel = []
        for block in blocks { block() }
    }

    private func fail(_ failure: Failure) {
        shared.withLock { $0.onFailure }?(failure)
    }
}
