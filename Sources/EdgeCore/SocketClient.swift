import Foundation

public enum SocketClientError: Error, Sendable, Equatable {
    case notRunning
    case pathTooLong
    case timedOut
    case closed
    case system(Int32)
    case badMessage(String)
}

/// A blocking client for the edge socket. Use it from one thread at a time.
public final class SocketClient: @unchecked Sendable {
    // sockaddr_un.sun_path holds 104 bytes on macOS, and the last byte is the terminator.
    private static let maxPathBytes = 103

    private var descriptor: Int32
    private var lineBuffer = LineBuffer()
    private var queue: [Data] = []
    private var nextID = 1

    public init(path: String, timeout: TimeInterval) throws {
        let bytes = Array(path.utf8)
        guard bytes.count <= SocketClient.maxPathBytes else { throw SocketClientError.pathTooLong }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketClientError.system(errno) }
        do {
            var enabled: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                throw SocketClientError.system(errno)
            }
            try SocketClient.setTimeout(fd, option: SO_RCVTIMEO, timeout)
            try SocketClient.setTimeout(fd, option: SO_SNDTIMEO, timeout)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { buffer in
                for (index, byte) in bytes.enumerated() { buffer[index] = byte }
            }
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if result != 0 {
                let code = errno
                throw code == ENOENT || code == ECONNREFUSED ? SocketClientError.notRunning : .system(code)
            }
        } catch {
            Darwin.close(fd)
            throw error
        }
        descriptor = fd
    }

    deinit { close() }

    public func send(_ request: Request, id: JSONValue?) throws {
        let data = WireCodec.encode(request, id: id)
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0 {
                    switch errno {
                    case EINTR: continue
                    case EAGAIN: throw SocketClientError.timedOut
                    case EPIPE, ECONNRESET, EBADF: throw SocketClientError.closed
                    default: throw SocketClientError.system(errno)
                    }
                }
            }
        }
    }

    public func readMessage() throws -> ServerMessage {
        while queue.isEmpty {
            try fill()
        }
        let line = queue.removeFirst()
        do {
            return try WireCodec.decodeServerMessage(line)
        } catch {
            throw SocketClientError.badMessage("bad server message")
        }
    }

    public func request(_ request: Request) throws -> Reply {
        let id = nextID
        nextID += 1
        let wanted = JSONValue.number(Double(id))
        do {
            try send(request, id: wanted)
        } catch SocketClientError.closed {
            // The server can refuse a line before it has read all of it: it replies, then closes.
            if let answer = try? reply(to: wanted) { return answer }
            throw SocketClientError.closed
        }
        return try reply(to: wanted)
    }

    /// A failure with no id also answers: the server could not read the request, so it does not know the id.
    /// One request runs at a time, so that failure is for this request.
    private func reply(to wanted: JSONValue) throws -> Reply {
        while true {
            guard case .reply(let replyID, let reply) = try readMessage() else { continue }
            if replyID == wanted { return reply }
            if case .failure = reply, replyID == nil || replyID == .null { return reply }
        }
    }

    public func setReadTimeout(_ timeout: TimeInterval) throws {
        guard descriptor >= 0 else { throw SocketClientError.closed }
        try SocketClient.setTimeout(descriptor, option: SO_RCVTIMEO, timeout)
    }

    public func close() {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    private func fill() throws {
        guard descriptor >= 0 else { throw SocketClientError.closed }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count == 0 { throw SocketClientError.closed }
            if count < 0 {
                switch errno {
                case EINTR: continue
                case EAGAIN: throw SocketClientError.timedOut
                default: throw SocketClientError.system(errno)
                }
            }
            do {
                queue.append(contentsOf: try lineBuffer.append(Data(chunk[0..<count])))
            } catch {
                throw SocketClientError.badMessage("line too long")
            }
            return
        }
    }

    private static func setTimeout(_ fd: Int32, option: Int32, _ timeout: TimeInterval) throws {
        let seconds = max(0, timeout)
        var value = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1_000_000))
        guard setsockopt(fd, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            throw SocketClientError.system(errno)
        }
    }
}
