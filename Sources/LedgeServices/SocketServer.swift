import Darwin
import Dispatch
import LedgeCore
import Foundation
import Synchronization

/// The local API: a Unix socket server with one JSON object on each line (§9.4).
///
/// The listener and each connection run on Dispatch queues of their own. Swift tasks only
/// call the handler and queue lines; they never call a blocking system call.
public final class SocketServer: @unchecked Sendable {
    public enum StartError: Error, Sendable, Equatable { case alreadyRunning, pathTooLong, system(Int32) }

    // sockaddr_un.sun_path holds 104 bytes on macOS, and the last byte is the terminator.
    private static let maxPathBytes = 103
    /// A new connection above this count closes at once, so clients cannot use up the descriptors.
    public static let maxConnections = 64

    private struct Listener {
        let source: any DispatchSourceRead
        let closed: DispatchSemaphore
    }

    private let path: String
    private let handler: any RequestHandling
    /// Held for all of `start` and `stop`, so that these calls never overlap.
    private let lifecycle = NSLock()
    /// Set only while this instance runs, so only the instance that bound the path removes it.
    private var listener: Listener?
    private let connections = Mutex([ObjectIdentifier: Connection]())
    /// Used only on the accept queue.
    private var lastRefusalLog: ContinuousClock.Instant?

    public init(path: String, handler: any RequestHandling) {
        self.path = path
        self.handler = handler
    }

    public func start() throws {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard listener == nil else { throw StartError.alreadyRunning }
        let pathBytes = Array(path.utf8)
        guard pathBytes.count <= Self.maxPathBytes else { throw StartError.pathTooLong }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in pathBytes.enumerated() { buffer[index] = byte }
        }

        if try Self.someoneListens(at: address) { throw StartError.alreadyRunning }
        // A stale file from a crash. If the unlink fails, bind reports the cause.
        unlink(path)

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw StartError.system(errno) }
        var bound = false
        do {
            // Shell actions start child processes; they must not inherit the socket.
            try Self.check(fcntl(descriptor, F_SETFD, FD_CLOEXEC))
            try Self.check(fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK))
            try Self.check(Self.withAddress(address) { bind(descriptor, $0, $1) })
            bound = true
            try Self.check(chmod(path, 0o600))
            try Self.check(listen(descriptor, SOMAXCONN))
        } catch {
            close(descriptor)
            if bound { unlink(path) }
            LedgeLog.socket.error("Cannot start the socket server: \(String(describing: error), privacy: .public)")
            throw error
        }

        let queue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.socket.accept")
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let closed = DispatchSemaphore(value: 0)
        source.setEventHandler { self.acceptAll(descriptor) }
        source.setCancelHandler {
            close(descriptor)
            closed.signal()
        }
        source.resume()
        listener = Listener(source: source, closed: closed)
        LedgeLog.socket.info("Socket server started")
    }

    /// Closes the listener and all connections, and waits until no thread uses their descriptors.
    /// Do not call it from a Swift task: it blocks while the connections close.
    public func stop() {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard let listener else { return }
        self.listener = nil
        // The cancel handler runs after the last accept, so the table gets no new connection after the wait.
        listener.source.cancel()
        listener.closed.wait()
        let open = connections.withLock { Array($0.values) }
        for connection in open { connection.shutDown() }
        for connection in open { connection.waitUntilClosed() }
        if unlink(path) != 0, errno != ENOENT {
            LedgeLog.socket.error("Cannot remove the socket file: errno \(errno, privacy: .public)")
        }
        LedgeLog.socket.info("Socket server stopped")
    }

    /// Runs on the accept queue. The listener does not block, so the loop ends at EAGAIN.
    private func acceptAll(_ listenerDescriptor: Int32) {
        while true {
            let descriptor = accept(listenerDescriptor, nil, nil)
            if descriptor < 0 {
                let code = errno
                switch code {
                case EAGAIN: return
                case EINTR: continue
                case ECONNABORTED:
                    LedgeLog.socket.error("Cannot accept a connection: errno \(code, privacy: .public)")
                    continue
                default:
                    // EMFILE or ENFILE: the connection stays in the backlog, so pause before the source fires again.
                    LedgeLog.socket.error("Cannot accept a connection: errno \(code, privacy: .public)")
                    Thread.sleep(forTimeInterval: 0.1)
                    return
                }
            }
            if connections.withLock({ $0.count }) >= Self.maxConnections {
                close(descriptor)
                logRefusal()
                continue
            }
            if let code = Self.configure(descriptor) {
                LedgeLog.socket.error("Cannot set up a connection: errno \(code, privacy: .public)")
                close(descriptor)
                continue
            }
            let connection = Connection(descriptor: descriptor, handler: handler) { [weak self] closed in
                self?.connections.withLock { $0[ObjectIdentifier(closed)] = nil }
            }
            connections.withLock { $0[ObjectIdentifier(connection)] = connection }
            connection.start()
        }
    }

    /// At most one line each second, so a client that connects in a loop cannot flood the log.
    private func logRefusal() {
        let now = ContinuousClock.now
        if let last = lastRefusalLog, now - last < .seconds(1) { return }
        lastRefusalLog = now
        LedgeLog.socket.error("Refused a connection: too many connections")
    }

    /// Returns the errno of the first step that fails.
    private static func configure(_ descriptor: Int32) -> Int32? {
        // An accepted socket inherits O_NONBLOCK from the listener on Darwin. Writes must block for SO_SNDTIMEO.
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags & ~O_NONBLOCK) == 0,
              fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else { return errno }
        var enabled: Int32 = 1
        guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            return errno
        }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        guard setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            return errno
        }
        return nil
    }

    private static func someoneListens(at address: sockaddr_un) throws -> Bool {
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw StartError.system(errno) }
        defer { close(probe) }
        return withAddress(address) { connect(probe, $0, $1) } == 0
    }

    private static func withAddress(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = address
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private static func check(_ result: Int32) throws {
        if result < 0 { throw StartError.system(errno) }
    }
}

