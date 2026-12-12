import Foundation
import Testing
@testable import EdgeCore

private let defaultHome = URL(filePath: "/Users/me/Library/Application Support/EdgeDashboard", directoryHint: .isDirectory)

private func path(_ url: URL) -> String {
    url.path(percentEncoded: false)
}

@Suite struct EdgeHomeTests {
    // Checks that no variable gives the default folder, not in private mode.
    @Test func unsetGivesDefault() throws {
        let home = try EdgePaths.home(environment: ["EDGE_SOCKET": "/x"], defaultDirectory: defaultHome).get()
        #expect(home == EdgePaths.Home(directory: defaultHome, isPrivate: false))
    }

    // Checks that an absolute path gives private mode with that folder, with `.` and `..` removed.
    @Test func absolutePathGivesPrivateHome() throws {
        let home = try EdgePaths.home(environment: ["EDGE_DASHBOARD_HOME": "/tmp/a/./b/../c"], defaultDirectory: defaultHome).get()
        #expect(home.isPrivate)
        #expect(path(home.directory.appending(path: "x")) == "/tmp/a/c/x")
        // A slash at the end gives the same folder.
        let slash = try EdgePaths.home(environment: ["EDGE_DASHBOARD_HOME": "/tmp/a/c/"], defaultDirectory: defaultHome).get()
        #expect(path(slash.directory) == path(home.directory))
    }

    // Checks that an empty, relative or default value is an error, and never the default folder.
    @Test func badValuesAreErrors() {
        func error(_ value: String) -> EdgePaths.HomeError? {
            if case .failure(let error) = EdgePaths.home(environment: ["EDGE_DASHBOARD_HOME": value], defaultDirectory: defaultHome) {
                return error
            }
            return nil
        }
        #expect(error("") == .empty)
        #expect(error("relative") == .notAbsolute)
        #expect(error("~/edge") == .notAbsolute)
        #expect(error(" /tmp/x") == .notAbsolute)
        #expect(error(path(defaultHome)) == .sameAsDefault)
        #expect(error("/Users/me/Library/Application Support/EdgeDashboard/") == .sameAsDefault)
        #expect(error("/Users/me/Library/Application Support/x/../EdgeDashboard") == .sameAsDefault)
    }

    // Checks that each error message is a fixed text with no part of the value.
    @Test func messagesAreFixed() {
        #expect(EdgePaths.HomeError.empty.message == "EDGE_DASHBOARD_HOME is set but empty")
        #expect(EdgePaths.HomeError.notAbsolute.message == "EDGE_DASHBOARD_HOME is not an absolute path")
        #expect(EdgePaths.HomeError.sameAsDefault.message == "EDGE_DASHBOARD_HOME names the default config folder")
    }
}

@Suite struct SocketPathTests {
    // Checks that a short home gives edge.sock in the home.
    @Test func shortHomeUsesHome() {
        #expect(EdgePaths.socketPath(home: defaultHome, shortFolder: "/var/t/") == path(defaultHome) + "edge.sock")
        let home = URL(filePath: "/tmp/h", directoryHint: .isDirectory)
        #expect(EdgePaths.socketPath(home: home, shortFolder: "/var/t/") == "/tmp/h/edge.sock")
    }

    // Checks that the longest path that fits stays in the home, and one more byte moves it.
    @Test func limitIsOneHundredThreeBytes() {
        // "/" + name + "/edge.sock" is 103 bytes for a name of 92 bytes.
        let fits = URL(filePath: "/" + String(repeating: "a", count: 92), directoryHint: .isDirectory)
        #expect(EdgePaths.socketPath(home: fits, shortFolder: "/s").utf8.count == 103)
        #expect(EdgePaths.socketPath(home: fits, shortFolder: "/s").hasPrefix("/aaa"))
        let over = URL(filePath: "/" + String(repeating: "a", count: 93), directoryHint: .isDirectory)
        #expect(EdgePaths.socketPath(home: over, shortFolder: "/s").hasPrefix("/s/edge-"))
    }

