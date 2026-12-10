import AppKit
import EdgeCore

public protocol WorkspaceOpening: Sendable {
    func openApp(bundleID: String?, path: String?) async throws
    func openURL(_ url: URL) async throws
}

public struct SystemWorkspace: WorkspaceOpening {
    public init() {}

    public func openApp(bundleID: String?, path: String?) async throws {
        let appURL: URL?
        if let bundleID {
            appURL = await MainActor.run { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
        } else if let path {
            appURL = URL(fileURLWithPath: path)
        } else {
            appURL = nil
        }
        guard let appURL else { throw AppNotFound() }
        _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    public func openURL(_ url: URL) async throws {
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        guard opened else { throw ActionError.failed("no app opened the URL") }
    }
}

/// An executor error with a fixed cause. The runner logs the cause, so it never holds a field value.
protocol FixedCauseError: Error {
    var cause: String { get }
}

struct AppNotFound: FixedCauseError {
    var cause: String { "app not found" }
}

struct NotImplemented: FixedCauseError {
    var cause: String { "not implemented" }
}
