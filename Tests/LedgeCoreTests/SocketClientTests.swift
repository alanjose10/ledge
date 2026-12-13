import Darwin
import Foundation
import Testing
@testable import LedgeCore

/// A one-connection POSIX server on a short temporary path. The handler runs on a thread.
private final class TestServer: @unchecked Sendable {
    let directory: String
    let path: String
    private let listener: Int32
    private let finished = DispatchSemaphore(value: 0)

    init(handler: @escaping @Sendable (Int32) -> Void) throws {
        directory = try makeTemporaryDirectory()
        path = directory + "/s"
        listener = try TestServer.listen(path: path)
        // A client that never connects must not block the thread forever.
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(listener, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let listener = self.listener
        let finished = self.finished
        let thread = Thread {
            let connection = accept(listener, nil, nil)
            if connection >= 0 {
                handler(connection)
                close(connection)
            }
            finished.signal()
        }
        thread.start()
    }

    static func listen(path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw SocketClientError.system(errno) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in path.utf8.enumerated() { buffer[index] = byte }
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(descriptor, 1) == 0 else {
            let code = errno
            close(descriptor)
            throw SocketClientError.system(code)
        }
        return descriptor
    }

    /// Waits for the thread, then removes the folder. Returns false if the thread did not end in time.
    func finish() -> Bool {
        let ended = finished.wait(timeout: .now() + 5) == .success
        close(listener)
        unlink(path)
        rmdir(directory)
        return ended
    }
}

private func readLine(_ descriptor: Int32) -> Data? {
    var line = Data()
    var byte: UInt8 = 0
    while true {
        let count = read(descriptor, &byte, 1)
        if count <= 0 { return nil }
        if byte == 0x0A { return line }
        line.append(byte)
    }
}

private func writeAll(_ descriptor: Int32, _ data: Data) {
    var offset = 0
    data.withUnsafeBytes { buffer in
        while offset < buffer.count {
            let count = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
            if count <= 0 { return }
            offset += count
        }
    }
}

private func waitForClose(_ descriptor: Int32) {
    var byte: UInt8 = 0
    while read(descriptor, &byte, 1) > 0 {}
}

private func makeTemporaryDirectory() throws -> String {
    var template = Array("/tmp/ledge-XXXXXX".utf8CString)
    guard mkdtemp(&template) != nil else { throw SocketClientError.system(errno) }
    return String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

@Suite(.serialized) struct SocketClientTests {
    // Checks the error for an absent socket file.
    @Test func absentSocketIsNotRunning() throws {
        let directory = try makeTemporaryDirectory()
        defer { rmdir(directory) }
        #expect(throws: SocketClientError.notRunning) {
            _ = try SocketClient(path: directory + "/none", timeout: 1)
        }
    }

    // Checks the error for a file that nothing listens on.
    @Test func staleSocketIsNotRunning() throws {
        let directory = try makeTemporaryDirectory()
        let path = directory + "/s"
        defer {
            unlink(path)
            rmdir(directory)
        }
        close(try TestServer.listen(path: path))
        #expect(throws: SocketClientError.notRunning) {
            _ = try SocketClient(path: path, timeout: 1)
        }
    }