    // Checks that a long home gives a short path in the short folder, the same each time and different for another home.
    @Test func longHomeUsesShortFolder() {
        let long = URL(filePath: "/var/folders/ab/cd/T/" + String(repeating: "x", count: 200), directoryHint: .isDirectory)
        let other = URL(filePath: "/var/folders/ab/cd/T/" + String(repeating: "y", count: 200), directoryHint: .isDirectory)
        let shortFolder = "/var/folders/ab/abcdefghijklmnopqrstuvwxyz0000gn/T/"
        let socket = EdgePaths.socketPath(home: long, shortFolder: shortFolder)
        #expect(socket.hasPrefix(shortFolder + "edge-"))
        #expect(socket.hasSuffix(".sock"))
        #expect(socket.utf8.count <= EdgePaths.maxSocketPathBytes)
        #expect(socket.utf8.count == shortFolder.utf8.count + "edge-".count + 16 + ".sock".count)
        #expect(EdgePaths.socketPath(home: long, shortFolder: shortFolder) == socket)
        #expect(EdgePaths.socketPath(home: other, shortFolder: shortFolder) != socket)
        // A short folder with no slash at the end gives the same path.
        #expect(EdgePaths.socketPath(home: long, shortFolder: String(shortFolder.dropLast())) == socket)
    }

    // Checks that with no short folder the long path stays; the socket server then refuses it.
    @Test func noShortFolderKeepsLongPath() {
        let long = URL(filePath: "/" + String(repeating: "x", count: 200), directoryHint: .isDirectory)
        #expect(EdgePaths.socketPath(home: long, shortFolder: nil) == "/" + String(repeating: "x", count: 200) + "/edge.sock")
        #expect(EdgePaths.socketPath(home: long, shortFolder: "") == "/" + String(repeating: "x", count: 200) + "/edge.sock")
    }

    // Checks the hash: a known FNV-1a value with 16 hex digits.
    @Test func hashIsStable() {
        #expect(EdgePaths.fnv1a("") == "cbf29ce484222325")
        #expect(EdgePaths.fnv1a("a") == "af63dc4c8601ec8c")
    }

    // Checks that the temporary folder of the user is short enough for the fallback.
    @Test func userTemporaryFolderIsShort() throws {
        let folder = try #require(EdgePaths.userTemporaryFolder)
        #expect(folder.hasPrefix("/"))
        #expect(folder.utf8.count + "/edge-".count + 16 + ".sock".count <= EdgePaths.maxSocketPathBytes)
    }
}

@Suite struct LaunchModeTests {
    // Checks that the normal mode keeps all parts on, and the saved setting decides the simulator.
    @Test func normalMode() throws {
        let mode = try LaunchMode.resolve(environment: ["EDGE_DASHBOARD_SIMULATOR": "1"], defaultHome: defaultHome).get()
        #expect(mode == LaunchMode(home: defaultHome, isPrivate: false, simulator: .savedSetting))
        #expect(mode.makesPanel)
        #expect(mode.makesStatusItem)
        #expect(mode.managesLoginItem)
        #expect(mode.usesSavedSettings)
        #expect(mode.mayAskForPermission)
        #expect(mode.pollsNowPlaying)
        #expect(mode.fetchesWeather)
        #expect(mode.readsCalendar)
        #expect(mode.sendsNotifications)
        #expect(mode.actsOnSession)
        #expect(mode.loadsWebPages)
        #expect(mode.usesTouchDevice)
        #expect(mode.controlsVolume)
        #expect(mode.controlsEdgeBrightness)
        #expect(!mode.quitsWhenHomeUnusable)
    }

    // Checks that private mode turns off the panel, the menu bar item, the login item, the settings, prompts and the poll.
    @Test func privateMode() throws {
        let mode = try LaunchMode.resolve(environment: ["EDGE_DASHBOARD_HOME": "/tmp/h"], defaultHome: defaultHome).get()
        #expect(mode.isPrivate)
        #expect(path(mode.home) == "/tmp/h/")
        #expect(mode.simulator == .hidden)
        #expect(!mode.makesPanel)
        #expect(!mode.makesStatusItem)
        #expect(!mode.managesLoginItem)
        #expect(!mode.usesSavedSettings)
        #expect(!mode.mayAskForPermission)
        #expect(!mode.pollsNowPlaying)
        // Private mode makes no network request.
        #expect(!mode.fetchesWeather)
        // Private mode does not start the calendar service, so it shows no Calendar prompt.
        #expect(!mode.readsCalendar)
        // Private mode sends no notification, so it shows no notification prompt.
        #expect(!mode.sendsNotifications)
        // No action and no tap acts on the owner's session, no page loads, and a bad home stops the app.
        #expect(!mode.actsOnSession)
        #expect(!mode.loadsWebPages)
        // Private mode never opens the touch device.
        #expect(!mode.usesTouchDevice)
        // Private mode has no volume or brightness control.
        #expect(!mode.controlsVolume)
        #expect(!mode.controlsEdgeBrightness)
        #expect(mode.quitsWhenHomeUnusable)
    }

