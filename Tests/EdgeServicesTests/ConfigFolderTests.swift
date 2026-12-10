import Foundation
import Testing
@testable import EdgeServices

/// Owns a new temporary folder.
private final class Root {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "ConfigFolderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func path(_ name: String) -> URL { url.appending(path: name, directoryHint: .notDirectory) }

    func mode(_ name: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path(name).path(percentEncoded: false))[.posixPermissions] as? Int
    }
}

@Suite struct ConfigFolderTests {
    // Checks that a new folder gets mode 0700.
    @Test func makesFolderWithMode0700() throws {
        let root = try Root()
        try ConfigFolder.prepare(root.path("EdgeDashboard"))
        #expect(try root.mode("EdgeDashboard") == 0o700)
    }

    // Checks that a config folder path that is a symlink throws and leaves the mode of the target.
    @Test func symlinkIsRefused() throws {
        let root = try Root()
        try FileManager.default.createDirectory(at: root.path("target"), withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o755])
        try FileManager.default.createSymbolicLink(at: root.path("EdgeDashboard"), withDestinationURL: root.path("target"))

        #expect(throws: (any Error).self) { try ConfigFolder.prepare(root.path("EdgeDashboard")) }
        #expect(try root.mode("target") == 0o755)
    }

    // Checks that a config folder path that is a file throws and leaves the mode of the file.
    @Test func fileIsRefused() throws {
        let root = try Root()
        FileManager.default.createFile(atPath: root.path("EdgeDashboard").path(percentEncoded: false), contents: Data(),
                                       attributes: [.posixPermissions: 0o644])

        #expect(throws: (any Error).self) { try ConfigFolder.prepare(root.path("EdgeDashboard")) }
        #expect(try root.mode("EdgeDashboard") == 0o644)
    }
}
