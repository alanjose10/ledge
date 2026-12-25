import Darwin
import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

private func makeHandler() -> LedgeRequestHandler {
    let pages = RecordingPages()
    let runner = ActionRunner(workspace: RecordingWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { pages })
    let store = StateStore()
    return LedgeRequestHandler(store: store, runner: runner, reload: {}, claude: ClaudeSessionService(store: store))
}

private func makeServer(_ path: String) -> SocketServer {
    SocketServer(path: path, handler: makeHandler())
}

/// A server that reads the time from `clock`, so a test moves the time and then calls `closeExpiredConnections`.
/// The server also makes this check after each accept. A test calls it one time before it moves the time,
/// so that no check of an accept is still in work.
private func makeServer(_ path: String, clock: TestClock) -> SocketServer {
    SocketServer(path: path, handler: makeHandler(), now: { clock.now })
}

/// Takes 10 ms for each request, so a client can send requests much faster than the server serves them.
private struct SlowHandler: RequestHandling {
    func handle(_ request: Request) async -> Reply {
        try? await Task.sleep(for: .milliseconds(10))
        return .version(1)
    }

    func subscribe(pattern: String) async -> Result<AsyncStream<StateChange>, ProtocolError> {
        .failure(ProtocolError(code: .badRequest, message: "no subscriptions"))
    }
}

/// Ping lines with the ids 0 to count - 1, as one block of bytes.
private func pingLines(_ count: Int) -> Data {
    var data = Data()
    for index in 0..<count { data.append(WireCodec.encode(.ping, id: .number(Double(index)))) }
    return data
}

private func removeFolder(_ folder: String) {
    try? FileManager.default.removeItem(atPath: folder)
}

private func fileExists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}

