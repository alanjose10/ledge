import Darwin
import Foundation
import Testing
@testable import EdgeServices

private let commands = SystemCommands()

/// Runs the command and returns the fixed cause of the thrown error, or nil if it did not throw.
private func thrownCause(_ executable: String, _ arguments: [String] = [], cwd: String? = nil, timeout: Duration = .seconds(10)) async -> String? {
    do {
        _ = try await commands.run(executable: executable, arguments: arguments, cwd: cwd, timeout: timeout)
        return nil
    } catch let error as any FixedCauseError {
        return error.cause
    } catch {
        return "not fixed: \(type(of: error))"
    }
}

/// True if a process with the pattern in its command line still runs.
private func processRuns(matching pattern: String) async throws -> Bool {
    let result = try await commands.run(executable: "/usr/bin/pgrep", arguments: ["-f", pattern], cwd: nil, timeout: .seconds(10))
    return result.exitCode == 0
}

@Suite struct SystemCommandsTests {
    // Checks the exit code of a real, harmless process.
    @Test func exitCodes() async throws {
        #expect(try await commands.run(executable: "/usr/bin/true", arguments: [], cwd: nil, timeout: .seconds(10)).exitCode == 0)
        #expect(try await commands.run(executable: "/bin/sh", arguments: ["-c", "exit 3"], cwd: nil, timeout: .seconds(10)).exitCode == 3)
    }

    // Checks the working folder.
    @Test func usesCwd() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cwd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let realPath = try #require(realpath(folder.path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        })
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "test \"$PWD\" = \"$1\"", "sh", realPath], cwd: folder.path, timeout: .seconds(10))
        #expect(result.exitCode == 0)
    }

    // Checks a process that never ends (Review Focus 6).
    @Test func timeoutStopsProcess() async throws {
        let start = ContinuousClock.now
        let cause = await thrownCause("/bin/sleep", ["30.4173"], timeout: .milliseconds(200))
        #expect(cause == "timed out")
        #expect(start.duration(to: .now) < .seconds(4))
        #expect(try await processRuns(matching: "sleep 30.4173") == false)
    }

    // Checks a process that ignores SIGTERM: the SIGKILL after the grace time stops it.
    @Test func ignoredTermGetsKill() async throws {
        let start = ContinuousClock.now
        let cause = await thrownCause("/bin/sh", ["-c", "trap \"\" TERM; exec /bin/sleep 8.6827"], timeout: .milliseconds(200))
        #expect(cause == "timed out")
        #expect(start.duration(to: .now) < .seconds(5))
        #expect(try await processRuns(matching: "sleep 8.6827") == false)
    }

    // Checks that a cancelled caller stops the process.
    @Test func cancelStopsProcess() async throws {
        let start = ContinuousClock.now
        let task = Task { await thrownCause("/bin/sleep", ["30.5291"]) }
        let started = try await waitUntil { try await processRuns(matching: "sleep 30.5291") }
        try #require(started, "The process did not start in 2 s.")
        task.cancel()
        #expect(await task.value == "cancelled")
        #expect(start.duration(to: .now) < .seconds(4))
        #expect(try await processRuns(matching: "sleep 30.5291") == false)
    }

    // Checks a missing executable.
    @Test func missingExecutableThrows() async {
        #expect(await thrownCause("/nonexistent/tool") == "cannot start")
    }

    // Checks a working folder that does not exist.
    @Test func missingCwdThrows() async {
        #expect(await thrownCause("/usr/bin/true", cwd: "/nonexistent/folder") == "cannot start")
    }

    // Checks that much output does not block.
    @Test func largeOutputDoesNotDeadlock() async throws {
        let start = ContinuousClock.now
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "head -c 2000000 /dev/zero"], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == 0)
        #expect(start.duration(to: .now) < .seconds(5))
    }
}