/// One client connection: a read source and a writer queue of its own, and one task that handles requests in order.
///
/// The descriptor is closed one time, after the read source is cancelled and the writer queue has drained.
private final class Connection: @unchecked Sendable {
    private enum Inbound: Sendable {
        case line(Data)
        case overflow
    }

    private struct State {
        var closing = false
        var pendingBytes = 0
        var consumer: Task<Void, Never>?
        /// Requests that the reader handed over and the consumer has not finished.
        var waitingRequests = 0
        /// A second resume crashes libdispatch, and a cancel of a suspended source never runs its cancel handler,
        /// so each suspend and resume decision changes this flag under the lock.
        var readSuspended = false
    }

    /// With SO_SNDTIMEO, this limit bounds the memory that a subscriber that does not read can hold.
    private static let maxPendingBytes = 8 * 1_048_576
    /// The reader stops at this count of waiting requests, so a client that does not read its replies
    /// cannot make the server decode its requests without end.
    private static let suspendAtWaitingRequests = 64
    private static let resumeAtWaitingRequests = 32

    private let descriptor: Int32
    private let handler: any RequestHandling
    private let onClosed: @Sendable (Connection) -> Void
    private let readQueue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.socket.read")
    private let writeQueue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.socket.write")
    private let readSource: any DispatchSourceRead
    private let inbound: AsyncStream<Inbound>
    private let inboundContinuation: AsyncStream<Inbound>.Continuation
    /// The reader and the writer each hold one count until they no longer use the descriptor.
    private let users = DispatchGroup()
    private let closed = DispatchGroup()
    private let state = Mutex(State())
    // Used only on the read queue.
    private var lineBuffer = LineBuffer()
    private var chunk = [UInt8](repeating: 0, count: 65_536)

