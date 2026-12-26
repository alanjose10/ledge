import Foundation
import Testing
import LedgeCore

@Suite struct AppVersionTests {
    // Checks that a release bundle, where the build number is the version, shows the version only.
    @Test func releaseBuildShowsVersion() {
        #expect(AppVersion.line(version: "0.2.0", build: "0.2.0") == "Ledge 0.2.0")
        #expect(AppVersion.line(version: "12.34.56", build: "12.34.56") == "Ledge 12.34.56")
    }

    // Checks that a different build number, or none, marks a source build.
    @Test func sourceBuildIsMarked() {
        #expect(AppVersion.line(version: "0.1.0", build: "1") == "Ledge 0.1.0 (source build)")
        #expect(AppVersion.line(version: "0.1.0", build: nil) == "Ledge 0.1.0 (source build)")
        #expect(AppVersion.line(version: "0.1.0", build: "") == "Ledge 0.1.0 (source build)")
        #expect(AppVersion.line(version: "0.2.0", build: "0.2.1") == "Ledge 0.2.0 (source build)")
    }

    // Checks that no version, as in a binary with no bundle, gives a fixed line.
    @Test func missingVersionIsUnknown() {
        #expect(AppVersion.line(version: nil, build: nil) == "Ledge (unknown version)")
        #expect(AppVersion.line(version: nil, build: "1") == "Ledge (unknown version)")
    }

    // Checks that an empty version and a version of white space only count as no version.
    @Test func emptyVersionIsUnknown() {
        #expect(AppVersion.line(version: "", build: "") == "Ledge (unknown version)")
        #expect(AppVersion.line(version: "   ", build: "   ") == "Ledge (unknown version)")
        #expect(AppVersion.line(version: " \t\n\u{00A0}", build: "1") == "Ledge (unknown version)")
    }

    // Checks that white space around the version and the build number does not show and does not change the result.
    @Test func whiteSpaceAroundIsRemoved() {
        #expect(AppVersion.line(version: " 0.2.0\n", build: "0.2.0") == "Ledge 0.2.0")
        #expect(AppVersion.line(version: "0.2.0", build: "\t0.2.0 ") == "Ledge 0.2.0")
        #expect(AppVersion.line(version: "\n0.1.0  ", build: " 1 ") == "Ledge 0.1.0 (source build)")
    }

    // Checks that a line break, a tab or a control character in the version becomes one space, so the line stays one line.
    @Test func controlCharactersBecomeOneSpace() {
        #expect(AppVersion.line(version: "0.2.0\n\u{0}beta\t\tx", build: "1") == "Ledge 0.2.0 beta x (source build)")
        #expect(AppVersion.line(version: "0.2.0\r\nQuit Ledge", build: "0.2.0\r\nQuit Ledge") == "Ledge 0.2.0 Quit Ledge")
    }

    // Checks the cut of a long version at 32 characters, and that 32 characters pass whole.
    @Test func longVersionIsCut() {
        let limit = String(repeating: "9", count: 32)
        #expect(AppVersion.maxLength == 32)
        #expect(AppVersion.line(version: limit, build: "1") == "Ledge \(limit) (source build)")
        #expect(AppVersion.line(version: limit + "8", build: "1") == "Ledge \(limit) (source build)")
        let long = String(repeating: "9", count: 100_000)
        #expect(AppVersion.line(version: long, build: long) == "Ledge \(limit)")
    }

    // Checks that the cut leaves no space at the end of the version.
    @Test func cutLeavesNoSpaceAtTheEnd() {
        let version = String(repeating: "9", count: 31) + " beta"
        #expect(AppVersion.line(version: version, build: "1") == "Ledge \(String(repeating: "9", count: 31)) (source build)")
    }

    // Checks the byte bound: one character with 1000 combining marks does not get into the line.
    @Test func hugeCharacterIsDropped() {
        let huge = "e" + String(repeating: "\u{0301}", count: 1000)
        #expect(AppVersion.line(version: huge, build: huge) == "Ledge (unknown version)")
        #expect(AppVersion.line(version: "1.0" + huge, build: "1") == "Ledge 1.0 (source build)")
    }

