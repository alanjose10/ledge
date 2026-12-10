# Milestone 1: Sticky Grid — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An agent app that pins a widget grid from `layout.json` to a selected display or a simulator window, with a clock widget and a button widget.

**Architecture:** One Swift package. `EdgeCore` holds pure models and rules (JSON value, layout, validation, actions, geometry, display choice). `EdgeServices` holds the layout store and the action runner. `EdgeWidgets` holds the registry, the dashboard model, the grid view and the two widgets. `EdgeShell` is the AppKit executable: panel, simulator, display handling, menu bar item. All logic that has tests is in the libraries; `EdgeShell` is thin.

**Tech Stack:** Swift 6.4 toolchain, Swift 6 language mode, SwiftUI, AppKit, Swift Testing (`import Testing`), `make` plus one shell script. No third-party packages.

**Spec:** `docs/edge-dashboard/specs/design.md` on the branch `alan/design-docs` (worktree `.worktrees/design-docs`). Section numbers below refer to it.

**Code location:** the repository root, on the branch `alan/m1-sticky-grid` made from the default branch. This plan and the spec stay on `alan/design-docs`; the code branch never carries them.

## Global Constraints

- Swift tools version 6.0, language mode Swift 6, platform `.macOS(.v15)`.
- No third-party dependencies.
- Bundle identifier and log subsystem: `io.github.alanjose10.EdgeDashboard`.
- Config folder: `~/Library/Application Support/EdgeDashboard/`, mode `0700`. Layout file: `layout.json` in that folder.
- `EdgeCore` imports Foundation and CoreGraphics only. No AppKit, no SwiftUI.
- Each public struct has a public memberwise `init` with the property names as labels, also where an Interfaces block does not show it. Other targets and the tests make these values directly.
- A widget never uses a fixed pixel size. All sizes are multiples of `GridMetrics.unit` (§6.4).
- A widget works with tap only. No hover, no right click, no keyboard (§3).
- The panel never becomes key (§6.1).
- No input from a file can stop the app. A fault becomes an error tile, a menu bar error or a log entry (§12).
- Logs use `os.Logger`. They contain causes and identifiers, never config values above the debug level (§12).
- Code comments are only for a reason that is not obvious. Prose in comments, the README and commit messages uses short sentences in the active voice.
- Commit messages are imperative sentences without a prefix, for example `Add the layout validator`. No co-author lines.
- Milestone 1 uses an ad-hoc signature (`codesign -s -`). It needs no macOS permission. The stable identity of §5.2 becomes necessary in milestone 2.
- Not in milestone 1: `StateStore`, the socket, `edgectl`, the `keystroke`, `shortcut`, `shell`, `media` and `multi` executors, the generic topic widgets, `core.now-playing`, `claude.sessions`, `core.web`, start at login.

## Review Focus

The spec implies these conditions. Each has a test or a manual check in the task that owns the code.

1. `layout.json` is empty or half written at the moment of a save. The app keeps the last good layout and shows the error. (Task 6)
2. `layout.json` is deleted while the app runs. The app keeps the last good layout and shows the error; it does not write the default file again. (Task 6)
3. A frame has a zero, negative or very large number. The widget becomes an error tile; no arithmetic trap occurs. (Task 3)
4. A `page` action names a page that does not exist, or two pages have the same name. The action fails with an error; with equal names the first page wins. (Task 7)
5. The target display goes away while the panel shows. The panel closes without a fault and comes back on replug. (Task 9, manual)

## File Structure

```
Package.swift
Makefile
README.md
.gitignore
scripts/make-app.sh
Resources/Info.plist
Sources/EdgeCore/
  JSONValue.swift          JSON value type and typed decode
  Layout.swift             LayoutFile, GridSpec, PageSpec, WidgetSpec, GridFrame, GridSize, SizeRule
  LayoutValidator.swift    file errors, widget problems, ValidatedLayout
  Action.swift             Action, PageTarget, ActionOrigin, ActionError, ActionDispatching, PageSwitching
  GridGeometry.swift       32:9 canvas, GridMetrics, cell rectangles
  DisplayPicker.swift      DisplayInfo and the target display rule
  DefaultLayout.swift      the default layout JSON text
Sources/EdgeServices/
  ActionRunner.swift       origin rule and dispatch to executors
  SystemExecutors.swift    NSWorkspace executor
  LayoutStore.swift        config folder, first start, load, watch, last good layout
  EdgeLog.swift            Logger categories
Sources/EdgeWidgets/
  WidgetRegistry.swift     WidgetDescriptor, WidgetContext, BuiltInWidget, registry
  DashboardModel.swift     current layout, current page, layout error
  GridView.swift           canvas, page, widget placement, ErrorTile
  ClockWidget.swift        core.clock
  ButtonWidget.swift       core.button
  BuiltIns.swift           registerBuiltIns(_:)
Sources/EdgeShell/
  main.swift               NSApplication start
  AppDelegate.swift        wiring
  DashboardPanel.swift     panel and hosting view
  SimulatorWindow.swift    simulator
  DisplayManager.swift     screen list, target choice, attach and detach
  StatusItemController.swift  menu bar item
Tests/EdgeCoreTests/…  Tests/EdgeServicesTests/…  Tests/EdgeWidgetsTests/…
```

Run all tests with `swift test`. Run one suite with `swift test --filter <SuiteName>`.

---

### Task 1: Package and `JSONValue`

**Files:**
- Create: `Package.swift`, `.gitignore` (`.build/`, `build/`, `.swiftpm/`, `.worktrees/`, `TASKS.md`), `Sources/EdgeCore/JSONValue.swift`
- Create: one placeholder source file in each of `Sources/EdgeServices`, `Sources/EdgeWidgets`, and `Sources/EdgeShell/main.swift`, so the package builds
- Test: `Tests/EdgeCoreTests/JSONValueTests.swift`

**Interfaces — produces:**

