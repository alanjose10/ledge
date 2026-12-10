import EdgeCore
import Foundation

public final class ActionRunner: Sendable {
    private let workspace: any WorkspaceOpening
    private let pages: @MainActor @Sendable () -> (any PageSwitching)?

    public init(
        workspace: any WorkspaceOpening,
        pages: @escaping @MainActor @Sendable () -> (any PageSwitching)?
    ) {
        self.workspace = workspace
        self.pages = pages
    }

    public func run(_ action: Action, origin: ActionOrigin) async -> Result<Void, ActionError> {
        let kind = action.kind
        // Log the kind and the cause only. Fields can hold paths and URLs.
        switch await execute(action, origin: origin) {
        case .success:
            EdgeLog.action.info("ran action kind=\(kind, privacy: .public)")
            return .success(())
        case .failure(let failure):
            EdgeLog.action.error("action failed kind=\(kind, privacy: .public) cause=\(failure.cause, privacy: .public)")
            return .failure(failure.error)
        }
    }

    public func dispatcher(origin: ActionOrigin) -> any ActionDispatching {
        Dispatcher(runner: self, origin: origin)
    }

    private func execute(_ action: Action, origin: ActionOrigin) async -> Result<Void, RunFailure> {
        if origin == .socket {
            // §9.3: the socket may switch pages only. `media` joins when it exists.
            guard case .page = action else { return .failure(RunFailure(.forbidden(kind: action.kind))) }
        }
        switch action {
        case .unsupported(let kind):
            return .failure(RunFailure(.unsupported(kind: kind)))
        case .openApp(let bundleID, let path):
            return await attempt { try await workspace.openApp(bundleID: bundleID, path: path) }
        case .openURL(let url):
            return await attempt { try await workspace.openURL(url) }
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
            self.init(error: .failed(String(describing: thrown)), cause: Self.cause(of: thrown))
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

private struct Dispatcher: ActionDispatching {
    let runner: ActionRunner
    let origin: ActionOrigin

    func run(_ action: Action) async -> Result<Void, ActionError> {
        await runner.run(action, origin: origin)
    }
}
