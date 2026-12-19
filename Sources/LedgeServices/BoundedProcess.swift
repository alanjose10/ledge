import Foundation

enum BoundedProcess {
    // Limit both the read and the wait.
    static func output(_ path: String, _ arguments: [String], timeout: Int = 2) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.standardOutput = pipe
                let done = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in done.signal() }
                do {
                    try process.run()
                    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeout)) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                    var data = Data()
                    while data.count < 524289 {
                        let chunk = pipe.fileHandleForReading.readData(ofLength: 524289 - data.count)
                        if chunk.isEmpty { break }
                        data.append(chunk)
                    }
                    guard data.count <= 524288, done.wait(timeout: .now() + 2) == .success,
                        process.terminationStatus == 0 else { throw CannotStart() }
                    continuation.resume(returning: String(decoding: data, as: UTF8.self))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}