    // Checks the path limit.
    @Test func longPathIsRejected() {
        let path = "/tmp/" + String(repeating: "a", count: 115)
        #expect(path.utf8.count == 120)
        #expect(throws: SocketClientError.pathTooLong) {
            _ = try SocketClient(path: path, timeout: 1)
        }
    }

    // Checks one request and its reply.
    @Test func requestGetsReply() throws {
        let received = Received()
        let server = try TestServer { descriptor in
            guard let line = readLine(descriptor) else { return }
            if case .success(let envelope) = WireCodec.decodeRequest(line) {
                received.set(envelope.request == .ping)
                writeAll(descriptor, WireCodec.encode(.version(1), id: envelope.id))
            }
            waitForClose(descriptor)
        }
        let client = try SocketClient(path: server.path, timeout: 2)
        let reply = try client.request(.ping)
        client.close()
        #expect(server.finish())
        #expect(reply == .version(1))
        #expect(received.value)
    }

    // Checks that request skips events and replies with another id.
    @Test func requestSkipsEvents() throws {
        let server = try TestServer { descriptor in
            guard let line = readLine(descriptor), case .success(let envelope) = WireCodec.decodeRequest(line) else { return }
            let entry = StateEntry(topic: Topic("a.b")!, value: .number(1), updatedAt: Date(timeIntervalSince1970: 5), expiresAt: nil)
            writeAll(descriptor, WireCodec.encode(.set(entry)))
            writeAll(descriptor, WireCodec.encode(.ok, id: .number(99)))
            writeAll(descriptor, WireCodec.encode(.version(1), id: envelope.id))
            waitForClose(descriptor)
        }
        let client = try SocketClient(path: server.path, timeout: 2)
        let reply = try client.request(.ping)
        client.close()
        #expect(server.finish())
        #expect(reply == .version(1))
    }

    // Checks that a failure with no id answers the request: the server could not read the request, so it has no id.
    @Test func failureWithNoIDIsTheAnswer() throws {
        let server = try TestServer { descriptor in
            // The first answer has a null id, after a success with no id that is not an answer.
            guard readLine(descriptor) != nil else { return }
            writeAll(descriptor, WireCodec.encode(.ok, id: nil))
            writeAll(descriptor, Data(#"{"error":{"code":"too_large","message":"line too long"},"id":null,"ok":false}"#.utf8 + [0x0A]))
            // The second answer has no id field.
            guard readLine(descriptor) != nil else { return }
            writeAll(descriptor, WireCodec.encode(.failure(ProtocolError(code: .badRequest, message: "too deep")), id: nil))
            waitForClose(descriptor)
        }
        let client = try SocketClient(path: server.path, timeout: 2)
        let first = try client.request(.ping)
        let second = try client.request(.ping)
        client.close()
        #expect(server.finish())
        #expect(first == .failure(ProtocolError(code: .tooLarge, message: "line too long")))
        #expect(second == .failure(ProtocolError(code: .badRequest, message: "too deep")))
    }

    // Checks the read timeout.
    @Test func readTimesOut() throws {
        let server = try TestServer { waitForClose($0) }
        let client = try SocketClient(path: server.path, timeout: 0.2)
        let start = Date()
        #expect(throws: SocketClientError.timedOut) { _ = try client.readMessage() }
        #expect(Date().timeIntervalSince(start) < 1)
        client.close()
        #expect(server.finish())
    }

    // Checks the error when the server closes.
    @Test func serverCloseIsReported() throws {
        let server = try TestServer { _ in }
        let client = try SocketClient(path: server.path, timeout: 2)
        #expect(throws: SocketClientError.closed) { _ = try client.readMessage() }
        client.close()
        #expect(server.finish())
    }

    // Checks a changed read timeout.
    @Test func readTimeoutCanChange() throws {
        let server = try TestServer { descriptor in
            guard let line = readLine(descriptor), case .success(let envelope) = WireCodec.decodeRequest(line) else { return }
            // The reply comes after the 0.2 s initial timeout. This shows that setReadTimeout(0) removes the limit.
            Thread.sleep(forTimeInterval: 0.6)
            writeAll(descriptor, WireCodec.encode(.version(1), id: envelope.id))
            waitForClose(descriptor)
        }
        let client = try SocketClient(path: server.path, timeout: 0.2)
        try client.setReadTimeout(0)
        try client.send(.ping, id: .number(1))
        let message = try client.readMessage()
        client.close()
        #expect(server.finish())
        #expect(message == .reply(id: .number(1), .version(1)))
    }
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set(_ newValue: Bool) { lock.withLock { flag = newValue } }
}