    init(descriptor: Int32, handler: any RequestHandling, onClosed: @escaping @Sendable (Connection) -> Void) {
        self.descriptor = descriptor
        self.handler = handler
        self.onClosed = onClosed
        readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: readQueue)
        (inbound, inboundContinuation) = AsyncStream.makeStream(of: Inbound.self)
    }

    func start() {
        users.enter()
        users.enter()
        closed.enter()
        readSource.setEventHandler { self.readAvailable() }
        readSource.setCancelHandler { self.users.leave() }
        users.notify(queue: writeQueue) {
            close(self.descriptor)
            self.onClosed(self)
            self.closed.leave()
        }
        let consumer = Task { await self.serve() }
        let isClosing = state.withLock { state in
            state.consumer = consumer
            return state.closing
        }
        if isClosing { consumer.cancel() }
        readSource.resume()
    }

    /// Safe from any thread; only the first call acts. A shutdown wakes a reader or a writer that waits in the kernel.
    func shutDown() {
        let (isFirst, consumer, resumeRead) = state.withLock { state in
            defer {
                state.closing = true
                state.readSuspended = false
            }
            return (!state.closing, state.consumer, state.readSuspended)
        }
        guard isFirst else { return }
        shutdown(descriptor, SHUT_RDWR)
        // With `closing` set, no other call suspends or resumes the source, so this resume needs no lock.
        if resumeRead { readSource.resume() }
        readSource.cancel()
        writeQueue.async { self.users.leave() }
        inboundContinuation.finish()
        consumer?.cancel()
    }

    func waitUntilClosed() {
        closed.wait()
    }

    // MARK: Reader (read queue)

    private func readAvailable() {
        let count = chunk.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, MSG_DONTWAIT) }
        if count > 0 {
            do {
                let lines = try lineBuffer.append(Data(chunk[0..<count]))
                // The count goes up before the yield, so the consumer never counts below zero.
                state.withLock { state in
                    state.waitingRequests += lines.count
                    guard !state.closing, !state.readSuspended,
                          state.waitingRequests >= Self.suspendAtWaitingRequests else { return }
                    state.readSuspended = true
                    readSource.suspend()
                }
                for line in lines { inboundContinuation.yield(.line(line)) }
            } catch {
                inboundContinuation.yield(.overflow)
                endReading()
            }
        } else if count == 0 {
            // The client closed its side. The requests that arrived still get replies.
            endReading()
        } else {
            let code = errno
            guard code != EAGAIN, code != EINTR else { return }
            if code != ECONNRESET {
                LedgeLog.socket.error("Closed a connection: read failed, errno \(code, privacy: .public)")
            }
            shutDown()
        }
    }

    private func endReading() {
        readSource.cancel()
        inboundContinuation.finish()
    }

    // MARK: Requests (one task)

    private func serve() async {
        await withDiscardingTaskGroup { group in
            for await item in inbound {
                switch item {
                case .overflow:
                    sendReply(.failure(ProtocolError(code: .tooLarge, message: "line too long")), id: nil)
                case .line(let line):
                    defer { requestFinished() }
                    switch WireCodec.decodeRequest(line) {
                    case .failure(let error):
                        sendReply(.failure(error), id: nil)
                    case .success(let envelope):
                        guard case .subscribe(let pattern) = envelope.request else {
                            sendReply(await handler.handle(envelope.request), id: envelope.id)
                            continue
                        }
                        switch await handler.subscribe(pattern: pattern) {
                        case .failure(let error):
                            sendReply(.failure(error), id: envelope.id)
                        case .success(let changes):
                            // The reply is queued before the task exists, so it precedes every event.
                            sendReply(.ok, id: envelope.id)
                            group.addTask {
                                for await change in changes { self.sendEvent(change) }
                            }
                        }
                    }
                }
            }
            // The reader ended: close after the queued replies, which also ends the subscriptions.
            writeQueue.async { self.shutDown() }
            group.cancelAll()
        }
    }

    private func requestFinished() {
        state.withLock { state in
            state.waitingRequests -= 1
            guard !state.closing, state.readSuspended,
                  state.waitingRequests <= Self.resumeAtWaitingRequests else { return }
            state.readSuspended = false
            readSource.resume()
        }
    }

    /// A reply above the line limit, as a `list` of many large values, becomes `too_large`: the client cannot read it.
    private func sendReply(_ reply: Reply, id: JSONValue?) {
        let line = WireCodec.encode(reply, id: id)
        guard line.count > LedgeProtocol.maxLineBytes else {
            send(line)
            return
        }
        send(WireCodec.encode(.failure(ProtocolError(code: .tooLarge, message: "reply too large; use a prefix")), id: id))
    }

    /// One entry is at most 256 KB, so an event is below the line limit; a line above it is skipped all the same.
    private func sendEvent(_ change: StateChange) {
        let line = WireCodec.encode(change)
        guard line.count > LedgeProtocol.maxLineBytes else {
            send(line)
            return
        }
        LedgeLog.socket.debug("Skipped an event: line too long")
    }

    // MARK: Writer (write queue)

    /// Queues one line. It never blocks, so a task can call it.
    private func send(_ line: Data) {
        let accepted: Bool? = state.withLock { state in
            if state.closing { return nil }
            guard state.pendingBytes + line.count <= Self.maxPendingBytes else { return false }
            state.pendingBytes += line.count
            return true
        }
        guard let accepted else { return }
        guard accepted else {
            LedgeLog.socket.error("Closed a connection: too many pending bytes")
            shutDown()
            return
        }
        writeQueue.async {
            defer { self.state.withLock { $0.pendingBytes -= line.count } }
            guard !self.state.withLock({ $0.closing }) else { return }
            guard let code = self.writeAll(line) else { return }
            switch code {
            case EPIPE, ECONNRESET: break
            case EAGAIN: LedgeLog.socket.error("Closed a connection: write timed out")
            default: LedgeLog.socket.error("Closed a connection: write failed, errno \(code, privacy: .public)")
            }
            self.shutDown()
        }
    }

    /// Returns the errno of a failed write.
    private func writeAll(_ data: Data) -> Int32? {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return nil }
            var offset = 0
            while offset < buffer.count {
                let count = write(descriptor, base + offset, buffer.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    return count < 0 ? errno : EPIPE
                }
            }
            return nil
        }
    }
}