    // Checks that only the value 1 shows the simulator in private mode, and the panel stays off.
    @Test func privateSimulator() throws {
        func simulator(_ value: String) throws -> LaunchMode.SimulatorStart {
            try LaunchMode.resolve(
                environment: ["EDGE_DASHBOARD_HOME": "/tmp/h", "EDGE_DASHBOARD_SIMULATOR": value], defaultHome: defaultHome
            ).get().simulator
        }
        #expect(try simulator("1") == .shown)
        #expect(try simulator("0") == .hidden)
        #expect(try simulator("yes") == .hidden)
        #expect(try simulator("") == .hidden)
        let shown = try LaunchMode.resolve(
            environment: ["EDGE_DASHBOARD_HOME": "/tmp/h", "EDGE_DASHBOARD_SIMULATOR": "1"], defaultHome: defaultHome).get()
        #expect(!shown.makesPanel)
        #expect(!shown.makesStatusItem)
    }

    // Checks that a bad home is an error for the app too.
    @Test func badHomeIsError() {
        #expect(LaunchMode.resolve(environment: ["EDGE_DASHBOARD_HOME": ""], defaultHome: defaultHome) == .failure(.empty))
        #expect(LaunchMode.resolve(environment: ["EDGE_DASHBOARD_HOME": "h"], defaultHome: defaultHome) == .failure(.notAbsolute))
    }
}

@Suite struct LayoutProblemTests {
    private func widget(_ id: String, problem: WidgetProblem? = nil) -> PlacedWidget {
        PlacedWidget(spec: WidgetSpec(id: id, type: "t", frame: GridFrame(x: 0, y: 0, w: 1, h: 1)), problem: problem)
    }

