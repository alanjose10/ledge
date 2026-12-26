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

    /// The most connections that hold a subscription at the same time. A subscriber has no idle limit,
    /// so without this limit the subscribers could take each place and keep all requests out.
    public static let maxSubscribers = 32
    /// The most subscriptions of one connection. Each subscription adds a stream and a task, and each publish
    /// examines each stream. A connection with a subscription has no idle limit, so only this limit bounds them.
    public static let maxSubscriptionsPerConnection = 16
    /// A connection with no subscription closes after this time with no complete request.
    /// A Claude Code hook ends after 400 ms, so the limit never closes its connection.
    public static let idleTimeout: Duration = .seconds(30)
    /// A connection closes when its socket is full for this time, because the client does not read.
    public static let writeTimeout: Duration = .seconds(5)

    private struct Listener {
        let source: any DispatchSourceRead
        let closed: DispatchSemaphore
    }

    private let path: String
    private let handler: any RequestHandling
    private let limits: ConnectionLimits
    private let subscriberPlaces = SubscriberPlaces(limit: SocketServer.maxSubscribers)
    /// The accepts and the sweeps run on this queue, also after a stop and a new start.
    private let queue = DispatchQueue(label: "io.github.alanjose10.Ledge.socket.accept")
    private let sweepTimer: any DispatchSourceTimer
    /// The time that the sweep timer has. Used only on the accept queue.
    private var sweepTime: ContinuousClock.Instant?
    /// Held for all of `start` and `stop`, so that these calls never overlap.
    private let lifecycle = NSLock()
    /// Set only while this instance runs, so only the instance that bound the path removes it.
    private var listener: Listener?
    private let connections = Mutex([ObjectIdentifier: Connection]())
    /// Used only on the accept queue.
    private var lastRefusalLog: ContinuousClock.Instant?

    /// A test gives short limits, or a `now` that only the test moves.
    public init(
        path: String, handler: any RequestHandling, idleTimeout: Duration = SocketServer.idleTimeout,
        writeTimeout: Duration = SocketServer.writeTimeout,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.path = path
        self.handler = handler
        limits = ConnectionLimits(idleTimeout: idleTimeout, writeTimeout: writeTimeout, now: now)
        sweepTimer = DispatchSource.makeTimerSource(queue: queue)
        sweepTimer.setEventHandler { [weak self] in _ = self?.sweep() }
        sweepTimer.schedule(deadline: .distantFuture)
        sweepTimer.resume()
    }

    deinit { sweepTimer.cancel() }

    var connectionCount: Int { connections.withLock { $0.count } }

    /// The count of the connections with a full socket, which wait for their client to read.
    var stalledConnectionCount: Int { connections.withLock { $0.values.count(where: \.isWriteStalled) } }

    /// Closes each connection that is past a time limit, and returns the count. The sweep timer makes the same check.
    @discardableResult
    func closeExpiredConnections() -> Int {
        queue.sync { sweep() }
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

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let closed = DispatchSemaphore(value: 0)
        source.setEventHandler {
            self.acceptAll(descriptor)
            // A new connection has a time limit, so the timer needs a new time.
            _ = self.sweep()
        }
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
            let connection = Connection(
                descriptor: descriptor, handler: handler, limits: limits, subscriberPlaces: subscriberPlaces,
                onStall: { [weak self] in self?.stallBegan() },
                onClosed: { [weak self] closed in self?.connections.withLock { $0[ObjectIdentifier(closed)] = nil } })
            connections.withLock { $0[ObjectIdentifier(connection)] = connection }
            connection.start()
        }
    }

    /// Safe from any thread. A connection calls it when its socket becomes full: it then has a write limit.
    /// A timer that fires before that limit finds the limit itself, so only a later timer needs a sweep now.
    /// A client that reads slowly starts many stalls, and most of them cost only this check.
    private func stallBegan() {
        queue.async { [weak self] in
            guard let self else { return }
            let limit = limits.now() + limits.writeTimeout
            if let sweepTime, sweepTime <= limit { return }
            _ = sweep()
        }
    }

    /// Runs on the accept queue. Closes each connection that is past a time limit, and sets the timer to the
    /// earliest limit of the others. With no limit, as with subscribers only, the timer does not fire.
    private func sweep() -> Int {
        let now = limits.now()
        var closed = 0
        var next: ContinuousClock.Instant?
        for connection in connections.withLock({ Array($0.values) }) {
            switch connection.check(at: now) {
            case .expired(.idle):
                LedgeLog.socket.info("Closed a connection: idle")
                connection.shutDown()
                closed += 1
            case .expired(.writeStalled):
                LedgeLog.socket.error("Closed a connection: write timed out")
                connection.shutDown()
                closed += 1
            case .open(let limit):
                if let limit { next = min(next ?? limit, limit) }
            }
        }
        sweepTime = next
        if let next {
            // A leeway of one tenth lets the system join this timer with others. A limit can be late by that much.
            let wait = next - now
            sweepTimer.schedule(
                deadline: .now() + Self.dispatchInterval(wait),
                leeway: Self.dispatchInterval(min(wait / 10, .seconds(1))))
        } else {
            sweepTimer.schedule(deadline: .distantFuture)
        }
        return closed
    }

    /// Between 1 ms and 1 day, so the result is never negative and never overflows.
    private static func dispatchInterval(_ duration: Duration) -> DispatchTimeInterval {
        let bounded = min(max(duration, .milliseconds(1)), .seconds(86_400))
        let (seconds, attoseconds) = bounded.components
        return .nanoseconds(Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
    }

    /// At most one line each second, so a client that connects in a loop cannot flood the log.
    private func logRefusal() {
        let now = ContinuousClock.now
        if let last = lastRefusalLog, now - last < .seconds(1) { return }
        lastRefusalLog = now
        LedgeLog.socket.error("Refused a connection: too many connections")
    }

    /// Returns the errno of the first step that fails.
    static func configure(_ descriptor: Int32) -> Int32? {
        // No read and no write waits in the kernel. An accepted socket inherits O_NONBLOCK from the listener
        // on Darwin, but the socket pair of a test does not.
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0,
              fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else { return errno }
        var enabled: Int32 = 1
        guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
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

/// The time limits of a connection, and the clock that measures them.
private struct ConnectionLimits: Sendable {
    let idleTimeout: Duration
    let writeTimeout: Duration
    let now: @Sendable () -> ContinuousClock.Instant
}

/// The count of the connections of one server that hold a subscription.
private final class SubscriberPlaces: Sendable {
    private let limit: Int
    private let taken = Mutex(0)

    init(limit: Int) { self.limit = limit }

    func take() -> Bool {
        taken.withLock { taken in
            guard taken < limit else { return false }
            taken += 1
            return true
        }
    }

    func give() { taken.withLock { $0 -= 1 } }
}

/// One client connection: a read source and a writer of its own, and one task that handles requests in order.
///
/// The descriptor is closed one time, after the read source is cancelled and the writer no longer uses it.
private final class Connection: @unchecked Sendable {
    private enum Inbound: Sendable {
        case line(Data)
        case overflow
    }

    enum Expiry { case idle, writeStalled }

    enum Check {
        /// The connection stays open. `until` is its next time limit, or nil when it has none.
        case open(until: ContinuousClock.Instant?)
        case expired(Expiry)
    }

    private struct State {
        var closing = false
        var consumer: Task<Void, Never>?
        /// Requests that the reader handed over and the consumer has not finished.
        var waitingRequests = 0
        /// A second resume crashes libdispatch, and a cancel of a suspended source never runs its cancel handler,
        /// so each suspend and resume decision changes this flag under the lock.
        var readSuspended = false
        /// The latest of these times: the accept, the last complete request line, the end of the last request.
        var lastActivity: ContinuousClock.Instant
        /// True while the connection holds one place of `subscriberPlaces`.
        var holdsSubscriberPlace = false
        /// A connection with a subscription sends nothing more, so it has no idle limit.
        var subscriptions = 0
    }

    /// With the write limit, this limit bounds the memory that a subscriber that does not read can hold.
    private static let maxPendingBytes = 8 * 1_048_576
    /// The reader stops at this count of waiting requests, so a client that does not read its replies
    /// cannot make the server decode its requests without end.
    private static let suspendAtWaitingRequests = 64
    private static let resumeAtWaitingRequests = 32

    private let descriptor: Int32
    private let handler: any RequestHandling
    private let limits: ConnectionLimits
    private let subscriberPlaces: SubscriberPlaces
    private let onClosed: @Sendable (Connection) -> Void
    private let readQueue = DispatchQueue(label: "io.github.alanjose10.Ledge.socket.read")
    private let writeQueue = DispatchQueue(label: "io.github.alanjose10.Ledge.socket.write")
    private let readSource: any DispatchSourceRead
    private let writer: SocketWriter
    private let inbound: AsyncStream<Inbound>
    private let inboundContinuation: AsyncStream<Inbound>.Continuation
    /// The reader and the writer each hold one count until they no longer use the descriptor.
    private let users = DispatchGroup()
    private let closed = DispatchGroup()
    private let state: Mutex<State>
    // Used only on the read queue.
    private var lineBuffer = LineBuffer()
    private var chunk = [UInt8](repeating: 0, count: 65_536)

    init(
        descriptor: Int32, handler: any RequestHandling, limits: ConnectionLimits, subscriberPlaces: SubscriberPlaces,
        onStall: @escaping @Sendable () -> Void, onClosed: @escaping @Sendable (Connection) -> Void
    ) {
        self.descriptor = descriptor
        self.handler = handler
        self.limits = limits
        self.subscriberPlaces = subscriberPlaces
        self.onClosed = onClosed
        state = Mutex(State(lastActivity: limits.now()))
        writer = SocketWriter(
            descriptor: descriptor, queue: writeQueue, maxPendingBytes: Self.maxPendingBytes, now: limits.now,
            onStall: onStall)
        readSource = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: readQueue)
        (inbound, inboundContinuation) = AsyncStream.makeStream(of: Inbound.self)
    }

    func start() {
        users.enter()
        users.enter()
        closed.enter()
        readSource.setEventHandler { self.readAvailable() }
        readSource.setCancelHandler { self.users.leave() }
        writer.setFailureHandler { [weak self] in self?.writeFailed($0) }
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

    /// Safe from any thread; only the first call acts.
    func shutDown() {
        let (isFirst, consumer, resumeRead, heldPlace) = state.withLock { state in
            defer {
                state.closing = true
                state.readSuspended = false
                state.holdsSubscriberPlace = false
            }
            return (!state.closing, state.consumer, state.readSuspended, state.holdsSubscriberPlace)
        }
        guard isFirst else { return }
        if heldPlace { subscriberPlaces.give() }
        shutdown(descriptor, SHUT_RDWR)
        // With `closing` set, no other call suspends or resumes the source, so this resume needs no lock.
        if resumeRead { readSource.resume() }
        readSource.cancel()
        writer.cancel { self.users.leave() }
        inboundContinuation.finish()
        consumer?.cancel()
    }

    func waitUntilClosed() {
        closed.wait()
    }

    var isWriteStalled: Bool { writer.stalledSince != nil }

    /// Safe from any thread.
    func check(at now: ContinuousClock.Instant) -> Check {
        let writeLimit = writer.stalledSince.map { $0 + limits.writeTimeout }
        return state.withLock { state in
            guard !state.closing else { return .open(until: nil) }
            if let writeLimit, now >= writeLimit { return .expired(.writeStalled) }
            guard state.subscriptions == 0 else { return .open(until: writeLimit) }
            // The time of a request in work is not idle time, so the next check comes one timeout later.
            let idleLimit = (state.waitingRequests == 0 ? state.lastActivity : now) + limits.idleTimeout
            if now >= idleLimit { return .expired(.idle) }
            return .open(until: min(writeLimit ?? idleLimit, idleLimit))
        }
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
                    // Bytes with no complete line do not count, so a client cannot hold a place with a slow line.
                    if !lines.isEmpty { state.lastActivity = limits.now() }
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
                        // Only this task changes the count, so no other subscribe can come between the check and the add.
                        guard state.withLock({ $0.subscriptions }) < SocketServer.maxSubscriptionsPerConnection else {
                            sendReply(.failure(ProtocolError(code: .tooLarge, message: "too many subscriptions")), id: envelope.id)
                            continue
                        }
                        guard takeSubscriberPlace() else {
                            sendReply(.failure(ProtocolError(code: .tooLarge, message: "too many subscribers")), id: envelope.id)
                            continue
                        }
                        switch await handler.subscribe(pattern: pattern) {
                        case .failure(let error):
                            giveSubscriberPlaceIfUnused()
                            sendReply(.failure(error), id: envelope.id)
                        case .success(let changes):
                            // Before the reply, so a client that has the reply has no idle limit.
                            state.withLock { $0.subscriptions += 1 }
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
            writer.afterPendingLines { self.shutDown() }
            group.cancelAll()
        }
    }

    /// True when the connection holds a place, also one that it took now. A connection that closes takes none,
    /// because `shutDown` gave its place back already.
    private func takeSubscriberPlace() -> Bool {
        state.withLock { state in
            if state.holdsSubscriberPlace { return true }
            guard !state.closing, subscriberPlaces.take() else { return false }
            state.holdsSubscriberPlace = true
            return true
        }
    }

    private func giveSubscriberPlaceIfUnused() {
        let give = state.withLock { state in
            guard state.holdsSubscriberPlace, state.subscriptions == 0 else { return false }
            state.holdsSubscriberPlace = false
            return true
        }
        if give { subscriberPlaces.give() }
    }

    private func requestFinished() {
        state.withLock { state in
            state.waitingRequests -= 1
            state.lastActivity = limits.now()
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

    // MARK: Writer

    /// Queues one line. It never blocks, so a task can call it.
    private func send(_ line: Data) {
        writer.send(line)
    }

    private func writeFailed(_ failure: SocketWriter.Failure) {
        switch failure {
        case .tooManyPendingBytes: LedgeLog.socket.error("Closed a connection: too many pending bytes")
        case .system(EPIPE), .system(ECONNRESET): break
        case .system(let code): LedgeLog.socket.error("Closed a connection: write failed, errno \(code, privacy: .public)")
        }
        shutDown()
    }
}
