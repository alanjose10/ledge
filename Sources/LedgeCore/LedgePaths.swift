import Darwin
import Foundation

/// The places of the files that the app and `ledgectl` share. Nothing here makes a folder.
public enum LedgePaths {
    public static let socketEnvironmentKey = "LEDGE_SOCKET"
    /// An absolute path. When set, the app and `ledgectl` use this folder in place of `configDirectory`.
    public static let homeEnvironmentKey = "LEDGE_HOME"
    public static let socketFileName = "ledge.sock"
    /// `sockaddr_un.sun_path` holds 104 bytes on macOS, and the last byte is the terminator.
    public static let maxSocketPathBytes = 103

    public enum HomeError: Error, Sendable, Equatable {
        case empty, notAbsolute, sameAsDefault

        /// Fixed text: the value can be a typo of a private path.
        public var message: String {
            switch self {
            case .empty: "LEDGE_HOME is set but empty"
            case .notAbsolute: "LEDGE_HOME is not an absolute path"
            case .sameAsDefault: "LEDGE_HOME names the default config folder"
            }
        }
    }

    /// The device and inode of a file. Two paths with the same identity name one file.
    public struct FileIdentity: Sendable, Equatable {
        public var device: Int64
        public var inode: UInt64

        public init(device: Int64, inode: UInt64) {
            self.device = device
            self.inode = inode
        }
    }

    /// The file-system lookups of the home checks. Tests give a fake.
    public struct FileLookup: Sendable {
        /// The path with all symlinks resolved, or nil if the path does not exist.
        public var realPath: @Sendable (String) -> String?
        /// The identity of the path after symlinks, or nil if the path does not exist.
        public var identity: @Sendable (String) -> FileIdentity?

        public init(realPath: @escaping @Sendable (String) -> String?, identity: @escaping @Sendable (String) -> FileIdentity?) {
            self.realPath = realPath
            self.identity = identity
        }

        public static let system = FileLookup(
            realPath: { path in
                guard let resolved = realpath(path, nil) else { return nil }
                defer { free(resolved) }
                return String(cString: resolved)
            },
            identity: { path in
                var info = stat()
                guard stat(path, &info) == 0 else { return nil }
                return FileIdentity(device: Int64(info.st_dev), inode: info.st_ino)
            })
    }

    /// The config folder, and whether it came from `LEDGE_HOME`.
    public struct Home: Sendable, Equatable {
        public var directory: URL
        public var isPrivate: Bool

        public init(directory: URL, isPrivate: Bool) {
            self.directory = directory
            self.isPrivate = isPrivate
        }
    }

    /// `~/.config/ledge`. `XDG_CONFIG_HOME` has no effect: only `LEDGE_HOME` changes the folder, and it starts private mode.
    public static var configDirectory: URL {
        URL.homeDirectory.appending(path: ".config/ledge", directoryHint: .isDirectory)
    }

    /// The folder for all files: `defaultDirectory`, or the value of `LEDGE_HOME`.
    /// A value that is set but not usable is an error, never the default: a typo must not reach the owner's files.
    public static func home(
        environment: [String: String], defaultDirectory: URL, lookup: FileLookup = .system
    ) -> Result<Home, HomeError> {
        guard let value = environment[homeEnvironmentKey] else {
            return .success(Home(directory: defaultDirectory, isPrivate: false))
        }
        guard !value.isEmpty else { return .failure(.empty) }
        guard value.hasPrefix("/") else { return .failure(.notAbsolute) }
        guard !namesSameFolder(value, defaultDirectory.path(percentEncoded: false), lookup: lookup) else {
            return .failure(.sameAsDefault)
        }
        return .success(Home(directory: URL(filePath: lexicalPath(value), directoryHint: .isDirectory), isPrivate: true))
    }

    /// True when `path` can name the folder `target`: the same canonical path with case ignored (APFS ignores case),
    /// or the same device and inode. The raw path is also checked, so that `..` after a symlink counts.
    static func namesSameFolder(_ path: String, _ target: String, lookup: FileLookup) -> Bool {
        if canonicalPath(path, lookup: lookup).lowercased() == canonicalPath(target, lookup: lookup).lowercased() {
            return true
        }
        guard let targetIdentity = lookup.identity(target) else { return false }
        return [path, lexicalPath(path), canonicalPath(path, lookup: lookup)].contains { lookup.identity($0) == targetIdentity }
    }

    /// An absolute path with no empty, `.` or `..` part, and no `/` at the end. It reads no file.
    public static func lexicalPath(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// `lexicalPath`, with the symlinks resolved in the deepest part of the path that exists.
    public static func canonicalPath(_ path: String, lookup: FileLookup) -> String {
        let clean = lexicalPath(path)
        var parts = clean.split(separator: "/").map(String.init)
        var rest: [String] = []
        while true {
            let head = "/" + parts.joined(separator: "/")
            if let real = lookup.realPath(head) {
                let base = lexicalPath(real)
                guard !rest.isEmpty else { return base }
                return (base == "/" ? "" : base) + "/" + rest.reversed().joined(separator: "/")
            }
            guard let last = parts.popLast() else { return clean }
            rest.append(last)
        }
    }

    /// `ledge.sock` in `home`. If that path is too long for a socket address, a short name in `shortFolder` that
    /// depends only on the canonical path of `home`, so the app and `ledgectl` find the same path also for two
    /// spellings of one folder.
    public static func socketPath(home: URL, shortFolder: String?, lookup: FileLookup = .system) -> String {
        let inHome = home.appending(path: socketFileName, directoryHint: .notDirectory).path(percentEncoded: false)
        guard inHome.utf8.count > maxSocketPathBytes, let shortFolder, !shortFolder.isEmpty else { return inHome }
        let folder = shortFolder.hasSuffix("/") ? String(shortFolder.dropLast()) : shortFolder
        let canonical = canonicalPath(home.path(percentEncoded: false), lookup: lookup)
        return "\(folder)/ledge-\(fnv1a(canonical + "/" + socketFileName)).sock"
    }

    /// The value of `LEDGE_SOCKET`, or else `socketPath(home:shortFolder:)`. An empty `LEDGE_SOCKET` counts as not set.
    public static func socketPath(
        environment: [String: String], home: URL, shortFolder: String?, lookup: FileLookup = .system
    ) -> String {
        if let path = environment[socketEnvironmentKey], !path.isEmpty { return path }
        return socketPath(home: home, shortFolder: shortFolder, lookup: lookup)
    }

    /// The socket path for `ledgectl`, from the environment of the process.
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