    // Checks that each widget problem gives its fixed code, with the widget id and the page index.
    @Test func widgetProblemsGiveCodes() {
        let layout = ValidatedLayout(grid: GridSize(columns: 4, rows: 2), pages: [
            ValidatedPage(name: "A", widgets: [widget("ok"), widget("size", problem: .unsupportedSize)]),
            ValidatedPage(name: "B", widgets: [
                widget("type", problem: .unknownType("x")), widget("out", problem: .outOfBounds),
                widget("over", problem: .overlaps("ok")), widget("config"),
            ]),
        ])
        let list = LayoutProblem.list(layout: layout, error: nil) { placed in
            placed.spec.id == "config" ? .badConfig("text from the file") : placed.problem
        }
        #expect(list == [
            LayoutProblem(code: .unsupportedSize, widgetID: "size", page: 0),
            LayoutProblem(code: .unknownType, widgetID: "type", page: 1),
            LayoutProblem(code: .outOfBounds, widgetID: "out", page: 1),
            LayoutProblem(code: .overlap, widgetID: "over", page: 1),
            LayoutProblem(code: .badConfig, widgetID: "config", page: 1),
        ])
    }

    // Checks that a layout with no problem gives an empty list.
    @Test func cleanLayoutGivesNoProblems() {
        let layout = ValidatedLayout(grid: GridSize(columns: 4, rows: 2), pages: [ValidatedPage(name: "A", widgets: [widget("a")])])
        #expect(LayoutProblem.list(layout: layout, error: nil) { $0.problem }.isEmpty)
    }

    // Checks that a file error is the only problem, also with an older good layout, and that no layout is not-loaded.
    @Test func fileErrorAndNotLoaded() {
        let old = ValidatedLayout(grid: GridSize(columns: 1, rows: 1), pages: [
            ValidatedPage(name: "A", widgets: [widget("a", problem: .outOfBounds)]),
        ])
        #expect(LayoutProblem.list(layout: old, error: .unparseable("quoted text")) { $0.problem }
            == [LayoutProblem(code: .fileNotValid)])
        #expect(LayoutProblem.list(layout: nil, error: nil) { $0.problem } == [LayoutProblem(code: .notLoaded)])
        let cases: [(LayoutFileError, LayoutProblem)] = [
            (.unreadable("r"), LayoutProblem(code: .fileUnreadable)),
            (.unsupportedVersion(9), LayoutProblem(code: .fileUnsupportedVersion)),
            (.invalidGrid, LayoutProblem(code: .fileInvalidGrid)),
            (.noPages, LayoutProblem(code: .fileNoPages)),
            (.duplicateID("d"), LayoutProblem(code: .fileDuplicateID, widgetID: "d")),
        ]
        for (error, problem) in cases {
            #expect(LayoutProblem.problem(for: error) == problem)
        }
    }

    // Checks the edgectl line, and that each character outside printable ASCII becomes a question mark.
    @Test func lines() {
        #expect(LayoutProblem(code: .overlap, widgetID: "w", page: 2).line == "w\t2\toverlap")
        #expect(LayoutProblem(code: .notLoaded).line == "-\t-\tnot-loaded")
        #expect(LayoutProblem(code: .more).line == "-\t-\tmore")
        #expect(LayoutProblem(code: .badConfig, widgetID: "a\tb\nc\u{1B}", page: 0).line == "a?b?c?\t0\tbad-config")
        #expect(LayoutProblem(code: .overlap, widgetID: "é\u{7F}\u{9B}\u{202E}x~ ", page: 0).line == "????x~ \t0\toverlap")
    }

    // Checks that a list above the limit is cut at 500 problems with one last more entry.
    @Test func longListIsCut() {
        let widgets = (0..<600).map { widget("w\($0)", problem: .unsupportedSize) }
        let layout = ValidatedLayout(grid: GridSize(columns: 1, rows: 1), pages: [ValidatedPage(name: "A", widgets: widgets)])
        let list = LayoutProblem.list(layout: layout, error: nil) { $0.problem }
        #expect(list.count == LayoutProblem.maxCount + 1)
        #expect(list[LayoutProblem.maxCount - 1] == LayoutProblem(code: .unsupportedSize, widgetID: "w499", page: 0))
        #expect(list.last == LayoutProblem(code: .more))
        // A list at the limit has no more entry.
        let exact = ValidatedLayout(grid: GridSize(columns: 1, rows: 1), pages: [
            ValidatedPage(name: "A", widgets: Array(widgets.prefix(LayoutProblem.maxCount))),
        ])
        #expect(LayoutProblem.list(layout: exact, error: nil) { $0.problem }.last?.code == .unsupportedSize)
    }

    // Checks that a long id is cut on a character boundary and ends with three dots.
    @Test func longIDIsCut() {
        let id = String(repeating: "é", count: 300)
        let cut = LayoutProblem.shortID(id)
        #expect(cut.utf8.count <= LayoutProblem.maxIDBytes)
        #expect(cut == String(repeating: "é", count: 126) + "...")
        #expect(LayoutProblem.shortID("short") == "short")
        #expect(LayoutProblem.list(layout: nil, error: .duplicateID(id)) { $0.problem } == [
            LayoutProblem(code: .fileDuplicateID, widgetID: cut),
        ])
    }

    // Checks that the reply for the worst list stays below the line limit: 500 long ids that JSON must escape.
    @Test func worstReplyFitsInOneLine() {
        let id = String(repeating: "\u{1}", count: 5000)
        let widgets = (0..<2000).map { _ in widget(id, problem: .overlaps(id)) }
        let layout = ValidatedLayout(grid: GridSize(columns: 1, rows: 1), pages: [ValidatedPage(name: "A", widgets: widgets)])
        let list = LayoutProblem.list(layout: layout, error: nil) { $0.problem }
        let line = WireCodec.encode(.problems(list), id: .number(1))
        #expect(line.count < EdgeProtocol.maxLineBytes)
    }
}

@Suite struct SimulatorStartRuleTests {
    // Checks that the simulator opens at start only with the setting on and no panel target.
    @Test func opensOnlyWithSettingOnAndNoTarget() {
        #expect(LaunchMode.showsSimulatorAtStart(savedSetting: true, hasPanelTarget: false))
        #expect(!LaunchMode.showsSimulatorAtStart(savedSetting: true, hasPanelTarget: true))
        #expect(!LaunchMode.showsSimulatorAtStart(savedSetting: false, hasPanelTarget: false))
        #expect(!LaunchMode.showsSimulatorAtStart(savedSetting: false, hasPanelTarget: true))
    }
}
