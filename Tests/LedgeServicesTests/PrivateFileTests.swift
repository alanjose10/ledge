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

    // Checks that the cleanup removes the file that a stop in the middle of a write leaves, and keeps the target.
    @Test func cleanupRemovesTheLeftoverOfAWrite() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let target = URL(filePath: folder + "/state.json", directoryHint: .notDirectory)
        try PrivateFile.write(Data("[2]".utf8), to: target)

        // A stop between the temporary file and the rename leaves this file.
        let leftover = try PrivateFile.makeTemporary(Data("[1]".utf8), for: target)
        let name = URL(filePath: leftover).lastPathComponent
        #expect(name.hasPrefix("state.json.tmp."))
        #expect(name.utf8.count == "state.json.tmp.".utf8.count + 6)
        #expect(names(in: folder) == ["state.json", name])

        #expect(PrivateFile.removeLeftovers(of: target) == 1)
        #expect(names(in: folder) == ["state.json"])
        #expect(try Data(contentsOf: target) == Data("[2]".utf8))
        #expect(PrivateFile.removeLeftovers(of: target) == 0)
    }

    // Checks the exact name of a leftover: the name of the target, ".tmp." and six ASCII letters or digits.
    @Test func cleanupKeepsEachOtherName() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let target = URL(filePath: folder + "/state.json", directoryHint: .notDirectory)
        // Files of the app, a copy that a person can keep, and names that are near to the name of a leftover.
        let kept = [
            "instance.lock", "layout.json", "layout.json.tmp.Ab12Cd", "ledge.sock", "state.json", "state.json.Ab12Cd",
            "state.json.backup", "state.json.bad", "state.json.tmp", "state.json.tmp.", "state.json.tmp.Ab12C",
            "state.json.tmp.Ab12Cde", "state.json.tmp.Ab12C-", "state.json.tmp.Ab12C\u{E9}", "state.json.tmp.Ab12Cd.txt",
            "state.json.tmp-Ab12Cd", "xstate.json.tmp.Ab12Cd"
        ].sorted()
        let leftovers = ["state.json.tmp.000000", "state.json.tmp.Ab12Cd", "state.json.tmp.zzzzzz"]
        for name in kept + leftovers {
            #expect(FileManager.default.createFile(atPath: folder + "/" + name, contents: Data(name.utf8)))
        }

        #expect(PrivateFile.removeLeftovers(of: target) == 3)
        #expect(names(in: folder) == kept)
        for name in kept {
            #expect(try Data(contentsOf: URL(filePath: folder + "/" + name)) == Data(name.utf8))
        }
    }

    // Checks that the cleanup removes a regular file only: a folder, a symlink, the target of the link and a pipe stay.
    @Test func cleanupKeepsFoldersAndSymlinks() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let target = URL(filePath: folder + "/state.json", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(atPath: folder + "/state.json.tmp.Folder", withIntermediateDirectories: false)
        #expect(FileManager.default.createFile(atPath: folder + "/state.json.tmp.Folder/inside", contents: Data("in".utf8)))
        #expect(FileManager.default.createFile(atPath: folder + "/other", contents: Data("keep".utf8)))
        #expect(symlink(folder + "/other", folder + "/state.json.tmp.Link01") == 0)
        #expect(mkfifo(folder + "/state.json.tmp.Pipe01", 0o600) == 0)
        let before = names(in: folder)

        #expect(PrivateFile.removeLeftovers(of: target) == 0)
        #expect(names(in: folder) == before)
        #expect(before.count == 4)
        #expect(try Data(contentsOf: URL(filePath: folder + "/other")) == Data("keep".utf8))
        #expect(try Data(contentsOf: URL(filePath: folder + "/state.json.tmp.Folder/inside")) == Data("in".utf8))
    }

    // Checks that the cleanup of a folder that does not exist removes nothing, with no crash.
    @Test func cleanupOfAMissingFolder() throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        #expect(PrivateFile.removeLeftovers(of: URL(filePath: folder + "/none/state.json", directoryHint: .notDirectory)) == 0)
    }
}