```swift
// Package targets: EdgeCore; EdgeServices -> EdgeCore; EdgeWidgets -> EdgeCore;
// EdgeShell (executable) -> all three; test targets EdgeCoreTests, EdgeServicesTests, EdgeWidgetsTests.

public enum JSONValue: Sendable, Hashable, Codable {
    case null, bool(Bool), number(Double), string(String)
    case array([JSONValue]), object([String: JSONValue])
    public static let emptyObject: JSONValue            // .object([:])
    public func decode<T: Decodable>(_ type: T.Type) throws -> T   // encode self, decode as T
    public subscript(key: String) -> JSONValue? { get }           // nil when self is not an object
}
```

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct JSONValueTests {
    @Test func roundTripsAllCases() throws {
        let text = #"{"a":null,"b":true,"c":1.5,"d":"x","e":[1,"y"],"f":{"g":2}}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value["c"] == .number(1.5))
        #expect(value["e"] == .array([.number(1), .string("y")]))
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(again == value)
    }
    @Test func decodesTypedValue() throws {
        struct P: Decodable, Equatable { var name: String; var n: Int }
        let v = JSONValue.object(["name": .string("a"), "n": .number(3)])
        #expect(try v.decode(P.self) == P(name: "a", n: 3))
    }
    @Test func boolIsNotNumber() throws {
        let v = try JSONDecoder().decode(JSONValue.self, from: Data("true".utf8))
        #expect(v == .bool(true))
    }
}
```

- [ ] **Step 2: Run `swift test --filter JSONValueTests`.** Expected: a build failure, `JSONValue` is not defined.
- [ ] **Step 3: Write `Package.swift` and `JSONValue`.** Decode order in `init(from:)`: null, bool, number, string, array, object. This order keeps `true` from a decode as a number.
- [ ] **Step 4: Run `swift test --filter JSONValueTests`.** Expected: 3 tests pass. Run `swift build`. Expected: success.
- [ ] **Step 5: Commit** with the message `Add the package and JSONValue`.

---

### Task 2: Layout model

**Files:**
- Create: `Sources/EdgeCore/Layout.swift`
- Test: `Tests/EdgeCoreTests/LayoutDecodeTests.swift`

**Interfaces — consumes:** `JSONValue`. **Produces:**

```swift
public struct GridSize: Sendable, Hashable { public var columns: Int; public var rows: Int }
public struct GridFrame: Sendable, Hashable, Codable {     // JSON form: [x, y, w, h]
    public var x: Int, y: Int, w: Int, h: Int
    public var size: GridSize { get }
}
public enum SizeRule: Sendable {
    case any, fixed([GridSize]), atLeast(GridSize)
    public func allows(_ size: GridSize) -> Bool
}
public struct WidgetSpec: Sendable, Hashable, Codable {
    public var id: String; public var type: String; public var frame: GridFrame
    public var config: JSONValue                           // .emptyObject when the key is absent
}
public struct PageSpec: Sendable, Hashable, Codable { public var name: String; public var widgets: [WidgetSpec] }
public struct GridSpec: Sendable, Hashable, Codable { public var columns: Int; public var rows: Int }
public struct LayoutFile: Sendable, Hashable, Codable {
    public var version: Int; public var grid: GridSpec; public var pages: [PageSpec]
    public static let currentVersion = 1
}
```

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct LayoutDecodeTests {
    @Test func decodesSpecExample() throws {
        // Use the JSON of spec §7.2 verbatim as `specExample`.
        let file = try JSONDecoder().decode(LayoutFile.self, from: Data(specExample.utf8))
        #expect(file.version == 1)
        #expect(file.grid == GridSpec(columns: 16, rows: 4))
        #expect(file.pages[0].name == "Work")
        #expect(file.pages[0].widgets[0].frame == GridFrame(x: 0, y: 0, w: 3, h: 2))
        #expect(file.pages[0].widgets[0].config == .emptyObject)          // no "config" key
        #expect(file.pages[0].widgets[3].config["label"] == .string("Build"))
    }
    @Test func frameNeedsFourIntegers() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(GridFrame.self, from: Data("[0,0,3]".utf8))
        }
    }
    @Test func sizeRules() {
        #expect(SizeRule.any.allows(GridSize(columns: 9, rows: 9)))
        #expect(SizeRule.fixed([GridSize(columns: 1, rows: 1)]).allows(GridSize(columns: 2, rows: 1)) == false)
        #expect(SizeRule.atLeast(GridSize(columns: 3, rows: 2)).allows(GridSize(columns: 3, rows: 4)))
        #expect(SizeRule.atLeast(GridSize(columns: 3, rows: 2)).allows(GridSize(columns: 4, rows: 1)) == false)
    }
}
```

- [ ] **Step 2: Run `swift test --filter LayoutDecodeTests`.** Expected: a build failure.
- [ ] **Step 3: Write the types.** `GridFrame` uses an unkeyed container and throws `DecodingError.dataCorrupted` unless the array has exactly 4 integers. `WidgetSpec.init(from:)` uses `decodeIfPresent` for `config`.
- [ ] **Step 4: Run the suite.** Expected: 3 tests pass.
- [ ] **Step 5: Commit** with the message `Add the layout model`.

---

### Task 3: Layout validation

**Files:**
- Create: `Sources/EdgeCore/LayoutValidator.swift`
- Test: `Tests/EdgeCoreTests/LayoutValidatorTests.swift`

**Interfaces — consumes:** Task 2 types. **Produces:**

```swift
public enum LayoutFileError: Error, Sendable, Equatable {
    case unreadable(String)            // the file cannot be read, or is absent
    case unparseable(String)           // JSON or shape error; the text is for the menu bar
    case unsupportedVersion(Int)
    case invalidGrid
    case noPages
    case duplicateID(String)
    public var message: String { get } // one short sentence for the menu bar item
}
public enum WidgetProblem: Sendable, Hashable {
    case unknownType(String), outOfBounds, unsupportedSize, overlaps(String), badConfig(String)
    public var message: String { get }
}
public struct PlacedWidget: Sendable, Hashable { public var spec: WidgetSpec; public var problem: WidgetProblem? }
public struct ValidatedPage: Sendable, Equatable { public var name: String; public var widgets: [PlacedWidget] }
public struct ValidatedLayout: Sendable, Equatable { public var grid: GridSize; public var pages: [ValidatedPage] }

public enum LayoutLoader {
    /// `sizeRule` returns nil for a type that is not registered.
    public static func load(_ data: Data, sizeRule: (String) -> SizeRule?) -> Result<ValidatedLayout, LayoutFileError>
}
```

Rules, from §7.3. File errors, in this order: parse, version ≠ 1, a grid dimension below 1, zero pages, the first duplicate `id` in the full file. Widget problems, the first that applies in this order: unknown type; out of bounds (`w < 1`, `h < 1`, `x < 0`, `y < 0`, `x + w > columns`, `y + h > rows`); unsupported size; overlap with an earlier widget on the same page that has no out-of-bounds problem. `badConfig` is set later by the registry (Task 7), not here.