    // Checks the two string keys of an Info.plist dictionary.
    @Test func readsInfoDictionary() {
        #expect(AppVersion.line(info: ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "0.2.0"]) == "Ledge 0.2.0")
        #expect(AppVersion.line(info: ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1"])
            == "Ledge 0.1.0 (source build)")
        #expect(AppVersion.line(info: ["CFBundleShortVersionString": "0.1.0"]) == "Ledge 0.1.0 (source build)")
    }

    // Checks that no dictionary, an empty dictionary and a value that is not a string give no version.
    @Test func badInfoDictionaryIsUnknown() {
        #expect(AppVersion.line(info: nil) == "Ledge (unknown version)")
        #expect(AppVersion.line(info: [:]) == "Ledge (unknown version)")
        #expect(AppVersion.line(info: ["CFBundleVersion": "1"]) == "Ledge (unknown version)")
        #expect(AppVersion.line(info: ["CFBundleShortVersionString": 2, "CFBundleVersion": 2]) == "Ledge (unknown version)")
        #expect(AppVersion.line(info: ["CFBundleShortVersionString": ["0.2.0"], "CFBundleVersion": "0.2.0"])
            == "Ledge (unknown version)")
        // A build number that is not a string is no build number.
        #expect(AppVersion.line(info: ["CFBundleShortVersionString": "1", "CFBundleVersion": 1]) == "Ledge 1 (source build)")
    }

    // Checks that Resources/Info.plist, which a source build copies, keeps a build number that is not its version.
    @Test func repositoryPlistIsASourceBuild() throws {
        let data = try Data(contentsOf: repositoryFile("Resources/Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let version = try #require(info["CFBundleShortVersionString"] as? String)
        #expect(AppVersion.line(info: info) == "Ledge \(version) (source build)")
    }

    // Checks that an executable in Contents/MacOS gives the folder of its bundle.
    @Test func bundlePathOfBundleExecutable() {
        #expect(AppVersion.bundlePath(ofExecutable: "/Applications/Ledge.app/Contents/MacOS/ledgectl") == "/Applications/Ledge.app")
        #expect(AppVersion.bundlePath(ofExecutable: "/Users/a/My Apps/Ledge.app/Contents/MacOS/Ledge") == "/Users/a/My Apps/Ledge.app")
        #expect(AppVersion.bundlePath(ofExecutable: "/a/Contents/MacOS/Ledge.app/Contents/MacOS/ledgectl")
            == "/a/Contents/MacOS/Ledge.app")
        // The usual volume ignores case, so a path that the user typed in lower case is the same bundle.
        #expect(AppVersion.bundlePath(ofExecutable: "/applications/ledge.app/contents/macos/ledgectl") == "/applications/ledge.app")
    }

    // Checks that an executable at any other place, such as a link folder or a build folder, gives no bundle.
    @Test func bundlePathOfOtherExecutable() {
        let paths = [
            "/opt/homebrew/bin/ledgectl", "/Users/a/ledge/.build/debug/ledgectl", "/Contents/MacOS/ledgectl",
            "/Applications/Ledge.app/Contents/MacOS/sub/ledgectl", "/Applications/Ledge.app/Contents/Resources/ledgectl",
            "/Applications/Ledge.app/Other/MacOS/ledgectl", "/usr/local/MacOS/ledgectl",
            "apps/Ledge.app/Contents/MacOS/ledgectl", "/Applications/Ledge.app/Contents/MacOS",
            "/Applications/Ledge.app/Contents/MacOS/", "//Contents/MacOS/ledgectl", "ledgectl", "/", "",
        ]
        for path in paths {
            #expect(AppVersion.bundlePath(ofExecutable: path) == nil, "\(path)")
        }
    }
}

/// A file of the repository, found from the path of this source file.
private func repositoryFile(_ path: String, from source: String = #filePath) -> URL {
    URL(filePath: source).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: path)
}
