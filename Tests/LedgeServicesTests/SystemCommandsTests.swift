import Darwin
import Foundation
import Testing
@testable import LedgeServices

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

/// A sleep duration that no other test run uses, so `pgrep` cannot match the process of a parallel run.
private func uniqueDuration(_ whole: Int) -> String { "\(whole).\(Int.random(in: 100_000...999_999))" }

/// True if a process with the pattern in its command line still runs.
private func processRuns(matching pattern: String) async throws -> Bool {
    let result = try await commands.run(executable: "/usr/bin/pgrep", arguments: ["-f", pattern], cwd: nil, timeout: .seconds(10))
    return result.exitCode == 0
}

/// A new path for a file that a command of a test writes.
private func temporaryFile() -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("command-\(UUID().uuidString)").path
}

/// The numbers that a command wrote to the file, or nil until the line is complete.
/// Each number is a pid or a process group, so a value that `kill` reads as a group or as all processes is not valid.
private func writtenNumbers(_ path: String) -> [pid_t]? {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8), text.hasSuffix("\n") else { return nil }
    let numbers = text.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
    return numbers.isEmpty || numbers.contains { $0 <= 1 } ? nil : numbers
}

/// True if no process has the pid. A zombie keeps its pid, so this is false for a zombie.
private func isGone(_ pid: pid_t) -> Bool { kill(pid, 0) == -1 && errno == ESRCH }