- [ ] **Step 1: Write the failing tests.** Use a helper `layout(_ widgets: String, grid: String = #"{"columns":16,"rows":4}"#) -> Data` that wraps widget JSON in one page, and `rules: (String) -> SizeRule?` that returns `.any` for `"t.any"`, `.fixed([1×1])` for `"t.one"`, and `nil` for all other types.

```swift
@Suite struct LayoutValidatorTests {
    @Test func fileErrors() {
        // fileError(_ text: String) -> LayoutFileError? returns the failure, or nil on success
        if case .unparseable = fileError("not json") {} else { Issue.record("expected .unparseable") }
        #expect(fileError(#"{"version":2,"grid":{"columns":16,"rows":4},"pages":[{"name":"a","widgets":[]}]}"#) == .unsupportedVersion(2))
        #expect(fileError(#"{"version":1,"grid":{"columns":0,"rows":4},"pages":[{"name":"a","widgets":[]}]}"#) == .invalidGrid)
        #expect(fileError(#"{"version":1,"grid":{"columns":16,"rows":4},"pages":[]}"#) == .noPages)
        // two widgets with id "a" on two different pages -> .duplicateID("a")
    }
    @Test func emptyDataIsUnparseable() { /* Data() -> .unparseable */ }
    @Test func widgetProblems() throws {
        // one page: a t.any [0,0,2,2] ok; b nope.type -> .unknownType("nope.type");
        // c t.any [15,0,2,1] -> .outOfBounds; d t.one [4,0,2,1] -> .unsupportedSize;
        // e t.any [1,1,2,2] -> .overlaps("a"); f t.any [6,0,1,1] ok
        // expect problems == [nil, .unknownType("nope.type"), .outOfBounds, .unsupportedSize, .overlaps("a"), nil]
    }
    @Test func hostileFrames() throws {
        // [0,0,0,1], [0,0,-1,1], [-1,0,1,1], [9223372036854775807,0,1,1], [1,0,9223372036854775807,1]
        // each -> .outOfBounds, and no trap
    }
    @Test func outOfBoundsWidgetDoesNotBlockOthers() throws {
        // a t.any [14,0,4,1] (out of bounds), b t.any [15,0,1,1] -> b has no problem
    }
    @Test func sameFrameOnDifferentPagesIsFine() throws { /* no overlap across pages */ }
}
```

- [ ] **Step 2: Run `swift test --filter LayoutValidatorTests`.** Expected: a build failure.
- [ ] **Step 3: Write `LayoutLoader.load`.** Use `addingReportingOverflow` for `x + w` and `y + h`; an overflow is out of bounds. `unparseable` carries a short text from the `DecodingError` (the coding path and the description).
- [ ] **Step 4: Run the suite.** Expected: 6 tests pass.
- [ ] **Step 5: Commit** with the message `Add the layout validator`.

---

### Task 4: Action model and `ActionRunner`

**Files:**
- Create: `Sources/EdgeCore/Action.swift`, `Sources/EdgeServices/ActionRunner.swift`, `Sources/EdgeServices/SystemExecutors.swift`, `Sources/EdgeServices/EdgeLog.swift`
- Test: `Tests/EdgeCoreTests/ActionDecodeTests.swift`, `Tests/EdgeServicesTests/ActionRunnerTests.swift`

**Interfaces — produces:**

```swift
// EdgeCore
public enum PageTarget: Sendable, Hashable { case name(String), index(Int), next, previous }
public enum Action: Sendable, Hashable, Decodable {     // manual init(from:); no Encodable
    case openApp(bundleID: String?, path: String?)     // {"kind":"open-app","bundleId":…} or "path"
    case openURL(URL)                                  // {"kind":"open-url","url":…}
    case page(PageTarget)                              // {"kind":"page","name":…} | "index": n | "to":"next"|"previous"
    case unsupported(kind: String)                     // a kind that this build has no executor for
    public var kind: String { get }
}
public enum ActionOrigin: Sendable { case layout, socket }
public enum ActionError: Error, Sendable, Equatable {
    case forbidden(kind: String), unsupported(kind: String), failed(String)
}
public protocol ActionDispatching: Sendable {          // what a widget gets; the origin is fixed to .layout
    func run(_ action: Action) async -> Result<Void, ActionError>
}
@MainActor public protocol PageSwitching: AnyObject {
    func switchPage(_ target: PageTarget) throws       // throws ActionError.failed for an unknown page
}

// EdgeServices
public protocol WorkspaceOpening: Sendable {
    func openApp(bundleID: String?, path: String?) async throws
    func openURL(_ url: URL) async throws
}
public struct SystemWorkspace: WorkspaceOpening { public init() }     // NSWorkspace
public final class ActionRunner: Sendable {
    public init(workspace: any WorkspaceOpening, pages: @escaping @MainActor @Sendable () -> (any PageSwitching)?)
    public func run(_ action: Action, origin: ActionOrigin) async -> Result<Void, ActionError>
    public func dispatcher(origin: ActionOrigin) -> any ActionDispatching
}
public enum EdgeLog {   // Logger(subsystem: "io.github.alanjose10.EdgeDashboard", category: …)
    public static let layout, action, display: Logger
}
```

Rules. The origin rule of §9.3: from `.socket`, only `page` runs (and `media` when it exists); all other kinds give `.forbidden(kind:)`. `open-url` decode accepts each URL that has a scheme, for example `https://…`, `file:///…` or `obsidian://…`; a text with no scheme makes a decode error. `open-app` needs `bundleId` or `path`; neither makes a decode error. A known kind of §9.2 that milestone 1 does not build (`keystroke`, `shortcut`, `shell`, `media`, `multi`) and any unknown kind decode to `.unsupported(kind:)`, so a layout from a later version still loads. `run` logs the kind and the cause of a failure, never the fields.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ActionDecodeTests {
    @Test func decodesKinds() throws {
        #expect(try decode(#"{"kind":"open-app","bundleId":"com.apple.Safari"}"#) == .openApp(bundleID: "com.apple.Safari", path: nil))
        #expect(try decode(#"{"kind":"open-url","url":"https://example.com"}"#) == .openURL(URL(string: "https://example.com")!))
        #expect(try decode(#"{"kind":"open-url","url":"obsidian://open?vault=a"}"#) == .openURL(URL(string: "obsidian://open?vault=a")!))
        #expect(try decode(#"{"kind":"page","name":"Work"}"#) == .page(.name("Work")))
        #expect(try decode(#"{"kind":"page","index":1}"#) == .page(.index(1)))
        #expect(try decode(#"{"kind":"page","to":"next"}"#) == .page(.next))
        #expect(try decode(#"{"kind":"keystroke","keys":"cmd+b"}"#) == .unsupported(kind: "keystroke"))
        #expect(try decode(#"{"kind":"warp"}"#) == .unsupported(kind: "warp"))
    }
    @Test func rejectsBadFields() {
        // each throws DecodingError: {"kind":"open-app"}, {"kind":"open-url","url":"no scheme here"},
        // {"kind":"open-url","url":""}, {"kind":"page"}, {"url":"https://example.com"} (no kind)
    }
}

