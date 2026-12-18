import Foundation
import LedgeCore

public enum LocalSessions {
    public static func selectPane(_ pane: String) async -> Bool {
        guard let tmux, ClaudeHookCLI.tmuxPane(environment: ["TMUX": "local", "TMUX_PANE": pane]) != nil,
            let clients = try? await output(tmux, ["list-clients", "-F", "#{client_tty}"]) else { return false }
        let names = clients.split(separator: "\n")
        guard names.count == 1, names[0].hasPrefix("/dev/tty") else { return false }
        return (try? await output(tmux, ["switch-client", "-c", String(names[0]), "-t", pane])) != nil
    }

    struct Approval: Decodable {
        let category: String
        let at: TimeInterval

        var title: String {
            switch category {
            case "shell": "Approve a command?"
            case "edit": "Approve file changes?"
            default: "Approval required"
            }
        }
    }

    static func approvals(in directory: URL) -> [Int: Approval] {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsSubdirectoryDescendants])
        var result: [Int: Approval] = [:]
        for _ in 0..<512 {
            guard let url = files?.nextObject() as? URL else { break }
            guard let pid = Int(url.lastPathComponent),
                (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            if let data = try? file.read(upToCount: 1024) {
                result[pid] = try? JSONDecoder().decode(Approval.self, from: data)
            }
        }
        return result
    }

    struct Record: Decodable {
        let pid: Int
        let sessionId: String
        let cwd: String?
        let name: String?
        let status: String?
        let statusUpdatedAt: Double?
        let entrypoint: String?
    }

    static var tmux: String? {
        ClaudeHookCLI.tmuxExecutableCandidates(path: nil).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func scan(hooks: [ClaudeSession]) async throws -> [Attention.Request] {
        let processes = try await output("/bin/ps", ["-ww", "-U", String(getuid()), "-o", "pid=,ppid=,tty=,etime=,comm="])
        var panes = "", clients = ""
        if let tmux, processes.contains("tmux") {
            panes = (try? await output(tmux, ["list-panes", "-a", "-F",
                "#{pane_tty}\t#{pane_id}\t#{session_name}\t#{pane_current_path}"])) ?? ""
            clients = (try? await output(tmux, ["list-clients", "-F", "#{client_pid}"])) ?? ""
        }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsSubdirectoryDescendants])
        var records: [Record] = []
        for _ in 0..<256 {
            guard let url = files?.nextObject() as? URL else { break }
            guard url.pathExtension == "json", let pid = Int(url.deletingPathExtension().lastPathComponent),
                (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            if let data = try? file.read(upToCount: 65536),
                let record = try? JSONDecoder().decode(Record.self, from: data), record.pid == pid {
                records.append(record)
            }
        }
        let cache = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/io.github.alanjose10.Ledge/approvals")
        return rows(processes: processes, panes: panes, clients: clients, records: records, hooks: hooks, now: Date(),
                    approvals: approvals(in: cache))
    }

    static func rows(processes: String, panes: String, clients: String, records: [Record],
                     hooks: [ClaudeSession], now: Date, approvals: [Int: Approval] = [:]) -> [Attention.Request] {
        var byTTY: [String: (pane: String, session: String, project: String)] = [:]
        for line in panes.split(separator: "\n").prefix(512) {
            let parts = line.split(separator: "\t", maxSplits: 3).map(String.init)
            guard parts.count == 4, ClaudeSession.isValidTmuxName(parts[2]),
                let pane = ClaudeHookCLI.tmuxPane(environment: ["TMUX": "local", "TMUX_PANE": parts[1]]) else { continue }
            byTTY[parts[0]] = (pane, parts[2], URL(fileURLWithPath: parts[3]).lastPathComponent)
        }
        var procs: [Int: (parent: Int, tty: String, elapsed: String, name: String)] = [:]
        for line in processes.split(separator: "\n").prefix(8192) {
            let fields = line.split(maxSplits: 4, whereSeparator: { $0.isWhitespace })
            guard fields.count == 5, let pid = Int(fields[0]), let parent = Int(fields[1]) else { continue }
            procs[pid] = (parent, String(fields[2]), String(fields[3]), String(fields[4].split(separator: "/").last ?? ""))
        }
        func terminal(_ pid: Int?) -> String? {
            var next = pid
            for _ in 0..<16 {
                guard let nextPID = next, let proc = procs[nextPID] else { break }
                switch proc.name.lowercased() {
                case "ghostty": return "com.mitchellh.ghostty"
                case "terminal": return "com.apple.Terminal"
                case "iterm2": return "com.googlecode.iterm2"
                case "wezterm-gui": return "com.github.wez.wezterm"
                default: next = proc.parent
                }
            }
            return nil
        }
        let clientIDs = clients.split(separator: "\n").compactMap { Int($0) }
        let host = clientIDs.count == 1 ? terminal(clientIDs.first) : nil
        var result: [Attention.Request] = []
        for pid in procs.keys.sorted() {
            guard let proc = procs[pid], proc.name == "claude" || proc.name == "codex" else { continue }
            let record = proc.name == "claude" ? records.first { $0.pid == pid } : nil
            let desktop = record?.entrypoint == "claude-desktop"
            guard desktop || proc.tty != "??" else { continue }
            let pane = byTTY["/dev/" + proc.tty]
            let hook = hooks.first { $0.sessionId == record?.sessionId }
            let project = record?.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? pane?.project ?? proc.tty
            let age = zip(proc.elapsed.split(whereSeparator: { $0 == "-" || $0 == ":" }).reversed(),
                          [1.0, 60, 3600, 86400]).reduce(0.0) { $0 + (Double($1.0) ?? 0) * $1.1 }
            let changed = record?.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
            let pending = hook.flatMap { $0.state == .needsYou && $0.at >= (changed ?? .distantPast) ? $0 : nil }
            let status = record?.status
            let needs = pending != nil || status == "waiting" || status == "needs_input" || status == "blocked"
            let state = status == "busy" ? "Active" : status == "idle" ? "Idle" : "Open"
            let provider = proc.name == "claude" ? "Claude" : "Codex"
            var item = Attention.Request(provider: provider, project: project,
                title: needs ? hook?.message ?? "Input required" : record?.name ?? hook?.title ?? "\(provider) · \(project)",
                kind: needs ? "needs-you" : state, since: pending?.since ?? changed ?? now.addingTimeInterval(-age))
            if proc.name == "codex", let approval = approvals[pid] {
                let elapsed = now.timeIntervalSince1970 - approval.at
                if elapsed >= 0, elapsed <= age + 1, elapsed < 3600 {
                    item = Attention.Request(provider: provider, project: project, title: approval.title,
                        kind: "needs-you", since: Date(timeIntervalSince1970: approval.at))
                }
            }
            item.source = desktop ? "Desktop" : pane.map { "tmux · " + $0.session } ?? "Terminal"
            item.pane = pane?.pane
            item.terminal = desktop ? "com.anthropic.claudefordesktop" : pane != nil ? host : terminal(pid)
            result.append(item)
        }
        return result
    }

    // Limit both the read and the wait. Never pass a session name to a shell.
    static func output(_ path: String, _ arguments: [String]) async throws -> String {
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
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                        if process.isRunning { process.terminate() }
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