/// A shell command that starts a child process, writes the pid of the child to the file `$1` and waits.
private let startChildAndWait = "/bin/sleep 20 & echo $! > \"$1\"; wait"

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

    // Checks that the command gets the environment of the caller.
    @Test func passesEnvironment() async throws {
        let home = try #require(ProcessInfo.processInfo.environment["HOME"])
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "test \"$HOME\" = \"$1\"", "sh", home], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == 0)
    }

    // Checks a process that never ends (Review Focus 6).
    @Test func timeoutStopsProcess() async throws {
        let start = ContinuousClock.now
        let duration = uniqueDuration(30)
        let cause = await thrownCause("/bin/sleep", [duration], timeout: .milliseconds(200))
        #expect(cause == "timed out")
        #expect(start.duration(to: .now) < .seconds(4))
        #expect(try await processRuns(matching: "sleep \(duration)") == false)
    }

    // Checks a process that ignores SIGTERM: the SIGKILL after the grace time stops it.
    @Test func ignoredTermGetsKill() async throws {
        let start = ContinuousClock.now
        let duration = uniqueDuration(8)
        let cause = await thrownCause("/bin/sh", ["-c", "trap \"\" TERM; exec /bin/sleep \(duration)"], timeout: .milliseconds(200))
        #expect(cause == "timed out")
        #expect(start.duration(to: .now) < .seconds(5))
        #expect(try await processRuns(matching: "sleep \(duration)") == false)
    }

    // Checks that a cancelled caller stops the process.
    @Test func cancelStopsProcess() async throws {
        let start = ContinuousClock.now
        let duration = uniqueDuration(30)
        let task = Task { await thrownCause("/bin/sleep", [duration]) }
        let started = try await waitUntil { try await processRuns(matching: "sleep \(duration)") }
        try #require(started, "The process did not start in 2 s.")
        task.cancel()
        #expect(await task.value == "cancelled")
        #expect(start.duration(to: .now) < .seconds(4))
        #expect(try await processRuns(matching: "sleep \(duration)") == false)
    }

    // Checks that a timeout also stops a child process of the command (issue 21).
    @Test func timeoutStopsChildProcess() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let cause = await thrownCause("/bin/sh", ["-c", startChildAndWait, "sh", file], timeout: .seconds(1))
        #expect(cause == "timed out")
        let child = try #require(writtenNumbers(file)?.first, "The command did not write the pid of its child.")
        #expect(await waitUntil { isGone(child) }, "The child process still runs.")
    }

    // Checks that a cancelled caller also stops a child process of the command (issue 21).
    @Test func cancelStopsChildProcess() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let task = Task { await thrownCause("/bin/sh", ["-c", startChildAndWait, "sh", file]) }
        let started = await waitUntil(timeout: .seconds(5)) { writtenNumbers(file) != nil }
        task.cancel()
        #expect(await task.value == "cancelled")
        try #require(started, "The command did not write the pid of its child in 5 s.")
        let child = try #require(writtenNumbers(file)?.first)
        #expect(await waitUntil { isGone(child) }, "The child process still runs.")
    }

    // Checks a child process that ignores SIGTERM while the command itself obeys it: the SIGKILL to the group stops the child.
    @Test func ignoredTermInChildGetsKill() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        // The child writes its pid after it set the trap, so the SIGTERM cannot come too early.
        let script = "(trap \"\" TERM; exec /bin/sh -c 'echo $$ > \"$1\"; exec /bin/sleep 20' sh \"$1\") & wait"
        let task = Task { await thrownCause("/bin/sh", ["-c", script, "sh", file]) }
        let started = await waitUntil(timeout: .seconds(5)) { writtenNumbers(file) != nil }
        task.cancel()
        #expect(await task.value == "cancelled")
        try #require(started, "The child process did not write its pid in 5 s.")
        let child = try #require(writtenNumbers(file)?.first)
        #expect(await waitUntil(timeout: .seconds(6)) { isGone(child) }, "The child process still runs.")
    }

    // Checks a command and its child process that both ignore SIGTERM: the SIGKILL after the grace time stops both.
    @Test func ignoredTermInCommandAndChildGetsKill() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let cause = await thrownCause("/bin/sh", ["-c", "trap \"\" TERM; " + startChildAndWait, "sh", file], timeout: .seconds(1))
        #expect(cause == "timed out")
        let child = try #require(writtenNumbers(file)?.first, "The command did not write the pid of its child.")
        #expect(await waitUntil { isGone(child) }, "The child process still runs.")
    }

    // Checks that the command leads its own process group, so a signal to that group cannot reach the caller.
    @Test func commandLeadsItsOwnProcessGroup() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "echo \"$$ $(/bin/ps -o pgid= -p $$)\" > \"$1\"", "sh", file], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == 0)
        let numbers = try #require(writtenNumbers(file))
        try #require(numbers.count == 2)
        #expect(numbers[1] == numbers[0])
        #expect(numbers[1] != getpgrp())
    }

    // Checks that a command that ends by itself leaves no zombie.
    @Test func normalEndLeavesNoZombie() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "echo $$ > \"$1\"; exit 3", "sh", file], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == 3)
        let pid = try #require(writtenNumbers(file)?.first)
        #expect(isGone(pid))
    }

    // Checks the result of a command that a signal ends: the exit code is the signal number.
    @Test func signalEndGivesSignalNumber() async throws {
        let result = try await commands.run(executable: "/bin/sh", arguments: ["-c", "kill -TERM $$"], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == SIGTERM)
    }

    // Checks that a signal that the caller ignores has its default action in the command. The app ignores SIGTERM.
    @Test func ignoredSignalOfCallerStopsCommand() async throws {
        let before = signal(SIGUSR2, SIG_IGN)
        defer { signal(SIGUSR2, before) }
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "kill -USR2 $$; exit 0"], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == SIGUSR2)
    }

    // Checks that a command that ends by itself leaves its background child alone.
    @Test func normalEndKeepsBackgroundChild() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let result = try await commands.run(
            executable: "/bin/sh", arguments: ["-c", "/bin/sleep 5 & echo $! > \"$1\"", "sh", file], cwd: nil, timeout: .seconds(10))
        #expect(result.exitCode == 0)
        let child = try #require(writtenNumbers(file)?.first)
        #expect(!(await waitUntil(timeout: .milliseconds(300)) { isGone(child) }), "The background child stopped.")
    }

    // Checks a missing executable.
    @Test func missingExecutableThrows() async {
        #expect(await thrownCause("/nonexistent/tool") == "cannot start")
    }

    // Checks a file with the execute permission that is not a program.
    @Test func badProgramFileThrows() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(atPath: file) }
        try Data([0, 1, 2, 3]).write(to: URL(fileURLWithPath: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
        #expect(await thrownCause(file) == "cannot start")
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