@Suite struct ActionRunnerTests {
    // FakeWorkspace records calls and can throw. FakePages records targets.
    // Result<Void, ActionError> is not Equatable; use `if case` or a helper `failure(_:) -> ActionError?`.
    @Test func layoutOriginRunsOpenURL() async { /* result success; fake got the URL */ }
    @Test func socketOriginIsLimitedToPage() async {
        // .openURL from .socket -> .failure(.forbidden(kind: "open-url")), the fake got no call
        // .page(.next) from .socket -> success
    }
    @Test func unsupportedKindFails() async { /* .failure(.unsupported(kind: "keystroke")) */ }
    @Test func executorErrorBecomesFailed() async { /* fake throws -> .failure(.failed(_)) */ }
    @Test func pageWithoutSwitcherFails() async { /* pages() returns nil -> .failure(.failed(_)) */ }
}
```

- [ ] **Step 2: Run `swift test --filter Action`.** Expected: a build failure.
- [ ] **Step 3: Write the types, the runner and `SystemWorkspace`.** `SystemWorkspace.openApp` uses `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)` and `openApplication(at:configuration:)`; it throws when the app is not found.
- [ ] **Step 4: Run `swift test --filter Action`.** Expected: 7 tests pass.
- [ ] **Step 5: Commit** with the message `Add the action model and the action runner`.

---

### Task 5: Grid geometry and display choice

**Files:**
- Create: `Sources/EdgeCore/GridGeometry.swift`, `Sources/EdgeCore/DisplayPicker.swift`
- Test: `Tests/EdgeCoreTests/GridGeometryTests.swift`, `Tests/EdgeCoreTests/DisplayPickerTests.swift`

**Interfaces — produces:**

```swift
public struct GridMetrics: Sendable, Equatable {
    public let canvas: CGRect      // the 32:9 canvas inside the container, origin top left
    public let cell: CGSize
    public let unit: CGFloat       // canvas.height / 720
    public init(container: CGSize, grid: GridSize)
    public func rect(for frame: GridFrame) -> CGRect   // in container coordinates, inset by 4 × unit on each side
}
public struct DisplayInfo: Sendable, Equatable {
    public var uuid: String; public var name: String; public var pixelSize: CGSize; public var isMain: Bool
}
public enum DisplayPicker {
    public static func pick(from displays: [DisplayInfo], savedUUID: String?) -> DisplayInfo?
}
```

Rules. The canvas is the largest 32:9 rectangle that fits in the container, in the center (§6.4). The inset of 4 × unit on each side gives the gap of 8 × unit between two widgets (§7.1). Display choice, in order (§6.2): the display with `savedUUID`, unless it is the main display (see `m1-deviations.md`, entry 1); a display that is not main and whose name contains `XENEON EDGE`, without regard to case; a display that is not main and whose pixel size is 2560×720; else `nil`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct GridGeometryTests {
    let grid = GridSize(columns: 16, rows: 4)
    @Test func nativeCanvas() {
        let m = GridMetrics(container: CGSize(width: 2560, height: 720), grid: grid)
        #expect(m.canvas == CGRect(x: 0, y: 0, width: 2560, height: 720))
        #expect(m.cell == CGSize(width: 160, height: 180)); #expect(m.unit == 1)
        #expect(m.rect(for: GridFrame(x: 3, y: 0, w: 5, h: 2)) == CGRect(x: 484, y: 4, width: 792, height: 352))
    }
    @Test func simulatorCanvas() {
        let m = GridMetrics(container: CGSize(width: 1280, height: 360), grid: grid)
        #expect(m.unit == 0.5); #expect(m.cell == CGSize(width: 80, height: 90))
    }
    @Test func letterboxOn16by9() {
        let m = GridMetrics(container: CGSize(width: 1920, height: 1080), grid: grid)
        #expect(m.canvas == CGRect(x: 0, y: 270, width: 1920, height: 540)); #expect(m.unit == 0.75)
    }
    @Test func pillarboxOnTallContainer() {
        let m = GridMetrics(container: CGSize(width: 720, height: 2560), grid: grid)
        #expect(m.canvas.width == 720); #expect(m.canvas.height == 202.5)
        #expect(m.canvas.midY == 1280)
    }
    @Test func zeroContainerGivesZeroMetrics() { /* CGSize.zero -> unit 0, no NaN, no trap */ }
}

@Suite struct DisplayPickerTests {
    // main = ("M", "Built-in", 3456×2234, main); edge = ("E", "XENEON EDGE", 2560×720); other = ("O", "DELL", 2560×1440)
    @Test func savedDisplayWins() { /* [main, edge, other], saved "O" -> other; saved "M" -> main */ }
    @Test func nameMatch() { /* [main, other, edge], nil -> edge; name "Corsair Xeneon Edge 14" also matches */ }
    @Test func sizeMatch() { /* ("S", "Unknown", 2560×720) -> S */ }
    @Test func neverMainAutomatically() { /* main named "XENEON EDGE" 2560×720, no saved -> nil */ }
    @Test func savedDisplayAbsentFallsThrough() { /* saved "gone", [main, edge] -> edge; [main, other] -> nil */ }
}
```

- [ ] **Step 2: Run `swift test --filter "GridGeometryTests|DisplayPickerTests"`.** Expected: a build failure.
- [ ] **Step 3: Write both files.**
- [ ] **Step 4: Run the suites.** Expected: 10 tests pass.
- [ ] **Step 5: Commit** with the message `Add the grid geometry and the display choice`.

---

### Task 6: `LayoutStore`

**Files:**
- Create: `Sources/EdgeCore/DefaultLayout.swift`, `Sources/EdgeServices/LayoutStore.swift`
- Test: `Tests/EdgeServicesTests/LayoutStoreTests.swift`, `Tests/EdgeCoreTests/DefaultLayoutTests.swift`

**Interfaces — consumes:** `LayoutLoader`, `SizeRule`, `EdgeLog.layout`. **Produces:**