private func json(_ text: String) throws -> JSONValue {
    try LedgeJSON.decoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite(.serialized) struct SocketServerTests {
    // Checks the socket file and its mode.
    @Test func startMakesSocketWithMode0600() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        var info = stat()
        #expect(lstat(path, &info) == 0)
        #expect(info.st_mode & S_IFMT == S_IFSOCK)
        #expect(info.st_mode & 0o777 == 0o600)
    }

    // Checks one full request over the socket.
    @Test func publishAndGetOverSocket() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        let client = try SocketClient(path: path, timeout: 2)
        #expect(try client.request(.publish(topic: "a.b", value: .object(["n": .number(1)]), ttl: nil)) == .ok)
        guard case .entry(let entry) = try client.request(.get(topic: "a.b")) else {
            Issue.record("get did not give an entry")
            return
        }
        #expect(entry.topic.name == "a.b")
        #expect(entry.value == .object(["n": .number(1)]))
    }

    // Checks the subscription stream.
    @Test func subscribeStreamsChanges() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // Client A subscribes and gets the ok reply first.
        let subscriber = try SocketClient(path: path, timeout: 2)
        try subscriber.send(.subscribe(pattern: "a.*"), id: .number(1))
        #expect(try subscriber.readMessage() == .reply(id: .number(1), .ok))

        // Client B publishes and deletes a matching topic.
        let publisher = try SocketClient(path: path, timeout: 2)
        #expect(try publisher.request(.publish(topic: "a.x", value: .number(5), ttl: nil)) == .ok)
        #expect(try publisher.request(.delete(topic: "a.x")) == .ok)

        // Client A gets one set event and one removed event, in order.
        guard case .event(.set(let entry)) = try subscriber.readMessage() else {
            Issue.record("the first event is not a set")
            return
        }
        #expect(entry.topic.name == "a.x")
        #expect(entry.value == .number(5))
        #expect(try subscriber.readMessage() == .event(.removed(Topic("a.x")!)))
    }

    // Checks the one-instance rule and a stale file (Review Focus 5).
    @Test func secondServerIsRejectedAndStaleFileIsReplaced() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let first = makeServer(path)
        defer { first.stop() }
        try first.start()

        // A second server on the same path fails, and its stop leaves the file of the first.
        let second = makeServer(path)
        defer { second.stop() }
        #expect(throws: SocketServer.StartError.alreadyRunning) { try second.start() }
        second.stop()
        #expect(fileExists(path))
        #expect(try SocketClient(path: path, timeout: 2).request(.ping) == .version(1))

        // A stale socket file from a crash does not stop a new server.
        first.stop()
        try makeStaleSocketFile(path)
        #expect(fileExists(path))
        let third = makeServer(path)
        defer { third.stop() }
        try third.start()
        #expect(try SocketClient(path: path, timeout: 2).request(.ping) == .version(1))
    }

    // Checks bad input on a connection.
    @Test func badLinesGetErrorsAndConnectionSurvives() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // A line that is not JSON gets a failure with no id.
        let raw = try RawSocket(path: path)
        #expect(raw.send(Data("nope\n".utf8)))
        guard case .reply(let id, let reply)? = raw.readMessage() else {
            Issue.record("no reply to a bad line")
            return
        }
        #expect(id == nil)
        #expect(failureCode(reply) == .badRequest)

        // The same connection still answers a ping.
        #expect(raw.send(WireCodec.encode(.ping, id: .number(7))))
        #expect(raw.readMessage() == .reply(id: .number(7), .version(1)))
    }

    // Checks the line limit.
    @Test func oversizeLineClosesConnection() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // A line one byte above the limit gets too_large, then the server closes the connection.
        let raw = try RawSocket(path: path)
        raw.send(Data(repeating: 0x61, count: LedgeProtocol.maxLineBytes + 1))
        guard case .reply(let id, let reply)? = raw.readMessage() else {
            Issue.record("no reply to an oversize line")
            return
        }
        #expect(id == nil)
        #expect(failureCode(reply) == .tooLarge)
        #expect(raw.readLine() == .closed)

        // A new client still gets an answer.
        #expect(try SocketClient(path: path, timeout: 2).request(.ping) == .version(1))
    }

    // Checks idle and broken clients (Review Focus 2).
    @Test func idleAndHalfLineClientsDoNotBlock() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // Client A sends nothing; client B sends half a line and goes away.
        let idle = try RawSocket(path: path)
        let broken = try RawSocket(path: path)
        #expect(broken.send(Data(#"{"op":"pi"#.utf8)))
        broken.close()

        // Client C gets its answer in less than 1 s.
        let start = Date()
        #expect(try SocketClient(path: path, timeout: 2).request(.ping) == .version(1))
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(idle.descriptor >= 0)
    }

    // Checks a subscriber that does not read (Review Focus 3).
    @Test func stalledSubscriberDoesNotBlockOthers() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // Client A subscribes to all topics and then never reads.
        let stalled = try RawSocket(path: path)
        #expect(stalled.send(WireCodec.encode(.subscribe(pattern: "*"), id: .number(1))))
        #expect(stalled.readMessage() == .reply(id: .number(1), .ok))

        // Client B publishes 2000 values of 1 KB; each reply arrives in less than 1 s.
        let publisher = try SocketClient(path: path, timeout: 2)
        let value = JSONValue.string(String(repeating: "v", count: 1024))
        let start = Date()
        var slowest: TimeInterval = 0
        for index in 0..<2000 {
            let sent = Date()
            let reply = try publisher.request(.publish(topic: "load.t\(index % 10)", value: value, ttl: nil))
            slowest = max(slowest, Date().timeIntervalSince(sent))
            guard reply == .ok else {
                Issue.record("publish \(index) failed")
                return
            }
        }
        #expect(try publisher.request(.ping) == .version(1))
        #expect(slowest < 1)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    // Checks the origin rule over the real socket.
    @Test func forbiddenActionOverSocket() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        let client = try SocketClient(path: path, timeout: 2)
        let openURL = try client.request(.action(try json(#"{"kind":"open-url","url":"https://example.com"}"#)))
        #expect(failureCode(openURL) == .forbidden)
        #expect(try client.request(.action(try json(#"{"kind":"page","to":"next"}"#))) == .ok)
    }

    // Checks that a client that goes away does not kill the process.
    @Test func clientGoneDuringStreamIsHarmless() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // Client A subscribes to all topics and closes.
        let gone = try SocketClient(path: path, timeout: 2)
        #expect(try gone.request(.subscribe(pattern: "*")) == .ok)
        gone.close()

        // Client B publishes 50 values and gets every reply; a write to A cannot raise SIGPIPE.
        let publisher = try SocketClient(path: path, timeout: 2)
        for index in 0..<50 {
            #expect(try publisher.request(.publish(topic: "gone.t\(index)", value: .number(Double(index)), ttl: nil)) == .ok)
        }
        #expect(try publisher.request(.ping) == .version(1))
    }

    // Checks a reply above the line limit (I1).
    @Test func oversizeReplyGivesTooLarge() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // 5 topics of 250 KB each: one entry fits a line, all 5 do not.
        let client = try SocketClient(path: path, timeout: 2)
        let value = JSONValue.string(String(repeating: "v", count: 250_000))
        for index in 0..<5 {
            #expect(try client.request(.publish(topic: "big.t\(index)", value: value, ttl: nil)) == .ok)
        }

        // A list with no prefix gets too_large with a fixed message.
        #expect(try client.request(.list(prefix: nil))
            == .failure(ProtocolError(code: .tooLarge, message: "reply too large; use a prefix")))

        // A list with a prefix that matches one topic gets that entry, on the same connection.
        guard case .entries(let entries) = try client.request(.list(prefix: "big.t3")) else {
            Issue.record("list with a prefix did not give entries")
            return
        }
        #expect(entries.map(\.topic.name) == ["big.t3"])
        #expect(entries.first?.value == value)
        #expect(try client.request(.ping) == .version(1))
    }

    // Checks the connection limit (M2).
    @Test func connectionLimit() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()
        #expect(SocketServer.maxConnections == 64)

        // 64 idle connections are open; each one gets a ping reply, so the server holds all 64.
        var open: [RawSocket] = []
        for index in 0..<64 {
            let raw = try RawSocket(path: path)
            #expect(raw.send(WireCodec.encode(.ping, id: .number(Double(index)))))
            #expect(raw.readMessage() == .reply(id: .number(Double(index)), .version(1)))
            open.append(raw)
        }

        // The server closes the 65th connection at once.
        let extra = try RawSocket(path: path)
        #expect(extra.readLine() == .closed)

        // After one of the 64 closes, a new client gets a ping reply.
        open.removeFirst().close()
        var reply: Reply?
        _ = waitUntilBlocking(poll: .milliseconds(20)) {
            reply = try? SocketClient(path: path, timeout: 1).request(.ping)
            return reply != nil
        }
        #expect(reply == .version(1))
        #expect(open.count == 63)
    }

    // Checks that stop does not wait for a write that a stalled subscriber blocks (T5).
    @Test func stopWithStalledSubscriberIsFast() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // Client A subscribes to all topics and then never reads.
        let stalled = try RawSocket(path: path)
        #expect(stalled.send(WireCodec.encode(.subscribe(pattern: "*"), id: .number(1))))
        #expect(stalled.readMessage() == .reply(id: .number(1), .ok))

        // Client B publishes 2 MB, far more than the socket buffers hold, so a write to A blocks.
        let publisher = try SocketClient(path: path, timeout: 2)
        let value = JSONValue.string(String(repeating: "v", count: 100_000))
        for index in 0..<20 {
            #expect(try publisher.request(.publish(topic: "stall.t\(index)", value: value, ttl: nil)) == .ok)
        }
        // No event shows that the write to A blocks, so the test gives the server 200 ms to fill the buffer.
        Thread.sleep(forTimeInterval: 0.2)

        // Stop returns in less than 2 s, below the 5 s write timeout.
        let start = Date()
        server.stop()
        #expect(Date().timeIntervalSince(start) < 2)
    }

    // Checks stop.
    @Test func stopRemovesSocketFile() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()
        #expect(fileExists(path))

        server.stop()
        #expect(!fileExists(path))
        #expect(throws: SocketClientError.notRunning) { _ = try SocketClient(path: path, timeout: 2) }
    }

    // Checks the inbound bound: a client that pipelines far more requests than the handler serves still gets every reply.
    @Test func pipelinedRequestsAllGetReplies() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = SocketServer(path: path, handler: SlowHandler())
        defer { server.stop() }
        try server.start()

        // The client writes 500 ping lines in one write, far above the bound of 64 waiting requests.
        let raw = try RawSocket(path: path, timeout: 10)
        #expect(raw.send(pingLines(500)))

        // The client reads 500 replies, in the order of the requests.
        for index in 0..<500 {
            let message = raw.readMessage()
            guard message == .reply(id: .number(Double(index)), .version(1)) else {
                Issue.record("reply \(index) is wrong: \(String(describing: message))")
                return
            }
        }
    }

    // Checks a close while the read source is suspended.
    @Test func closeWhileSuspendedFreesConnection() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = SocketServer(path: path, handler: SlowHandler())
        defer { server.stop() }
        try server.start()

        // Client A writes 500 ping lines, which suspends its read source, and closes at once.
        let raw = try RawSocket(path: path)
        #expect(raw.send(pingLines(500)))
        raw.close()

        // Client B gets a ping reply in less than 2 s.
        let start = Date()
        #expect(try SocketClient(path: path, timeout: 2).request(.ping) == .version(1))
        #expect(Date().timeIntervalSince(start) < 2)

        // Stop returns in less than 2 s, so the connection of client A closed.
        let stopStart = Date()
        server.stop()
        #expect(Date().timeIntervalSince(stopStart) < 2)
    }

    // Checks the idle limit: a connection with no complete request closes at 30 s, and not before.
    @Test func idleConnectionClosesAtTheTimeout() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let clock = TestClock()
        let server = makeServer(path, clock: clock)
        defer { server.stop() }
        try server.start()
        #expect(SocketServer.idleTimeout == .seconds(30))

        // Client A sends nothing; client B sends half a line.
        let idle = try RawSocket(path: path)
        let half = try RawSocket(path: path)
        #expect(half.send(Data(#"{"op":"pi"#.utf8)))
        #expect(waitUntilBlocking { server.connectionCount == 2 })
        #expect(server.closeExpiredConnections() == 0)

        // 1 ms before the limit, the server closes nothing.
        clock.advance(by: .seconds(30) - .milliseconds(1))
        #expect(server.closeExpiredConnections() == 0)

        // At the limit, the server closes the two connections.
        clock.advance(by: .milliseconds(1))
        #expect(server.closeExpiredConnections() == 2)
        #expect(idle.readLine() == .closed)
        #expect(half.readLine() == .closed)
    }

    // Checks that a complete request starts the idle time again.
    @Test func requestRestartsTheIdleTime() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let clock = TestClock()
        let server = makeServer(path, clock: clock)
        defer { server.stop() }
        try server.start()

        // The client sends a ping 29 s after the connect.
        let raw = try RawSocket(path: path)
        #expect(waitUntilBlocking { server.connectionCount == 1 })
        #expect(server.closeExpiredConnections() == 0)
        clock.advance(by: .seconds(29))
        #expect(raw.send(WireCodec.encode(.ping, id: .number(1))))
        #expect(raw.readMessage() == .reply(id: .number(1), .version(1)))

        // 58 s after the connect, and 29 s after the ping, the connection is still open.
        clock.advance(by: .seconds(29))
        #expect(server.closeExpiredConnections() == 0)

        // The server can finish the request a moment after the reply, so each round adds 30 s with no request.
        var closed = 0
        _ = waitUntilBlocking {
            clock.advance(by: .seconds(30))
            closed += server.closeExpiredConnections()
            return closed > 0
        }
        #expect(closed == 1)
        #expect(raw.readLine() == .closed)
    }

    // Checks that the idle limit does not close a subscriber, which sends nothing after its request.
    @Test func subscriberHasNoIdleLimit() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let clock = TestClock()
        let server = makeServer(path, clock: clock)
        defer { server.stop() }
        try server.start()

        // Client A subscribes. Client B sends nothing, so its close shows that the check ran.
        let subscriber = try SocketClient(path: path, timeout: 2)
        try subscriber.send(.subscribe(pattern: "a.*"), id: .number(1))
        #expect(try subscriber.readMessage() == .reply(id: .number(1), .ok))
        let idle = try RawSocket(path: path)
        #expect(waitUntilBlocking { server.connectionCount == 2 })
        #expect(server.closeExpiredConnections() == 0)

        // One hour later, the server closes only client B.
        clock.advance(by: .seconds(3600))
        #expect(server.closeExpiredConnections() == 1)
        #expect(idle.readLine() == .closed)

        // Client A still gets an event.
        #expect(try SocketClient(path: path, timeout: 2).request(.publish(topic: "a.x", value: .number(5), ttl: nil)) == .ok)
        guard case .event(.set(let entry)) = try subscriber.readMessage() else {
            Issue.record("the subscriber got no event")
            return
        }
        #expect(entry.topic.name == "a.x")
    }

    // Checks issue 28: 64 idle connections keep a new client out only until the idle limit.
    @Test func idleConnectionsFreeTheirPlaces() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let clock = TestClock()
        let server = makeServer(path, clock: clock)
        defer { server.stop() }
        try server.start()

        // 64 connections send nothing, so the server closes connection 65 at once.
        var open: [RawSocket] = []
        for _ in 0..<64 { open.append(try RawSocket(path: path)) }
        #expect(waitUntilBlocking { server.connectionCount == 64 })
        let extra = try RawSocket(path: path)
        #expect(extra.readLine() == .closed)
        #expect(server.closeExpiredConnections() == 0)

        // At the idle limit the server closes all 64, and a new client gets a ping reply.
        clock.advance(by: .seconds(30))
        #expect(server.closeExpiredConnections() == 64)
        var reply: Reply?
        _ = waitUntilBlocking(poll: .milliseconds(20)) {
            reply = try? SocketClient(path: path, timeout: 1).request(.ping)
            return reply != nil
        }
        #expect(reply == .version(1))
        #expect(open.count == 64)
    }

    // Checks the subscriber limit: 32 connections can subscribe, so 32 places stay for requests.
    @Test func subscriberLimit() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()
        #expect(SocketServer.maxSubscribers == 32)

        // 32 connections subscribe.
        var subscribers: [SocketClient] = []
        for _ in 0..<32 {
            let client = try SocketClient(path: path, timeout: 2)
            #expect(try client.request(.subscribe(pattern: "*")) == .ok)
            subscribers.append(client)
        }

        // Connection 33 gets an error for its subscribe, and still gets a ping reply.
        let extra = try SocketClient(path: path, timeout: 2)
        #expect(try extra.request(.subscribe(pattern: "*"))
            == .failure(ProtocolError(code: .tooLarge, message: "too many subscribers")))
        #expect(try extra.request(.ping) == .version(1))

        // A second subscription on a connection that has one needs no new place.
        #expect(try subscribers[0].request(.subscribe(pattern: "a.*")) == .ok)

        // After one subscriber closes, connection 33 can subscribe.
        subscribers.removeFirst().close()
        var reply: Reply?
        _ = waitUntilBlocking(poll: .milliseconds(20)) {
            reply = try? extra.request(.subscribe(pattern: "*"))
            return reply == .ok
        }
        #expect(reply == .ok)
    }

    // Checks that a subscribe that fails keeps no place, and gives no way around the idle limit.
    @Test func failedSubscribeKeepsNoPlace() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let clock = TestClock()
        let server = makeServer(path, clock: clock)
        defer { server.stop() }
        try server.start()

        // 33 connections each send a subscribe with a bad pattern. Each one gets the error of the pattern.
        var clients: [SocketClient] = []
        for _ in 0..<33 {
            let client = try SocketClient(path: path, timeout: 2)
            #expect(failureCode(try client.request(.subscribe(pattern: "Bad Pattern"))) == .invalidTopic)
            clients.append(client)
        }

        // A subscriber still gets a place.
        let subscriber = try SocketClient(path: path, timeout: 2)
        #expect(try subscriber.request(.subscribe(pattern: "*")) == .ok)
        #expect(server.closeExpiredConnections() == 0)

        // The idle limit closes the 33 connections and not the subscriber. Each round adds 30 s.
        var closed = 0
        _ = waitUntilBlocking {
            clock.advance(by: .seconds(30))
            closed += server.closeExpiredConnections()
            return closed >= 33
        }
        #expect(closed == 33)
        #expect(clients.count == 33)
    }

    // Checks that the timer of the server closes an idle connection, with no call from the test.
    @Test func timerClosesIdleConnection() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = SocketServer(path: path, handler: makeHandler(), idleTimeout: .milliseconds(50))
        defer { server.stop() }
        try server.start()

        // The read of the client has a limit of 2 s, far above the idle limit of 50 ms.
        let idle = try RawSocket(path: path)
        #expect(idle.readLine() == .closed)
    }

    // Checks issue 28: a subscriber that does not read delays no other subscriber, and closes at the write limit.
    @Test func stalledSubscriberClosesAtTheWriteTimeout() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let clock = TestClock()
        let server = makeServer(path, clock: clock)
        defer { server.stop() }
        try server.start()
        #expect(SocketServer.writeTimeout == .seconds(5))

        // Client A subscribes to all topics and then never reads. Client B subscribes and reads.
        let stalled = try RawSocket(path: path)
        #expect(stalled.send(WireCodec.encode(.subscribe(pattern: "*"), id: .number(1))))
        #expect(stalled.readMessage() == .reply(id: .number(1), .ok))
        let reader = try SocketClient(path: path, timeout: 2)
        #expect(try reader.request(.subscribe(pattern: "*")) == .ok)

        // Client C publishes 2 MB, far more than the socket buffers hold. Client B gets each event in order.
        let publisher = try SocketClient(path: path, timeout: 2)
        let value = JSONValue.string(String(repeating: "v", count: 100_000))
        for index in 0..<20 {
            #expect(try publisher.request(.publish(topic: "stall.t\(index)", value: value, ttl: nil)) == .ok)
            guard case .event(.set(let entry)) = try reader.readMessage() else {
                Issue.record("client B got no event \(index)")
                return
            }
            #expect(entry.topic.name == "stall.t\(index)")
        }
        #expect(waitUntilBlocking { server.stalledConnectionCount == 1 })
        #expect(server.closeExpiredConnections() == 0)

        // 1 ms before the write limit, the server closes nothing.
        clock.advance(by: .seconds(5) - .milliseconds(1))
        #expect(server.closeExpiredConnections() == 0)

        // At the limit, the server closes only client A.
        clock.advance(by: .milliseconds(1))
        #expect(server.closeExpiredConnections() == 1)
        #expect(waitUntilBlocking { server.connectionCount == 2 })
        #expect(server.stalledConnectionCount == 0)

        // Client B still gets an event.
        #expect(try publisher.request(.publish(topic: "after", value: .number(1), ttl: nil)) == .ok)
        guard case .event(.set(let entry)) = try reader.readMessage() else {
            Issue.record("client B got no event after the close of client A")
            return
        }
        #expect(entry.topic.name == "after")
    }

    // Checks that the timer of the server closes a subscriber that does not read, with no call from the test.
    @Test func timerClosesStalledSubscriber() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/ledge.sock"
        let server = SocketServer(path: path, handler: makeHandler(), writeTimeout: .milliseconds(50))
        defer { server.stop() }
        try server.start()

        // Client A subscribes to all topics and then never reads.
        let stalled = try RawSocket(path: path)
        #expect(stalled.send(WireCodec.encode(.subscribe(pattern: "*"), id: .number(1))))
        #expect(stalled.readMessage() == .reply(id: .number(1), .ok))

        // Client B publishes 2 MB. The server closes client A in less than 2 s, far below the old limit of 5 s.
        let publisher = try SocketClient(path: path, timeout: 2)
        let value = JSONValue.string(String(repeating: "v", count: 100_000))
        for index in 0..<20 {
            #expect(try publisher.request(.publish(topic: "stall.t\(index)", value: value, ttl: nil)) == .ok)
        }
        #expect(waitUntilBlocking { server.connectionCount == 1 })
        #expect(try publisher.request(.ping) == .version(1))
    }
}
