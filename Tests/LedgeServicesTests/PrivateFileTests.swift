import Darwin
import Foundation
import Testing
@testable import LedgeServices

private func mode(_ path: String) -> Int? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    return Int(info.st_mode & 0o777)
}

private func names(in folder: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
}

@Suite struct PrivateFileTests {
    // Checks that the file has mode 0600 and all its bytes before it gets its name.
    @Test func temporaryFileIsPrivateBeforeTheRename() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let target = URL(filePath: folder + "/state.json", directoryHint: .notDirectory)

        let temporary = try PrivateFile.makeTemporary(Data("[1]".utf8), for: target)
        #expect(mode(temporary) == 0o600)
        #expect(try Data(contentsOf: URL(filePath: temporary)) == Data("[1]".utf8))
        #expect(URL(filePath: temporary).deletingLastPathComponent().path(percentEncoded: false) == folder + "/")
        #expect(mode(folder + "/state.json") == nil)
    }

    // Checks that a write replaces a file with a wider mode, and leaves no other file in the folder.
    @Test func writeReplacesWiderFile() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let path = folder + "/state.json"
        #expect(FileManager.default.createFile(atPath: path, contents: Data("old".utf8), attributes: [.posixPermissions: 0o644]))
        #expect(mode(path) == 0o644)

        try PrivateFile.write(Data("new".utf8), to: URL(filePath: path, directoryHint: .notDirectory))
        #expect(mode(path) == 0o600)
        #expect(try Data(contentsOf: URL(filePath: path)) == Data("new".utf8))
        #expect(names(in: folder) == ["state.json"])
    }

    // Checks that a write replaces a symlink at the path and does not write through it.
    @Test func writeDoesNotFollowSymlink() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let path = folder + "/state.json"
        let other = folder + "/other"
        #expect(FileManager.default.createFile(atPath: other, contents: Data("keep".utf8)))
        #expect(symlink(other, path) == 0)

        try PrivateFile.write(Data("new".utf8), to: URL(filePath: path, directoryHint: .notDirectory))
        var info = stat()
        #expect(lstat(path, &info) == 0)
        #expect(info.st_mode & S_IFMT == S_IFREG)
        #expect(try Data(contentsOf: URL(filePath: other)) == Data("keep".utf8))
    }

    // Checks that a failed rename throws, keeps the old item and leaves no temporary file.
    @Test func failedRenameLeavesNoTemporaryFile() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        // A folder at the path makes rename(2) fail with EISDIR.
        let path = folder + "/state.json"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)

        #expect(throws: POSIXError(.EISDIR)) {
            try PrivateFile.write(Data("new".utf8), to: URL(filePath: path, directoryHint: .notDirectory))
        }
        #expect(names(in: folder) == ["state.json"])
    }

    // Checks that a folder that does not exist gives an error and no crash.
    @Test func missingFolderThrows() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        #expect(throws: POSIXError(.ENOENT)) {
            try PrivateFile.write(Data("new".utf8), to: URL(filePath: folder + "/none/state.json", directoryHint: .notDirectory))
        }
    }
}