```swift
// EdgeCore
public enum DefaultLayout { public static let json: String }

// EdgeServices
public struct LayoutSnapshot: Sendable {
    public var layout: ValidatedLayout?      // the last good layout; nil only before the first good load
    public var error: LayoutFileError?       // the error of the most recent load, if it failed
}
public final class LayoutStore: @unchecked Sendable {
    public static var defaultDirectory: URL { get }     // ~/Library/Application Support/EdgeDashboard
    public init(directory: URL, debounce: Duration = .milliseconds(200),
                sizeRule: @escaping @Sendable (String) -> SizeRule?)
    public var fileURL: URL { get }                      // directory/layout.json
    /// Makes the folder (0700), writes the default file if no file exists, loads, then watches.
    /// Calls `onChange` on the main actor after the first load and after each later load.
    public func start(onChange: @escaping @MainActor @Sendable (LayoutSnapshot) -> Void) throws
    public func reloadNow()
    public func stop()
}
```

Rules (§7.2–7.4). The default layout has one page `Main` with: `core.clock` at `[0,0,4,2]`; `core.button` at `[4,0,1,1]` that opens `com.apple.Safari` with the icon `safari`; `core.button` at `[5,0,1,1]` that opens `com.apple.Terminal` with the icon `terminal`. It uses only widget types and action kinds of milestone 1. The store writes the default file only inside `start`, and only when no file exists. The watcher watches the folder, not the file, because editors save with an atomic rename. It waits for `debounce` after the last event. A failed load keeps `layout` and sets `error`. A good load clears `error`. A file that is absent after the start gives `.unreadable`.

- [ ] **Step 1: Write the failing tests.** Each test uses a new temporary folder and `debounce: .milliseconds(20)`. `onChange` puts each snapshot in a buffered `AsyncStream`, made before `start`, so no call is lost. A helper `nextSnapshot()` reads the next element with a timeout of 2 s. `LayoutFileError` cases with a text are compared with `if case`, not with `==`.

```swift
@Suite struct DefaultLayoutTests {
    @Test func defaultLayoutIsValid() throws {
        // LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: { _ in .any }) succeeds and no widget has a problem
        // each button config decodes an Action that is not .unsupported
    }
}

@Suite(.serialized) struct LayoutStoreTests {
    // Checks the first start: the folder, the default file and the first snapshot.
    @Test func firstStartWritesDefault() async throws {
        // the folder has mode 0700; layout.json exists and equals DefaultLayout.json
        // the first snapshot has a layout with 1 page and error == nil
    }
    // Checks that an existing file is not replaced.
    @Test func existingFileIsKept() async throws { /* write a 2-page file first; snapshot has 2 pages; file text unchanged */ }
    // Checks a reload after an atomic save.
    @Test func atomicSaveReloads() async throws {
        // Data.write(to:options:.atomic) with a 2-page layout -> the next snapshot has 2 pages
    }
    // Checks a reload after a save in place (no rename).
    @Test func inPlaceSaveReloads() async throws {
        // FileHandle(forWritingTo:) + truncate + write a 2-page layout -> the next snapshot has 2 pages
        // then an atomic save of a 3-page layout, then a save in place of a 1-page layout -> 3 pages, then 1 page
    }
    // Checks that a bad save keeps the last good layout.
    @Test func badSaveKeepsLastGood() async throws {
        // write "{" -> next snapshot: layout has 1 page (the old one), error == .unparseable
        // write Data() (empty file) -> same
        // write a good file -> error == nil
    }
    // Checks the behaviour when the file is deleted while the store runs.
    @Test func deletedFileKeepsLastGood() async throws {
        // remove layout.json -> next snapshot: layout still set, error == .unreadable
        // layout.json does not exist again (no default written)
    }
    // Checks the first start with a bad file.
    @Test func firstStartWithBadFile() async throws { /* file "nope" exists -> snapshot.layout == nil, error set */ }
    // Checks that a burst of saves gives one reload.
    @Test func burstIsDebounced() async throws { /* 5 writes in 5 ms -> exactly 1 onChange call in the next 300 ms */ }
}
```

- [ ] **Step 2: Run `swift test --filter "LayoutStoreTests|DefaultLayoutTests"`.** Expected: a build failure.
- [ ] **Step 3: Write `DefaultLayout` and `LayoutStore`.** Use two `DispatchSource.makeFileSystemObjectSource` sources on a private serial queue. The folder source (event mask `.write`) reports a create, a delete and a rename in the folder; this covers an atomic save. The file source on the `layout.json` descriptor (event mask `[.write, .extend, .delete, .rename]`) reports a save in place. After each folder event, close the file source and open it again on the current file, because an atomic save replaces the inode. Both sources start the same debounce timer. Guard the mutable state with the queue. Log a failed load with `EdgeLog.layout` (Task 4).
- [ ] **Step 4: Run the suites 5 times** (`for i in 1 2 3 4 5; do swift test --filter "LayoutStoreTests|DefaultLayoutTests" || break; done`). Expected: 9 tests pass each time. A failure in one run is a timing fault to fix, not to retry.
- [ ] **Step 5: Commit** with the message `Add the layout store with hot reload`.

---

### Task 7: Widget registry, dashboard model and grid view

**Files:**
- Create: `Sources/EdgeWidgets/WidgetRegistry.swift`, `Sources/EdgeWidgets/DashboardModel.swift`, `Sources/EdgeWidgets/GridView.swift`
- Test: `Tests/EdgeWidgetsTests/WidgetRegistryTests.swift`, `Tests/EdgeWidgetsTests/DashboardModelTests.swift`

**Interfaces — consumes:** `ValidatedLayout`, `PlacedWidget`, `GridMetrics`, `ActionDispatching`, `PageSwitching`, `SizeRule`. **Produces:**

```swift
@MainActor public struct WidgetContext {
    public let instanceID: String
    public let config: JSONValue
    public let size: GridSize
    public let metrics: GridMetrics
    public let actions: any ActionDispatching
}
public struct WidgetDescriptor: Sendable {
    public let type: String, displayName: String, sizeRule: SizeRule
    public let make: @MainActor @Sendable (WidgetContext) throws -> AnyView
}
public protocol BuiltInWidget: Sendable {
    associatedtype Config: Decodable & Sendable
    associatedtype Body: View
    static var type: String { get }
    static var displayName: String { get }
    static var sizeRule: SizeRule { get }
    @MainActor static func body(config: Config, context: WidgetContext) -> Body
}
@MainActor public final class WidgetRegistry {
    public init()
    public func register(_ descriptor: WidgetDescriptor)     // a second registration of a type replaces the first
    public func register<W: BuiltInWidget>(_ widget: W.Type)
    public func sizeRule(for type: String) -> SizeRule?
    public var sizeRules: [String: SizeRule] { get }         // a Sendable copy for the LayoutStore closure
    public func makeView(for widget: PlacedWidget, metrics: GridMetrics,
                                    actions: any ActionDispatching) -> Result<AnyView, WidgetProblem>
}

@MainActor @Observable public final class DashboardModel: PageSwitching {
    public private(set) var layout: ValidatedLayout?
    public private(set) var layoutError: String?             // LayoutFileError.message
    public private(set) var pageIndex: Int
    public var pageNames: [String] { get }
    public init()
    public func apply(layout: ValidatedLayout?, error: LayoutFileError?)
    public func switchPage(_ target: PageTarget) throws
}

public struct GridView: View {     // fills its container; black outside the canvas
    public init(model: DashboardModel, registry: WidgetRegistry, actions: any ActionDispatching)
}
```

