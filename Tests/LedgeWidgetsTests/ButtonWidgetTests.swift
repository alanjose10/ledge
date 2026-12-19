import AppKit
import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

private func config(_ json: String) throws -> ButtonWidget.Config {
    try JSONDecoder().decode(ButtonWidget.Config.self, from: Data(json.utf8))
}

@MainActor private final class FakeAppIcons: AppIconProviding {
    let icons: [String: NSImage]
    private(set) var asked: [String] = []

    init(icons: [String: NSImage]) { self.icons = icons }

    func icon(bundleID: String) -> NSImage? {
        asked.append(bundleID)
        return icons[bundleID]
    }
}

@MainActor @Suite struct ButtonWidgetTests {
    // The icon, label and action fields decode.
    @Test func decodesConfig() throws {
        let c = try config(#"{"icon":"hammer","label":"Build","action":{"kind":"open-url","url":"https://example.com"}}"#)
        #expect(c.icon == "hammer")
        #expect(c.label == "Build")
        #expect(c.color == nil)
        #expect(c.action == .openURL(URL(string: "https://example.com")!))
    }

    // A button with no action fails the decode.
    @Test func actionIsNecessary() {
        #expect(throws: DecodingError.self) { try config(#"{"label":"x"}"#) }
    }

    // An action kind with no executor still decodes.
    @Test func unsupportedActionStillDecodes() throws {
        let c = try config(#"{"action":{"kind":"calendar"}}"#)
        #expect(c.action == .unsupported(kind: "calendar"))
    }

    // Only real system symbols pass the icon check.
    @Test func symbolFallback() {
        #expect(ButtonWidget.symbolName("hammer") == "hammer")
        #expect(ButtonWidget.symbolName("not-a-real-symbol-xyz") == nil)
        #expect(ButtonWidget.symbolName(nil) == nil)
    }

    // A bad color string is not a config error.
    @Test func badColorStillDecodes() throws {
        let c = try config(#"{"color":"red","action":{"kind":"page","to":"next"}}"#)
        #expect(WidgetTheme.color(hex: c.color) == nil)
        #expect(WidgetTheme.color(hex: "#FF0000") != nil)
    }

    // The state topic is optional, and a bad topic name fails the decode.
    @Test func stateTopicIsOptionalAndChecked() throws {
        #expect(try config(#"{"action":{"kind":"page","to":"next"}}"#).stateTopic == nil)
        #expect(try config(#"{"stateTopic":"a.b","action":{"kind":"page","to":"next"}}"#).stateTopic == Topic("a.b"))
        #expect(throws: DecodingError.self) {
            try config(#"{"stateTopic":"A b","action":{"kind":"page","to":"next"}}"#)
        }
    }

    // The string fields of an object state replace the config values, and a number badge becomes integer text.
    @Test func appearanceMergesState() throws {
        let c = try config(#"{"icon":"mic","label":"Mute","action":{"kind":"page","to":"next"}}"#)
        let state: JSONValue = .object(["icon": .string("mic.slash"), "color": .string("#FF0000"), "badge": .number(3)])
        #expect(ButtonWidget.appearance(config: c, state: state)
            == ButtonWidget.Appearance(icon: "mic.slash", label: "Mute", colorHex: "#FF0000", badge: "3"))
    }

    // A state value that is not an object, or no state value, keeps the config values.
    @Test func appearanceIgnoresNonObjectState() throws {
        let c = try config(##"{"icon":"mic","label":"Mute","color":"#00FF00","action":{"kind":"page","to":"next"}}"##)
        let expected = ButtonWidget.Appearance(icon: "mic", label: "Mute", colorHex: "#00FF00", badge: nil)
        #expect(ButtonWidget.appearance(config: c, state: .string("x")) == expected)
        #expect(ButtonWidget.appearance(config: c, state: nil) == expected)
    }

    // An empty label counts as absent, in the config and in the state.
    @Test func emptyLabelCountsAsAbsent() throws {
        let empty = try config(#"{"icon":"mic","label":"","action":{"kind":"page","to":"next"}}"#)
        #expect(ButtonWidget.appearance(config: empty, state: nil).label == nil)
        let full = try config(#"{"label":"Mute","action":{"kind":"page","to":"next"}}"#)
        #expect(ButtonWidget.appearance(config: full, state: .object(["label": .string("")])).label == "Mute")
    }

    // No icon value gives no icon, and another value is a symbol name.
    @Test func iconChoiceForNoneAndSymbol() {
        let action = Action.page(.next)
        #expect(ButtonWidget.iconChoice(nil, action: action) == .none)
        #expect(ButtonWidget.iconChoice("hammer", action: action) == .symbol("hammer"))
        #expect(ButtonWidget.iconChoice("app.badge", action: action) == .symbol("app.badge"))
    }

    // The value "app" with an open-app action that has a bundle identifier gives the app icon.
    @Test func iconChoiceForAppWithBundleIdentifier() {
        let action = Action.openApp(bundleID: "com.apple.Safari", path: nil)
        #expect(ButtonWidget.iconChoice("app", action: action) == .app(bundleID: "com.apple.Safari"))
    }

    // The value "app" with an action that opens no app gives the icon of `iconApp`. The action wins when it has an app.
    @Test func iconChoiceForIconApp() throws {
        let shell = Action.shell(command: "true", cwd: nil)
        #expect(ButtonWidget.iconChoice("app", action: shell, iconApp: "com.google.Chrome") == .app(bundleID: "com.google.Chrome"))
        #expect(ButtonWidget.iconChoice("gear", action: shell, iconApp: "com.google.Chrome") == .symbol("gear"))
        let open = Action.openApp(bundleID: "com.apple.Safari", path: nil)
        #expect(ButtonWidget.iconChoice("app", action: open, iconApp: "com.google.Chrome") == .app(bundleID: "com.apple.Safari"))
        // A value that is not a bundle identifier is a config error.
        let bad = JSONValue.object([
            "icon": .string("app"), "iconApp": .string("/Applications/X.app"),
            "action": .object(["kind": .string("page"), "target": .string("next")]),
        ])
        #expect(throws: (any Error).self) { try bad.decode(ButtonWidget.Config.self) }
    }

    // Checks that `iconFile` gives its image only with no icon value, and that a relative path is a config error.
    @Test func iconChoiceForIconFile() throws {
        let action = Action.page(.next)
        #expect(ButtonWidget.iconChoice(nil, action: action, iconFile: "/tmp/a.png") == .file(path: "/tmp/a.png"))
        #expect(ButtonWidget.iconChoice("gear", action: action, iconFile: "/tmp/a.png") == .symbol("gear"))
        #expect(ButtonWidget.iconFilePath("~/a.png")?.hasSuffix("/a.png") == true)
        #expect(ButtonWidget.iconFilePath("~/a.png")?.hasPrefix("/") == true)
        #expect(ButtonWidget.iconFilePath("a.png") == nil)
        let bad = JSONValue.object([
            "iconFile": .string("icons/a.png"),
            "action": .object(["kind": .string("page"), "target": .string("next")]),
        ])
        #expect(throws: (any Error).self) { try bad.decode(ButtonWidget.Config.self) }
    }

    // Checks that a file that is absent or not an image gives no icon and no crash.
    @Test func fileIconsRefuseBadFiles() throws {
        #expect(FileIcons.shared.image(path: "/nonexistent/ledge-icon.png") == nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-icon-\(UUID().uuidString).png")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(FileIcons.shared.image(path: url.path) == nil)
    }

    // The value "app" with any other action gives no icon.
    @Test func iconChoiceForAppWithOtherActions() {
        let others: [Action] = [
            .openApp(bundleID: nil, path: "/Applications/Safari.app"),
            .openApp(bundleID: "", path: nil),
            .openURL(URL(string: "https://example.com")!),
            .page(.next),
            .shortcut(name: "Toggle Mic"),
            .multi(actions: [.openApp(bundleID: "com.apple.Safari", path: nil)], delayMs: 0),
            .unsupported(kind: "calendar"),
        ]
        for action in others {
            #expect(ButtonWidget.iconChoice("app", action: action) == .none)
        }
    }

    // A state icon "app" gives the app of the config action, and a state bundle identifier has no effect.
    @Test func stateAppIconUsesConfigBundleIdentifier() throws {
        let c = try config(#"{"icon":"mic","action":{"kind":"open-app","bundleId":"com.apple.Safari"}}"#)
        let state: JSONValue = .object(["icon": .string("app"), "bundleId": .string("com.example.Other")])
        let look = ButtonWidget.appearance(config: c, state: state)
        #expect(ButtonWidget.iconChoice(look.icon, action: c.action) == .app(bundleID: "com.apple.Safari"))
    }

    // A state icon "app" on a button with no open-app action gives no icon.
    @Test func stateAppIconWithOtherActionGivesNoIcon() throws {
        let c = try config(#"{"icon":"mic","action":{"kind":"shortcut","name":"Toggle Mic"}}"#)
        let state: JSONValue = .object(["icon": .string("app"), "bundleId": .string("com.example.Other")])
        let look = ButtonWidget.appearance(config: c, state: state)
        #expect(ButtonWidget.iconChoice(look.icon, action: c.action) == .none)
    }

    // An installed app gives its image, and the lookup gets the config bundle identifier.
    @Test func tileIconForInstalledApp() {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        let apps = FakeAppIcons(icons: ["com.apple.Safari": image])
        #expect(ButtonWidget.tileIcon(.app(bundleID: "com.apple.Safari"), apps: apps) == .image(image))
        #expect(apps.asked == ["com.apple.Safari"])
    }

    // An app that is not installed gives no icon.
    @Test func tileIconForMissingApp() {
        let apps = FakeAppIcons(icons: [:])
        #expect(ButtonWidget.tileIcon(.app(bundleID: "com.example.None"), apps: apps) == nil)
    }

    // A symbol choice gives the symbol or the missing symbol, and no choice gives no icon. No lookup occurs.
    @Test func tileIconForSymbolAndNone() {
        let apps = FakeAppIcons(icons: [:])
        #expect(ButtonWidget.tileIcon(.symbol("hammer"), apps: apps) == .symbol("hammer"))
        #expect(ButtonWidget.tileIcon(.symbol("not-a-real-symbol-xyz"), apps: apps)
            == .symbol(ButtonWidget.missingSymbol))
        #expect(ButtonWidget.tileIcon(.none, apps: apps) == nil)
        #expect(apps.asked.isEmpty)
    }

    // With no icon and no label, the tile shows the action kind as the label.
    @Test func labelFallsBackToActionKindWithNoIcon() {
        let action = Action.openApp(bundleID: "com.example.None", path: nil)
        #expect(ButtonWidget.labelText(label: nil, hasIcon: false, action: action) == "open-app")
        #expect(ButtonWidget.labelText(label: nil, hasIcon: true, action: action) == nil)
        #expect(ButtonWidget.labelText(label: "Mail", hasIcon: true, action: action) == "Mail")
        #expect(ButtonWidget.labelText(label: "Mail", hasIcon: false, action: action) == "Mail")
    }

    // registerBuiltIns adds both widgets with their size rules.
    @Test func builtInsAreRegistered() {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)
        let clock = registry.sizeRule(for: "core.clock")
        let button = registry.sizeRule(for: "core.button")
        #expect(clock?.allows(GridSize(columns: 4, rows: 2)) == true)
        #expect(clock?.allows(GridSize(columns: 8, rows: 5)) == true)
        #expect(clock?.allows(GridSize(columns: 3, rows: 2)) == false)
        #expect(clock?.allows(GridSize(columns: 4, rows: 1)) == false)
        #expect(button?.allows(GridSize(columns: 2, rows: 2)) == true)
        #expect(button?.allows(GridSize(columns: 6, rows: 3)) == true)
        #expect(button?.allows(GridSize(columns: 1, rows: 1)) == true)
        #expect(button?.allows(GridSize(columns: 5, rows: 5)) == false)
    }

    // Checks that an app icon, with and without a label, fits in each button size.
    @Test func appIconUsesTheRoomOfTheTile() {
        let large = GridSize(columns: 4, rows: 4)
        // A cell is 80 by 80 units, and the tile content has an inset of 16 units at each side.
        let room: [(GridSize, CGFloat, CGFloat)] = [
            (GridSize(columns: 2, rows: 2), 128, 128), (GridSize(columns: 4, rows: 2), 288, 128),
            (GridSize(columns: 3, rows: 3), 208, 208), (GridSize(columns: 6, rows: 3), 448, 208), (large, 288, 288),
        ]
        for (size, width, height) in room {
            let withLabel = ButtonWidget.appIconSide(size: size, hasLabel: true)
            let alone = ButtonWidget.appIconSide(size: size, hasLabel: false)
            // The label needs one line of text and the spacing below the icon.
            let label: CGFloat = size.rows > 2 ? 60 : 44
            #expect(alone > withLabel)
            #expect(alone <= min(width, height))
            #expect(withLabel + label <= height)
            #expect(withLabel <= width)
        }
        // The icon takes about half of the height of the largest tile.
        #expect(ButtonWidget.appIconSide(size: large, hasLabel: true) >= 160)
        // A 3-row tile has a larger icon than a 2-row tile.
        #expect(
            ButtonWidget.appIconSide(size: GridSize(columns: 3, rows: 3), hasLabel: true)
                > ButtonWidget.appIconSide(size: GridSize(columns: 2, rows: 2), hasLabel: true) * 1.5)
    }

    // Checks that tiles of 3 or more rows draw the symbol and the label 1.5 times larger.
    @Test func contentScaleByRows() {
        #expect(ButtonWidget.contentScale(GridSize(columns: 2, rows: 2)) == 1)
        #expect(ButtonWidget.contentScale(GridSize(columns: 4, rows: 2)) == 1)
        #expect(ButtonWidget.contentScale(GridSize(columns: 3, rows: 3)) == 1.5)
        #expect(ButtonWidget.contentScale(GridSize(columns: 6, rows: 3)) == 1.5)
        #expect(ButtonWidget.contentScale(GridSize(columns: 4, rows: 4)) == 1.5)
    }

    // Checks that only a tile with the same number of columns and rows is drawn as a square.
    @Test func sameCountTilesAreSquares() {
        #expect(ButtonWidget.isSquare(GridSize(columns: 2, rows: 2)))
        #expect(ButtonWidget.isSquare(GridSize(columns: 3, rows: 3)))
        #expect(ButtonWidget.isSquare(GridSize(columns: 4, rows: 4)))
        #expect(!ButtonWidget.isSquare(GridSize(columns: 4, rows: 2)))
        #expect(!ButtonWidget.isSquare(GridSize(columns: 6, rows: 3)))
    }

    // A holdAction decodes as an action, and a config without it gives nil.
    @Test func decodesHoldAction() throws {
        let with = try config(#"{"action":{"kind":"page","to":"next"},"holdAction":{"kind":"page","to":"next"}}"#)
        #expect(with.holdAction == .page(.next))
        #expect(try config(#"{"action":{"kind":"page","to":"next"}}"#).holdAction == nil)
    }

    // A holdAction with no kind fails the decode, as action does.
    @Test func rejectsBadHoldAction() {
        #expect(throws: DecodingError.self) {
            try config(#"{"action":{"kind":"page","to":"next"},"holdAction":{"to":"next"}}"#)
        }
    }

    // The release gives a tap before the hold time, and nothing after it or outside the tile.
    @Test func outcomeRules() {
        #expect(ButtonWidget.outcome(heldPastHoldTime: false, endedInside: true) == .tap)
        #expect(ButtonWidget.outcome(heldPastHoldTime: true, endedInside: true) == .none)
        #expect(ButtonWidget.outcome(heldPastHoldTime: false, endedInside: false) == .none)
    }

    // The hold time is reached at 0.5 s and not before.
    @Test func holdReachedAtHoldTime() {
        #expect(!ButtonWidget.holdReached(pressSeconds: 0.49))
        #expect(ButtonWidget.holdReached(pressSeconds: 0.5))
    }

    // A keystroke that only a holdAction holds makes the layout need the Accessibility permission.
    @Test func needsAccessibilityFromHoldAction() throws {
        let widget = #"{"id":"a","type":"t.any","frame":[0,0,2,2],"config":{"action":{"kind":"page","to":"next"},"holdAction":{"kind":"keystroke","keys":"cmd+l"}}}"#
        let text = #"{"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"p","widgets":[\#(widget)]}]}"#
        let layout = try LayoutLoader.load(Data(text.utf8), sizeRule: { _ in .any }).get()
        #expect(layout.needsAccessibility)
    }
}

// A compact icon leaves space for the label and the tile edges.
@Test func compactButtonSize() {
    let size = GridSize(columns: 1, rows: 1)
    #expect(ButtonWidget.appIconSide(size: size, hasLabel: false) <= 64)
    #expect(ButtonWidget.appIconSide(size: size, hasLabel: true) <= 44)
    #expect(ButtonWidget.contentScale(size) < 0.6)
}
