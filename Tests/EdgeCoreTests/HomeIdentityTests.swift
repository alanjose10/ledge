import Foundation
import Testing
@testable import EdgeCore

/// A small file system in memory: folders with an identity each, and symlinks. Names ignore case, as on APFS.
private struct FakeFiles: Sendable {
    var folders: [String: EdgePaths.FileIdentity]
    var links: [String: String] = [:]

    private func stored(_ path: String, in keys: some Sequence<String>) -> String? {
        keys.first { $0.lowercased() == path.lowercased() }
    }

    /// Resolves each part in turn, as `realpath` does. Nil if a part does not exist.
    func resolve(_ path: String, depth: Int = 0) -> String? {
        guard depth < 8 else { return nil }
        var current = ""
        for part in EdgePaths.lexicalPath(path).split(separator: "/") {
            let next = current + "/" + part
            if let link = stored(next, in: links.keys), let target = links[link] {
                guard let resolved = resolve(target, depth: depth + 1) else { return nil }
                current = resolved == "/" ? "" : resolved
            } else if let folder = stored(next, in: folders.keys) {
                current = folder
            } else {
                return nil
            }
        }
        return current.isEmpty ? "/" : current
    }

    var lookup: EdgePaths.FileLookup {
        EdgePaths.FileLookup(
            realPath: { resolve($0) },
            identity: { path in resolve(path).flatMap { folders[$0] } })
    }
}

private let defaultPath = "/Users/me/Library/Application Support/EdgeDashboard"
private let defaultHome = URL(filePath: defaultPath, directoryHint: .isDirectory)

private func identity(_ inode: UInt64) -> EdgePaths.FileIdentity {
    EdgePaths.FileIdentity(device: 1, inode: inode)
}

/// The folders down to the default folder, which exists.
private let files = FakeFiles(
    folders: [
        "/Users": identity(1), "/Users/me": identity(2), "/Users/me/Library": identity(3),
        "/Users/me/Library/Application Support": identity(4), defaultPath: identity(5), "/tmp": identity(6),
        // A second name of the same folder, as a firmlink gives.
        "/System/Volumes/Data/Users/me/Library/Application Support/EdgeDashboard": identity(5),
        "/System": identity(7), "/System/Volumes": identity(8), "/System/Volumes/Data": identity(9),
        "/System/Volumes/Data/Users": identity(10), "/System/Volumes/Data/Users/me": identity(11),
        "/System/Volumes/Data/Users/me/Library": identity(12),
        "/System/Volumes/Data/Users/me/Library/Application Support": identity(13),
    ],
    links: ["/link": "/Users/me/Library/Application Support", "/tmp/me": "/Users/me"])

private func homeError(_ value: String, _ files: FakeFiles = files) -> EdgePaths.HomeError? {
    let result = EdgePaths.home(
        environment: ["EDGE_DASHBOARD_HOME": value], defaultDirectory: defaultHome, lookup: files.lookup)
    if case .failure(let error) = result { return error }
    return nil
}

@Suite struct HomeIdentityTests {
    // Checks that the lexical path removes empty parts, `.`, `..` and the slash at the end.
    @Test func lexicalPath() {
        #expect(EdgePaths.lexicalPath("//a//b/./c/../d/") == "/a/b/d")
        #expect(EdgePaths.lexicalPath("/") == "/")
        #expect(EdgePaths.lexicalPath("/..") == "/")
    }

    // Checks that the canonical path resolves symlinks in the part that exists and keeps the rest.
    @Test func canonicalPath() {
        #expect(EdgePaths.canonicalPath("/link/EdgeDashboard", lookup: files.lookup) == defaultPath)
        #expect(EdgePaths.canonicalPath("/link//new/folder/", lookup: files.lookup)
            == "/Users/me/Library/Application Support/new/folder")
        #expect(EdgePaths.canonicalPath("/absent/x", lookup: files.lookup) == "/absent/x")
    }

    // Checks the spellings that name the default folder: a double slash, a slash at the end, another case,
    // a parent symlink and a second name with the same identity.
    @Test func spellingsOfTheDefaultAreErrors() {
        #expect(homeError("//Users//me/Library/Application Support//EdgeDashboard") == .sameAsDefault)
        #expect(homeError(defaultPath + "/") == .sameAsDefault)
        #expect(homeError(defaultPath + "//") == .sameAsDefault)
        #expect(homeError("/users/ME/library/application support/edgedashboard") == .sameAsDefault)
        #expect(homeError("/link/EdgeDashboard") == .sameAsDefault)
        #expect(homeError("/LINK/edgedashboard/") == .sameAsDefault)
        #expect(homeError("/tmp/me/Library/Application Support/EdgeDashboard") == .sameAsDefault)
        #expect(homeError("/System/Volumes/Data/Users/me/Library/Application Support/EdgeDashboard") == .sameAsDefault)
    }

    // Checks that a default folder that does not exist yet is still found through a symlink and through case.
    @Test func defaultThatDoesNotExistIsStillFound() {
        var noDefault = files
        noDefault.folders[defaultPath] = nil
        #expect(homeError("/link/EdgeDashboard", noDefault) == .sameAsDefault)
        #expect(homeError("/Users/ME/Library/Application Support/EDGEDASHBOARD", noDefault) == .sameAsDefault)
    }

    // Checks that other folders, also next to the default folder, give private mode.
    @Test func otherFoldersArePrivate() throws {
        #expect(homeError("/tmp/h") == nil)
        #expect(homeError("/link/EdgeDashboard2") == nil)
        #expect(homeError(defaultPath + "/child") == nil)
        let home = try EdgePaths.home(
            environment: ["EDGE_DASHBOARD_HOME": "//tmp//h/"], defaultDirectory: defaultHome, lookup: files.lookup).get()
        #expect(home.directory.path(percentEncoded: false) == "/tmp/h/")
    }

    // Checks that two spellings of one long home give one fallback socket path.
    @Test func fallbackSocketUsesCanonicalHome() {
        let name = String(repeating: "h", count: 120)
        let real = URL(filePath: "/Users/me/Library/Application Support/" + name, directoryHint: .isDirectory)
        let viaLink = URL(filePath: "/link//" + name + "/", directoryHint: .isDirectory)
        let socket = EdgePaths.socketPath(home: real, shortFolder: "/s", lookup: files.lookup)
        #expect(socket.hasPrefix("/s/edge-"))
        #expect(EdgePaths.socketPath(home: viaLink, shortFolder: "/s", lookup: files.lookup) == socket)
        let other = URL(filePath: "/tmp/" + name, directoryHint: .isDirectory)
        #expect(EdgePaths.socketPath(home: other, shortFolder: "/s", lookup: files.lookup) != socket)
    }

    // Checks the real file system: a symlink, a double slash and another case name the default folder.
    @Test func realSymlinkNamesTheDefault() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "edge-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let realDefault = root.appending(path: "real/EdgeDashboard", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: realDefault, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "alias"), withDestinationURL: root.appending(path: "real"))
        let base = root.path(percentEncoded: false)
        func error(_ value: String) -> EdgePaths.HomeError? {
            if case .failure(let error) = EdgePaths.home(
                environment: ["EDGE_DASHBOARD_HOME": value], defaultDirectory: realDefault) { return error }
            return nil
        }
        #expect(error(base + "/alias/EdgeDashboard") == .sameAsDefault)
        #expect(error(base + "//real//EdgeDashboard/") == .sameAsDefault)
        #expect(error(base + "/REAL/edgedashboard") == .sameAsDefault)
        #expect(error(base + "/real/other") == nil)
    }
}