Rules.
- `makeView` returns `.failure(widget.problem)` when the validator set a problem. Else it calls `make`. A `DecodingError` from `BuiltInWidget.Config` becomes `.badConfig(text)`; any other error becomes `.badConfig(String(describing: error))`.
- `apply` keeps the page with the same name as the current page if that name still exists; else it selects page 0 (§7.4). With `layout == nil` the page index is 0.
- `switchPage`: `.name` selects the first page with that name and throws `ActionError.failed` if none exists. `.index` throws if it is out of range. `.next` and `.previous` wrap around. All throw when no layout exists.
- `GridView` shows the widgets of the current page only (§8.2). It places each widget at `metrics.rect(for:)`. A failure result shows an `ErrorTile` with the widget `id` and `problem.message`. Each widget view has the SwiftUI identity `hash(id, type, config)`, so a reload keeps the view state of an instance that did not change (§7.4).
- `ErrorTile` is a dark red rounded rectangle with a warning symbol and at most 3 lines of text. With no layout and an error, `GridView` shows the error text in the center of the canvas.

- [ ] **Step 1: Write the failing tests**

```swift
@MainActor @Suite struct WidgetRegistryTests {
    struct Probe: BuiltInWidget {
        struct Config: Decodable, Sendable { var text: String = "default"; var count: Int = 1
            init(from d: Decoder) throws { /* decodeIfPresent for both, defaults kept */ } }
        static let type = "test.probe", displayName = "Probe", sizeRule = SizeRule.any
        static func body(config: Config, context: WidgetContext) -> Text { Text(config.text) }
    }
    @Test func registersAndReportsSizeRule() { /* sizeRule(for: "test.probe") != nil; "nope" -> nil */ }
    @Test func makesViewWithEmptyConfig() { /* config .emptyObject -> .success */ }
    @Test func badConfigBecomesProblem() {
        // config {"count":"three"} -> .failure(.badConfig(_))
    }
    @Test func validatorProblemIsPassedThrough() { /* PlacedWidget(problem: .outOfBounds) -> .failure(.outOfBounds), make not called */ }
}

@MainActor @Suite struct DashboardModelTests {
    // layout(pages: ["A","B","C"]) builds a ValidatedLayout with empty pages.
    @Test func nextAndPreviousWrap() throws { /* A -> next B -> next C -> next A; previous -> C */ }
    @Test func selectsByNameAndIndex() throws { /* .name("C") -> index 2; .index(1) -> 1 */ }
    @Test func unknownPageThrows() { /* .name("Z") and .index(9) and .index(-1) throw ActionError.failed; pageIndex unchanged */ }
    @Test func duplicateNamesSelectFirst() throws { /* pages ["A","B","B"], .name("B") -> index 1 */ }
    @Test func reloadKeepsPageByName() throws { /* on B; apply(["B","A"]) -> pageIndex 0 and name B */ }
    @Test func reloadFallsBackToFirstPage() throws { /* on C; apply(["A","B"]) -> pageIndex 0 */ }
    @Test func errorKeepsLayout() { /* apply(layout, nil) then apply(layout, .noPages) -> layout set, layoutError != nil */ }
    @Test func noLayoutThrowsOnSwitch() { /* new model, .next throws */ }
}
```

- [ ] **Step 2: Run `swift test --filter "WidgetRegistryTests|DashboardModelTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the three files.**
- [ ] **Step 4: Run the suites.** Expected: 12 tests pass.
- [ ] **Step 5: Commit** with the message `Add the widget registry, the dashboard model and the grid view`.

---

### Task 8: `core.clock` and `core.button`

**Files:**
- Create: `Sources/EdgeWidgets/ClockWidget.swift`, `Sources/EdgeWidgets/ButtonWidget.swift`, `Sources/EdgeWidgets/BuiltIns.swift`
- Test: `Tests/EdgeWidgetsTests/ClockWidgetTests.swift`, `Tests/EdgeWidgetsTests/ButtonWidgetTests.swift`

**Interfaces — consumes:** Task 7 types, `Action`. **Produces:**

```swift
public enum ClockWidget: BuiltInWidget {          // type "core.clock"; sizes fixed 2×1, 3×2, 4×2
    public struct Config: Decodable, Sendable, Equatable {
        public var hour24: Bool?                  // nil = the locale default
        public var showSeconds: Bool              // default false
        public var showDate: Bool                 // default true
        public var timeZone: String?              // an IANA name; nil = the system zone
    }
    static func timeText(_ date: Date, config: Config, locale: Locale, systemZone: TimeZone) -> String
    static func dateText(_ date: Date, config: Config, locale: Locale, systemZone: TimeZone) -> String
}
public enum ButtonWidget: BuiltInWidget {         // type "core.button"; sizes fixed 1×1, 2×1, 2×2
    public struct Config: Decodable, Sendable, Equatable {
        public var icon: String?                  // an SF Symbol name
        public var label: String?
        public var color: String?                 // "#RRGGBB"; nil = the default tile color
        public var action: Action                 // necessary
    }
    static func symbolName(_ icon: String?) -> String?    // nil when absent or not a system symbol
}
@MainActor public func registerBuiltIns(_ registry: WidgetRegistry)   // registers both
```

Rules.
- Clock (§10.1): the `style` key is accepted and ignored; only the digital style exists. The view uses `TimelineView` with a schedule on the minute, or on the second when `showSeconds` is true. An unknown `timeZone` name is a config error. At the size 2×1 the date is hidden.
- Button (§10.2): a tap runs `context.actions.run(config.action)`. While the action runs, a second tap does nothing. On failure the tile shows a red flash for 600 ms. With no `icon` and no `label`, the tile shows the action `kind` as its label. An icon name that is not a system symbol shows the `questionmark.square.dashed` symbol. `stateTopic` is not in milestone 1; the key is accepted and ignored.
- Look, left to the builder inside these limits: a dark tile with a corner radius of `16 × unit`, white text, all dimensions as multiples of `unit`, and a pressed state that is visible without hover.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ClockWidgetTests {
    let date = Date(timeIntervalSince1970: 1_797_000_000)     // 2026-12-11 14:40:00 UTC
    let utc = TimeZone(identifier: "UTC")!
    @Test func defaults() throws { /* {} -> showSeconds false, showDate true, hour24 nil, timeZone nil */ }
    @Test func time24h() throws { /* hour24 true, en_US -> "14:40"; with showSeconds -> "14:40:00" */ }
    @Test func time12h() throws { /* hour24 false, en_US -> contains "2:40" and "PM" */ }
    @Test func timeZoneOverride() throws { /* timeZone "Asia/Tokyo", hour24 true -> "23:40" */ }
    @Test func dateTextHasWeekdayAndDay() throws { /* en_US, UTC -> contains "Fri" and "11" */ }
    @Test func unknownTimeZoneIsConfigError() { /* {"timeZone":"Mars/Base"} -> decode throws */ }
    @Test func styleKeyIsIgnored() throws { /* {"style":"digital"} decodes */ }
}

@MainActor @Suite struct ButtonWidgetTests {
    @Test func decodesConfig() throws {
        // {"icon":"hammer","label":"Build","action":{"kind":"open-url","url":"https://example.com"}}
        // -> icon "hammer", label "Build", action .openURL(...)
    }
    @Test func actionIsNecessary() { /* {"label":"x"} -> decode throws */ }
    @Test func unsupportedActionStillDecodes() throws { /* keystroke action -> .unsupported(kind: "keystroke") */ }
    @Test func symbolFallback() {
        #expect(ButtonWidget.symbolName("hammer") == "hammer")
        #expect(ButtonWidget.symbolName("not-a-real-symbol-xyz") == nil)
        #expect(ButtonWidget.symbolName(nil) == nil)
    }
    @Test func builtInsAreRegistered() {
        // registerBuiltIns(registry): sizeRule for "core.clock" allows 3×2 and not 1×1;
        // for "core.button" allows 1×1 and not 3×1
    }
}
```

