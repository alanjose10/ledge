import LedgeCore
import Foundation

public final class ActionRunner: Sendable {
    private let workspace: any WorkspaceOpening
    private let keys: any KeystrokePosting
    private let commands: any CommandRunning
    private let media: any MediaControlling
    private let pages: @MainActor @Sendable () -> (any PageSwitching)?
    private let timers: (any TimerControlling)?
    private let levels: [LevelControl: any LevelControlling]

    public init(
        workspace: any WorkspaceOpening,
        keys: any KeystrokePosting,
        commands: any CommandRunning,
        media: any MediaControlling,
        pages: @escaping @MainActor @Sendable () -> (any PageSwitching)?,
        timers: (any TimerControlling)? = nil,
        levels: [LevelControl: any LevelControlling] = [:]
    ) {
        self.workspace = workspace
        self.keys = keys
        self.commands = commands
        self.media = media
        self.pages = pages
        self.timers = timers
        self.levels = levels
    }

    public func run(_ action: Action, origin: ActionOrigin) async -> Result<Void, ActionError> {
        let kind = Self.logKind(of: action)
        let quiet = Self.logsAtDebug(action)
        // Log the kind and the cause only. Fields can hold paths and URLs.
        switch await execute(action, origin: origin) {
        case .success:
            if quiet {
                LedgeLog.action.debug("ran action kind=\(kind, privacy: .public)")
            } else {
                LedgeLog.action.info("ran action kind=\(kind, privacy: .public)")
            }
            return .success(())
        case .failure(let failure):
            if quiet {
                LedgeLog.action.debug("action failed kind=\(kind, privacy: .public) cause=\(failure.cause, privacy: .public)")
            } else {
                LedgeLog.action.error("action failed kind=\(kind, privacy: .public) cause=\(failure.cause, privacy: .public)")
            }
            return .failure(failure.error)
        }
    }

    /// A slider sends a non-final set at each frame, up to 60 a second. Its final set logs at info, or once at error.
    static func logsAtDebug(_ action: Action) -> Bool {
        if case .level(_, .set(_, final: false)) = action { return true }
        return false
    }

    /// The text of an unknown kind comes from the layout or a socket client, so the log gets a fixed word for it.
    static func logKind(of action: Action) -> String {
        if case .unsupported = action { return "unsupported" }
        return action.kind
    }

    public func dispatcher(origin: ActionOrigin) -> any ActionDispatching {
        Dispatcher(runner: self, origin: origin)
    }

    private func execute(_ action: Action, origin: ActionOrigin) async -> Result<Void, RunFailure> {
        if origin == .socket {
            // §9.3: the socket may switch pages and control media only. This also bars `multi`, even with
            // page and media actions only.
            switch action {
            case .page, .media: break
            default: return .failure(RunFailure(.forbidden(kind: action.kind)))
            }
        }
        switch action {
        case .unsupported(let kind):
            return .failure(RunFailure(.unsupported(kind: kind)))
        case .openApp(let bundleID, let path):
            return await attempt { try await workspace.openApp(bundleID: bundleID, path: path) }
        case .openURL(let url):
            return await attempt { try await workspace.openURL(url) }
        case .keystroke(let chord):
            return await attempt { try await keys.post(chord) }
        case .shortcut(let name):
            return await runCommand("/usr/bin/shortcuts", ["run", name], cwd: nil)
        case .shell(let command, let cwd):
            let directory = cwd.flatMap { $0.isEmpty ? nil : NSString(string: $0).expandingTildeInPath }
            return await runCommand("/bin/zsh", ["-lc", command], cwd: directory)
        case .media(let command):
            return await attempt { try await media.send(command) }
        case .multi(let actions, let delayMs):
            for (index, step) in actions.enumerated() {
                if index > 0, delayMs > 0 {
                    do {
                        try await Task.sleep(for: .milliseconds(delayMs))
                    } catch {
                        return .failure(RunFailure(.failed("cancelled")))
                    }
                }
                if case .failure(let failure) = await execute(step, origin: origin) { return .failure(failure) }
            }
            return .success(())
        case .timer(let id, let op):
            guard let timers else { return .failure(RunFailure(.failed("no timer"))) }
            return await attempt { try await timers.perform(op, id: id) }
        case .level(let control, let op):
            guard let service = levels[control] else { return .failure(RunFailure(thrown: LevelNotAvailable())) }
            return await attempt { try await service.perform(op) }
        case .page(let target):
            return await MainActor.run {
                guard let switcher = pages() else { return .failure(RunFailure(.failed("no page switcher"))) }
                do {
                    try switcher.switchPage(target)
                    return .success(())
                } catch {
                    return .failure(RunFailure(thrown: error))
                }
            }
        }
    }

    private func runCommand(_ executable: String, _ arguments: [String], cwd: String?) async -> Result<Void, RunFailure> {
        do {
            let result = try await commands.run(executable: executable, arguments: arguments, cwd: cwd, timeout: .seconds(30))
            guard result.exitCode == 0 else { throw CommandExitFailure(code: result.exitCode) }
            return .success(())
        } catch {
            return .failure(RunFailure(thrown: error))
        }
    }

    private func attempt(_ body: () async throws -> Void) async -> Result<Void, RunFailure> {
        do {
            try await body()
            return .success(())
        } catch {
            return .failure(RunFailure(thrown: error))
        }
    }
}

/// The result error, and a cause for the log that holds no field value.
struct RunFailure: Error {
    let error: ActionError
    let cause: String

    private init(error: ActionError, cause: String) {
        self.error = error
        self.cause = cause
    }

    init(_ error: ActionError) {
        // A fixed label: the associated text can hold a path or a URL.
        let label = switch error {
        case .forbidden: "forbidden"
        case .unsupported: "unsupported"
        case .failed: "failed"
        }
        self.init(error: error, cause: label)
    }

    init(thrown: any Error) {
        switch thrown {
        case let error as ActionError:
            self.init(error)
        case let error as any FixedCauseError:
            self.init(error: .failed(error.cause), cause: error.cause)
        default:
            // Fixed text: the description of the error can hold a path or a command, and it goes to the client.
            self.init(error: .failed("failed"), cause: Self.cause(of: thrown))
        }
    }

    // The user info and the description of an NSError can hold a path, so log the domain and code only.
    // Every Swift error bridges to NSError, so check the dynamic type to find a real NSError.
    static func cause(of error: any Error) -> String {
        if type(of: error) is NSError.Type {
            let error = error as NSError
            return "\(error.domain) \(error.code)"
        }
        return String(describing: type(of: error))
    }
}

/// A layout `level` action fails with this cause when its control has no service, as in private mode.
struct LevelNotAvailable: FixedCauseError {
    var cause: String { "not available" }
}

private struct Dispatcher: ActionDispatching {
    let runner: ActionRunner
    let origin: ActionOrigin

    func run(_ action: Action) async -> Result<Void, ActionError> {
        await runner.run(action, origin: origin)
    }
}
