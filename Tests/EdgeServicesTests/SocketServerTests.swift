import Darwin
import Foundation
import Testing
import EdgeCore
@testable import EdgeServices

private func makeServer(_ path: String) -> SocketServer {
    let pages = RecordingPages()
    let runner = ActionRunner(workspace: RecordingWorkspace(), keys: FakeKeys(), commands: FakeCommands(), pages: { pages })
    return SocketServer(path: path, handler: EdgeRequestHandler(store: StateStore(), runner: runner, reload: {}))
}

private func removeFolder(_ folder: String) {
    try? FileManager.default.removeItem(atPath: folder)
}

private func fileExists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}

private func json(_ text: String) throws -> JSONValue {
    try EdgeJSON.decoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite(.serialized) struct SocketServerTests {
    // Checks the socket file and its mode.
    @Test func startMakesSocketWithMode0600() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()

        // A line one byte above the limit gets too_large, then the server closes the connection.
        let raw = try RawSocket(path: path)
        raw.send(Data(repeating: 0x61, count: EdgeProtocol.maxLineBytes + 1))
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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
        let path = folder + "/edge.sock"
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

    // Checks stop.
    @Test func stopRemovesSocketFile() throws {
        let folder = try makeTemporaryDirectory()
        defer { removeFolder(folder) }
        let path = folder + "/edge.sock"
        let server = makeServer(path)
        defer { server.stop() }
        try server.start()
        #expect(fileExists(path))

        server.stop()
        #expect(!fileExists(path))
        #expect(throws: SocketClientError.notRunning) { _ = try SocketClient(path: path, timeout: 2) }
    }
}
