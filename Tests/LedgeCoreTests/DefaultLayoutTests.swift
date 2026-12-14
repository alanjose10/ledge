import Foundation
import Testing
@testable import LedgeCore

private func loadDefault() throws -> ValidatedLayout {
    try LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: { _ in .any }).get()
}

private func widgets() throws -> [WidgetSpec] {
    try loadDefault().pages.flatMap(\.widgets).map(\.spec)
}

/// Splits a command line into words. Text in single quotes is one word, as in a POSIX shell.
private func shellWords(_ line: String) -> [String] {
    var words: [String] = []
    var current = ""
    var quoted = false
    var started = false
    for character in line {
        if character == "'" {
            quoted.toggle()
            started = true
        } else if character == " ", !quoted {
            if started { words.append(current) }
            current = ""
            started = false
        } else {
            current.append(character)
            started = true
        }
    }
    if started { words.append(current) }
    return words
}

@Suite struct DefaultLayoutTests {
    // Checks that the text is JSON and that the loader accepts it with no problem on a widget.
    @Test func defaultLayoutParsesAndLoads() throws {
        #expect(throws: Never.self) {
            try JSONSerialization.jsonObject(with: Data(DefaultLayout.json.utf8))
        }
        let layout = try loadDefault()
        #expect(layout.grid == GridSize(columns: 32, rows: 9))
        #expect(layout.pages.map(\.name) == ["Main"])
        let placed = try #require(layout.pages.first).widgets
        #expect(placed.allSatisfy { $0.problem == nil })
    }

    // Checks each widget id is unique.
    @Test func widgetIDsAreUnique() throws {
        let ids = try widgets().map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    // Checks the types and the frames of the required arrangement.
    @Test func defaultLayoutHasTheRequiredFrames() throws {
        let specs = try widgets()
        #expect(specs.map(\.type) == [
            "core.clock", "claude.sessions", "core.now-playing",
            "core.button", "core.button", "core.button", "core.button", "core.text",
        ])
        #expect(specs.map(\.frame) == [
            GridFrame(x: 0, y: 0, w: 8, h: 5),
            GridFrame(x: 8, y: 0, w: 12, h: 9),
            GridFrame(x: 20, y: 0, w: 12, h: 5),
            GridFrame(x: 0, y: 5, w: 4, h: 4),
            GridFrame(x: 4, y: 5, w: 4, h: 4),
            GridFrame(x: 30, y: 5, w: 2, h: 2),
            GridFrame(x: 30, y: 7, w: 2, h: 2),
            GridFrame(x: 20, y: 5, w: 10, h: 4),
        ])
    }

    // Checks that the widgets cover each cell of the 32x9 grid once: the loader finds no overlap and the areas add up.
    @Test func defaultLayoutFillsTheGrid() throws {
        let layout = try loadDefault()
        let placed = try #require(layout.pages.first).widgets
        #expect(placed.allSatisfy { $0.problem == nil })
        #expect(placed.map { $0.spec.frame.w * $0.spec.frame.h }.reduce(0, +) == 32 * 9)
    }

    // Checks that each button opens an app of macOS, with the expected label and the icon value "app".
    @Test func buttonsOpenAppsOfMacOS() throws {
        let buttons = try widgets().filter { $0.type == "core.button" }.map(\.config)
        let actions = try buttons.map { try #require($0["action"]).decode(Action.self) }
        #expect(actions == [
            .openApp(bundleID: "com.apple.Safari", path: nil),
            .openApp(bundleID: "com.apple.Terminal", path: nil),
            .openApp(bundleID: "com.apple.Music", path: nil),
            .openApp(bundleID: "com.apple.systempreferences", path: nil),
        ])
        #expect(buttons.map { $0["label"] } == [.string("Safari"), .string("Terminal"), nil, nil])
        #expect(buttons.allSatisfy { $0["icon"] == .string("app") })
    }

    // Checks that a first start has no network, no command, no key event and no app from outside macOS.
    @Test func defaultLayoutHasNoUnsafeContent() throws {
        let layout = try loadDefault()
        for kind in ["shell", "keystroke", "open-url", "multi", "shortcut"] {
            #expect(!layout.usesActionKind(kind), "The default layout uses the action kind \(kind).")
        }
        let specs = try widgets()
        #expect(!specs.contains { $0.type == "core.web" })
        for spec in specs where spec.type == "core.button" {
            guard case .openApp(let bundleID?, nil) = try #require(spec.config["action"]).decode(Action.self) else {
                Issue.record("The button \(spec.id) does not open an app by bundle id.")
                continue
            }
            #expect(bundleID.hasPrefix("com.apple."))
        }
    }

    // Checks that the text tile placeholder is a ledgectl command that sets its own topic.
    @Test func textPlaceholderIsAWorkingCommand() throws {
        let text = try #require(try widgets().first { $0.type == "core.text" })
        let topicName = try #require(text.config["topic"]).decode(String.self)
        #expect(topicName == "note")
        #expect(Topic(topicName) != nil)
        #expect(!topicName.hasPrefix("core") && !topicName.hasPrefix("claude"))

        let placeholder = try #require(text.config["placeholder"]).decode(String.self)
        #expect(placeholder == #"ledgectl publish note '"Hello"'"#)
        let words = shellWords(placeholder)
        #expect(words.first == "ledgectl")
        let command = try CLICommand.parse(Array(words.dropFirst())).get()
        #expect(command.step(readStdin: { Data() })
            == .send(.publish(topic: topicName, value: .string("Hello"), ttl: nil)))
    }

    // Checks that the file form stays readable: one widget per block, in a stable key order.
    @Test func defaultLayoutTextIsReadable() {
        let lines = DefaultLayout.json.split(separator: "\n")
        let idLines = lines.filter { $0.contains("\"id\":") }
        #expect(idLines.count == 8)
        #expect(idLines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{\"id\":") })
        #expect(DefaultLayout.json.hasSuffix("}\n"))
    }
}