Verify the weekday of the test date with `date -u -r 1797000000` before the test is final, and correct the expected text if it differs.

- [ ] **Step 2: Run `swift test --filter "ClockWidgetTests|ButtonWidgetTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the two widgets and `registerBuiltIns`.** `symbolName` checks `NSImage(systemSymbolName:accessibilityDescription:) != nil`.
- [ ] **Step 4: Run the suites.** Expected: 12 tests pass.
- [ ] **Step 5: Commit** with the message `Add the clock widget and the button widget`.

---

### Task 9: Panel, simulator and display handling

**Files:**
- Create: `Sources/EdgeShell/DashboardPanel.swift`, `Sources/EdgeShell/SimulatorWindow.swift`, `Sources/EdgeShell/DisplayManager.swift`
- Modify: `Sources/EdgeShell/main.swift` (a temporary start that shows the simulator and the panel with a fixed test layout; Task 10 replaces it)

**Interfaces — consumes:** `GridView`, `DashboardModel`, `WidgetRegistry`, `registerBuiltIns`, `ActionRunner`, `SystemWorkspace`, `DisplayPicker`, `DisplayInfo`, `EdgeLog`. **Produces:**

```swift
final class DashboardPanel: NSPanel {
    init(content: some View)              // sets all the properties below
    func attach(to screen: NSScreen)      // setFrame(screen.frame), orderFrontRegardless
    func detach()                         // orderOut
}
final class SimulatorWindow: NSWindow {   // titled, closable, resizable; title "Edge Simulator"
    init(content: some View)              // content size 1280×360, contentAspectRatio 32:9, isReleasedWhenClosed false
}
@MainActor final class DisplayManager {
    static let savedDisplayKey = "targetDisplayUUID"
    init(panel: DashboardPanel, defaults: UserDefaults = .standard)
    var displays: [DisplayInfo] { get }           // the present screens
    var target: DisplayInfo? { get }
    var selectedUUID: String? { get set }         // nil = automatic; set stores the value and calls refresh()
    var onChange: (() -> Void)?                   // the menu bar item observes this
    func start()                                  // observes didChangeScreenParametersNotification, then refresh()
    func refresh()                                // pick the target; attach or detach the panel
}
```

Panel properties (§6.1), all set in `init`:
- style mask `[.borderless, .nonactivatingPanel]`; `canBecomeKey` and `canBecomeMain` return `false`
- `level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)`
- `collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]`
- `hidesOnDeactivate = false`, `backgroundColor = .black`, `hasShadow = false`, `isMovable = false`
- do not set `isFloatingPanel`; it sets the level to `.floating` again. Set `level` as the last property.
- the content view is an `NSHostingView` subclass whose `acceptsFirstMouse(for:)` returns `true`

`DisplayInfo` for a screen: `uuid` from `CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()` as a string, with the `NSScreenNumber` of the screen as `id`; `name` from `localizedName`; `pixelSize` from `CGDisplayCopyDisplayMode(id)` with `pixelWidth` and `pixelHeight` (`CGDisplayPixelsWide` gives points in a HiDPI mode); `isMain` from `CGDisplayIsMain`. `refresh()` logs each display name and UUID and the target name in the `display` category at the `info` level with `privacy: .public`. Read them with `log stream --predicate 'subsystem == "io.github.alanjose10.EdgeDashboard"' --level info`.

This task has no automatic tests; the logic it uses has tests in Task 5. It ends with manual checks.

- [ ] **Step 1: Write the three files and the temporary `main.swift`.** The temporary start sets `NSApp.setActivationPolicy(.accessory)`.
- [ ] **Step 2: Run `swift build`.** Expected: success with no warnings from these files.
- [ ] **Step 3: Check the simulator.** Run `swift run EdgeShell`. Expected: the simulator window shows the test layout; a resize keeps the 32:9 ratio; a button reacts to the first click when a different app is active.
- [ ] **Step 4: Check the panel on a second display.** Run `swift run EdgeShell -targetDisplayUUID <uuid>` with the UUID that the log stream shows for the second display. `UserDefaults` reads this argument. If no second display is available, record that these checks are open and continue. Expected:
  - the panel covers the full display, also the menu bar strip
  - the panel is on all Spaces and does not move in a Space change
  - Mission Control shows no tile for it; Cmd-Tab has no entry; the Dock has no icon
  - a click on a button leaves the active app active (its window title bar stays active)
- [ ] **Step 5: Check display loss (Review Focus 5).** Unplug the second display. Expected: no fault, the log shows that no target exists, and the panel is not on the main display. Plug it in again. Expected: the panel comes back in less than 2 s. Do the same with sleep and wake.
- [ ] **Step 6: Commit** with the message `Add the dashboard panel, the simulator and the display manager`.

---

### Task 10: Menu bar item, app wiring and the app bundle

**Files:**
- Create: `Sources/EdgeShell/AppDelegate.swift`, `Sources/EdgeShell/StatusItemController.swift`, `Resources/Info.plist`, `scripts/make-app.sh`, `Makefile`, `README.md`
- Modify: `Sources/EdgeShell/main.swift` (the final start: make the `AppDelegate`, call `setActivationPolicy(.accessory)`, and run; `swift run` then behaves as the bundle does)

**Interfaces — consumes:** all earlier tasks.

Wiring in `AppDelegate.applicationDidFinishLaunching`, in this order:
1. Make the `WidgetRegistry` and call `registerBuiltIns`.
2. Make the `DashboardModel`.
3. Make the `ActionRunner` with `SystemWorkspace()` and `pages: { model }`. The widgets get `runner.dispatcher(origin: .layout)`.
4. Make one `GridView` for the panel and one for the simulator, both on the same model.
5. Make the `DashboardPanel`, the `DisplayManager` and the `StatusItemController`. Call `displayManager.start()`.
6. Copy `registry.sizeRules` to a constant and make the `LayoutStore` with `LayoutStore.defaultDirectory` and a `sizeRule` closure that reads that copy. Call `start` with an `onChange` that calls `model.apply(layout:error:)` and then `statusItem.refresh()`, which sets the button image. If `start` throws, show the error in the menu bar item and continue.
7. Register the default `showSimulator = true` with `UserDefaults.register(defaults:)`. Show the simulator when `showSimulator` is true. A close of the simulator window sets `showSimulator` to false.

Menu bar item (§6.5). The button image is the system symbol `rectangle.split.3x1`. With a layout error, the image is `exclamationmark.triangle`. The menu is built again each time it opens. Items, in order:
- the layout error text, disabled, and a separator; only when an error exists
- `Reload Layout` → `layoutStore.reloadNow()`
- `Open Layout File` → `NSWorkspace.shared.open(layoutStore.fileURL)`
- `Reveal Config Folder` → `NSWorkspace.shared.activateFileViewerSelecting([layoutStore.fileURL])`
- `Page` submenu: one item for each page name, a check mark on the current page; disabled when no layout exists
- `Display` submenu: `Automatic` plus one item for each present display, by name; a check mark on the selected entry; a selection sets `displayManager.selectedUUID`
- `Show Simulator`, with a check mark; it stores `showSimulator` in `UserDefaults`
- a separator, then `Quit Edge Dashboard`

`Start at Login` is milestone 3 and is not in this menu.

`Resources/Info.plist` keys: `CFBundleIdentifier` = `io.github.alanjose10.EdgeDashboard`, `CFBundleName` = `EdgeDashboard`, `CFBundleExecutable` = `EdgeDashboard`, `CFBundlePackageType` = `APPL`, `CFBundleShortVersionString` = `0.1.0`, `CFBundleVersion` = `1`, `LSMinimumSystemVersion` = `15.0`, `LSUIElement` = true, `NSHighResolutionCapable` = true.

`scripts/make-app.sh`: run `swift build -c release`; make `build/EdgeDashboard.app/Contents/{MacOS,Resources}`; copy the `EdgeShell` binary to `Contents/MacOS/EdgeDashboard`; copy `Info.plist`; sign with `codesign --force --sign "${CODESIGN_IDENTITY:--}" build/EdgeDashboard.app`. The script uses `set -euo pipefail`.

`Makefile` targets: `test` (`swift test`), `app` (the script), `run` (`app`, then `open build/EdgeDashboard.app`), `clean`.

`README.md` sections: what the app is (3 sentences); build and run; the layout file with the example of §7.2 limited to milestone 1 types; the menu bar item; the manual panel checklist of §13 as a checkbox list (all Spaces, Mission Control, Cmd-Tab, a full-screen app on a different display, sleep and wake, unplug and replug, the menu bar on the target display, focus after a button tap).

- [ ] **Step 1: Write the files.**
- [ ] **Step 2: Run `make test`.** Expected: all suites pass (62 tests).
- [ ] **Step 3: Run `make app`, then `codesign --verify --verbose build/EdgeDashboard.app` and `plutil -lint build/EdgeDashboard.app/Contents/Info.plist`.** Expected: `valid on disk` and `OK`.
- [ ] **Step 4: Check the first start.** Move any existing config folder away. Run `make run`. Expected: no Dock icon; the menu bar item shows; `~/Library/Application Support/EdgeDashboard/layout.json` exists with mode `0700` on the folder; the grid shows a clock and two buttons; a click on the Safari button opens Safari.
- [ ] **Step 5: Check hot reload (the "done when" of §14).** Change a frame in `layout.json` in an editor and save. Expected: the grid changes in less than 1 s. Save a file with a syntax error. Expected: the grid stays, the menu bar image changes to the warning symbol, and the menu shows the error. Correct the file. Expected: the warning goes away.
- [ ] **Step 6: Check error tiles.** Add a widget with the type `nope.widget` and a clock at the size `[0,2,1,1]`. Expected: two error tiles with their causes; the other widgets work.
- [ ] **Step 7: Check pages.** Add a second page and a button with `{"kind":"page","to":"next"}`. Expected: the button and the `Page` submenu both change the page. A button with `{"kind":"page","name":"Missing"}` shows the failure flash.
- [ ] **Step 8: Run the manual panel checklist of the README** on a second display, through the `Display` submenu. Record each result in `docs/edge-dashboard/plans/m1-deviations.md` on `alan/design-docs` if a result differs from the spec.
- [ ] **Step 9: Commit** with the message `Add the menu bar item, the app wiring and the app bundle`.

---

## After the last task

- Write `docs/edge-dashboard/plans/handoff-m2.md` on `alan/design-docs`: what exists, the public interfaces of each target, the results of the manual checklist, each deviation from the spec, and what milestone 2 adds to `WidgetContext` (`state`) and to `Action`.
- Milestone 2 needs a stable code signature identity (§5.2) before the first `keystroke` test. No identity exists on this Mac at this time.
