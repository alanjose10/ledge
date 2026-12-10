import EdgeCore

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
        let result = await execute(action, origin: origin)
        // Log the kind and the cause only. Fields can hold paths and URLs.
        switch result {
        case .success:
            EdgeLog.action.info("ran action kind=\(kind, privacy: .public)")
        case .failure(let error):
            EdgeLog.action.error("action failed kind=\(kind, privacy: .public) cause=\(error.label, privacy: .public)")
        }
        return result
    }

    public func dispatcher(origin: ActionOrigin) -> any ActionDispatching {
        Dispatcher(runner: self, origin: origin)
    }

    private func execute(_ action: Action, origin: ActionOrigin) async -> Result<Void, ActionError> {
        if origin == .socket {
            // §9.3: the socket may switch pages only. `media` joins when it exists.
            guard case .page = action else { return .failure(.forbidden(kind: action.kind)) }
        }
        switch action {
        case .unsupported(let kind):
            return .failure(.unsupported(kind: kind))
        case .openApp(let bundleID, let path):
            return await attempt { try await workspace.openApp(bundleID: bundleID, path: path) }
        case .openURL(let url):
            return await attempt { try await workspace.openURL(url) }
        case .page(let target):
            return await MainActor.run {
                guard let switcher = pages() else { return .failure(.failed("no page switcher")) }
                do {
                    try switcher.switchPage(target)
                    return .success(())
                } catch let error as ActionError {
                    return .failure(error)
                } catch {
                    return .failure(.failed(String(describing: error)))
                }
            }
        }
    }

    private func attempt(_ body: () async throws -> Void) async -> Result<Void, ActionError> {
        do {
            try await body()
            return .success(())
        } catch let error as ActionError {
            return .failure(error)
        } catch {
            return .failure(.failed(String(describing: error)))
        }
    }
}

private extension ActionError {
    // A fixed label: the associated text can hold a path or a URL.
    var label: String {
        switch self {
        case .forbidden: "forbidden"
        case .unsupported: "unsupported"
        case .failed: "failed"
        }
    }
}

private struct Dispatcher: ActionDispatching {
    let runner: ActionRunner
    let origin: ActionOrigin

    func run(_ action: Action) async -> Result<Void, ActionError> {
        await runner.run(action, origin: origin)
    }
}
