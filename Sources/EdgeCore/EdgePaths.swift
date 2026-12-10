import Darwin
import Foundation

/// The places of the files that the app and `edgectl` share. Nothing here makes a folder.
public enum EdgePaths {
    public static let socketEnvironmentKey = "EDGE_SOCKET"
    /// An absolute path. When set, the app and `edgectl` use this folder in place of `configDirectory`.
    public static let homeEnvironmentKey = "EDGE_DASHBOARD_HOME"
    public static let socketFileName = "edge.sock"
    /// `sockaddr_un.sun_path` holds 104 bytes on macOS, and the last byte is the terminator.
    public static let maxSocketPathBytes = 103

    public enum HomeError: Error, Sendable, Equatable {
        case empty, notAbsolute, sameAsDefault

        /// Fixed text: the value can be a typo of a private path.
        public var message: String {
            switch self {
            case .empty: "EDGE_DASHBOARD_HOME is set but empty"
            case .notAbsolute: "EDGE_DASHBOARD_HOME is not an absolute path"
            case .sameAsDefault: "EDGE_DASHBOARD_HOME names the default config folder"
            }
        }
    }

    /// The config folder, and whether it came from `EDGE_DASHBOARD_HOME`.
    public struct Home: Sendable, Equatable {
        public var directory: URL
        public var isPrivate: Bool

        public init(directory: URL, isPrivate: Bool) {
            self.directory = directory
            self.isPrivate = isPrivate
        }
    }

    /// `~/Library/Application Support/EdgeDashboard`.
    public static var configDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "EdgeDashboard", directoryHint: .isDirectory)
    }

    /// The folder for all files: `defaultDirectory`, or the value of `EDGE_DASHBOARD_HOME`.
    /// A value that is set but not usable is an error, never the default: a typo must not reach the owner's files.
    public static func home(environment: [String: String], defaultDirectory: URL) -> Result<Home, HomeError> {
        guard let value = environment[homeEnvironmentKey] else {
            return .success(Home(directory: defaultDirectory, isPrivate: false))
        }
        guard !value.isEmpty else { return .failure(.empty) }
        guard value.hasPrefix("/") else { return .failure(.notAbsolute) }
        let directory = URL(filePath: value, directoryHint: .isDirectory).standardized
        guard directory.path(percentEncoded: false) != defaultDirectory.standardized.path(percentEncoded: false) else {
            return .failure(.sameAsDefault)
        }
        return .success(Home(directory: directory, isPrivate: true))
    }

    /// `edge.sock` in `home`. If that path is too long for a socket address, a short name in `shortFolder` that
    /// depends only on `home`, so the app and `edgectl` find the same path.
    public static func socketPath(home: URL, shortFolder: String?) -> String {
        let inHome = home.appending(path: socketFileName, directoryHint: .notDirectory).path(percentEncoded: false)
        guard inHome.utf8.count > maxSocketPathBytes, let shortFolder, !shortFolder.isEmpty else { return inHome }
        let folder = shortFolder.hasSuffix("/") ? String(shortFolder.dropLast()) : shortFolder
        return "\(folder)/edge-\(fnv1a(inHome)).sock"
    }

    /// The value of `EDGE_SOCKET`, or else `socketPath(home:shortFolder:)`. An empty `EDGE_SOCKET` counts as not set.
    public static func socketPath(environment: [String: String], home: URL, shortFolder: String?) -> String {
        if let path = environment[socketEnvironmentKey], !path.isEmpty { return path }
        return socketPath(home: home, shortFolder: shortFolder)
    }

    /// The socket path for `edgectl`, from the environment of the process.
    public static func clientSocketPath(environment: [String: String]) -> Result<String, HomeError> {
        home(environment: environment, defaultDirectory: configDirectory).map {
            socketPath(environment: environment, home: $0.directory, shortFolder: userTemporaryFolder)
        }
    }

    /// The temporary folder of this user, mode 0700, under `/var/folders`. It does not depend on `TMPDIR`.
    /// Not `/tmp`: another user can make a file there with the name that the app wants.
    public static var userTemporaryFolder: String? {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, size) == size else { return nil }
        let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return path.isEmpty ? nil : path
    }

    /// 64-bit FNV-1a as 16 hex digits. Stable between processes, unlike `Hasher`.
    static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }
}
