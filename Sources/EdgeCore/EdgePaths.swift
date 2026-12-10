import Foundation

/// The places of the files that the app and `edgectl` share. Nothing here makes a folder.
public enum EdgePaths {
    public static let socketEnvironmentKey = "EDGE_SOCKET"

    /// `~/Library/Application Support/EdgeDashboard`.
    public static var configDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "EdgeDashboard", directoryHint: .isDirectory)
    }

    public static var socketPath: String {
        configDirectory.appending(path: "edge.sock", directoryHint: .notDirectory).path(percentEncoded: false)
    }

    /// The value of `EDGE_SOCKET`, or else `socketPath`. An empty value counts as not set.
    public static func socketPath(environment: [String: String]) -> String {
        if let path = environment[socketEnvironmentKey], !path.isEmpty { return path }
        return socketPath
    }
}
