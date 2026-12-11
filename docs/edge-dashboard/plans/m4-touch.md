# Milestone 4: Touch — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A touch on the Xeneon Edge operates the dashboard with tap, hold, horizontal swipe and vertical scroll. The cursor does not move, and the frontmost app does not change.

**Architecture:** `EdgeCore` gets the pure parts: the report parser, the map from a touch to a point on the Edge, the gesture interpreter, and the gate for the locked screen. `EdgeServices` gets the HID device with its seize, and the Input Monitoring permission. `EdgeWidgets` gets `holdAction` on `core.button`. `EdgeShell` gets the injector that turns the interpreter output into mouse events, scroll events and page changes, and wires it all at start.

**Tech Stack:** Swift 6 language mode, SwiftUI, AppKit, IOKit HID (`IOHIDManager`), IOKit power (`IOPMAssertionDeclareUserActivity`), Swift Testing. No third-party packages.

**Spec:** `docs/edge-dashboard/specs/m4-touch.md` on `alan/design-docs`, and the spike answers in the decision log of `docs/edge-dashboard/specs/design.md` (2026-12-11). Read also `handoffs/edge-dashboard/m4.md`.

**Code location:** the repository root, directly on `main` (the owner's rule until version 1). The owner's app must not be stopped, and `make app` must not run while it runs.

## Global Constraints

- All constraints of milestones 1 to 3 stay: tools version 6.0, `.macOS(.v15)`, no third-party packages, each public struct has a public memberwise `init`, no fixed pixel sizes in a widget, zero build warnings.
- The panel never becomes key, never becomes main, and never goes on the main display. A touch never activates the app.
- Touch device: vendor ID `0x27C0`, product ID `0x0859`. Report ID `0x07`, 7 bytes. Byte 1 bit 0 is the touch. Bytes 2–3: X, little-endian, 0 to 16383. Bytes 4–5: Y, little-endian, 0 to 9599, top to bottom.
- The tuning values, in points of the Edge at scale 1 (multiply by `unit` = screen height / 720): slop 10, hold time 0.5 s, smallest swipe 120, axis ratio 1.5.
- A finger that moves to the left gives `.next`. A finger that moves to the right gives `.previous`.
- Private mode never opens the touch device and never asks for a permission.
- Logs: new category `touch`. No coordinates above the debug level.
- Tests never open a real HID device, never post a real event, and never ask for a permission.
- Implementers do not run `git add` or `git commit`. The controller session runs the tests and commits. Commit messages are imperative sentences with no prefix and no co-author lines.
- Code comments only for a reason that is not obvious. Put one plain line above each test that says what it checks.

## Review Focus

1. **The device goes away during a touch** (unplug, sleep). No release report comes. Expected: the press is cancelled or the scroll ends, and no button stays pressed. Task 2 tests `reset()`.
2. **A Y value above the logical maximum** (the spike saw 9600). Expected: the point stays on the Edge. Task 1 tests the clamp.
3. **The screen locks during a touch.** Expected: the decision at touch down holds until the release, so a touch never half-runs. Task 3 tests the per-touch latch.
4. **A swipe with one page, or with no layout.** Expected: nothing happens and nothing is logged as an error. Task 6 uses `try?` on `switchPage`, as the menu does.
5. **A hold action that fails.** Expected: the tile flashes red as for a failed tap. Task 4 runs both actions through the same `run` path.

---

### Task 1: Report parser and the map to the Edge

**Files:**
- Create: `Sources/EdgeCore/TouchReport.swift`
- Test: `Tests/EdgeCoreTests/TouchReportTests.swift`

**Interfaces:**
- Produces:
  - `public struct TouchSample: Sendable, Equatable { public var down: Bool; public var x: Double; public var y: Double; public var time: TimeInterval }`. `x` and `y` are fractions from 0 to 1, top-left origin. `time` is system uptime in seconds.
  - `public enum TouchReport { public static let reportID: UInt8 = 0x07; public static func parse(_ bytes: [UInt8], time: TimeInterval) -> TouchSample? }`
  - `public enum TouchMapping { public static func point(_ sample: TouchSample, screenSize: CGSize) -> CGPoint }`. The result is in points, top-left origin, clamped to `0...width-1` and `0...height-1`.

- [ ] **Step 1: Write the failing tests**

```swift
// Checks a touch report from the spike: 8617 and 3511 on the logical ranges.
@Test func parsesDownReport() {
    let s = TouchReport.parse([0x07, 0x01, 0xA9, 0x21, 0xB7, 0x0D, 0x00], time: 5)
    #expect(s?.down == true)
    #expect(abs(s!.x - 8617.0 / 16383) < 1e-9)
    #expect(abs(s!.y - 3511.0 / 9599) < 1e-9)
    #expect(s?.time == 5)
}
// Checks that bit 0 clear is a release.
@Test func parsesRelease() { #expect(TouchReport.parse([0x07, 0x00, 0, 0, 0, 0, 0], time: 0)?.down == false) }
// Checks that a different report ID or a short report gives no sample.
@Test func rejectsOtherReports() {
    #expect(TouchReport.parse([0x0D, 0x01, 0, 0, 0, 0, 0], time: 0) == nil)
    #expect(TouchReport.parse([0x07, 0x01, 0, 0], time: 0) == nil)
}
// Checks that Y above 9599 (the spike saw 9600) clamps to 1.
@Test func clampsAboveRange() { #expect(TouchReport.parse([0x07, 0x01, 0, 0, 0x80, 0x25, 0], time: 0)?.y == 1) }
// Checks the corners and the clamp of the map to a 2560 × 720 screen.
@Test func mapsCorners() {
    let size = CGSize(width: 2560, height: 720)
    #expect(TouchMapping.point(TouchSample(down: true, x: 0, y: 0, time: 0), screenSize: size) == CGPoint(x: 0, y: 0))
    #expect(TouchMapping.point(TouchSample(down: true, x: 1, y: 1, time: 0), screenSize: size) == CGPoint(x: 2559, y: 719))
    #expect(TouchMapping.point(TouchSample(down: true, x: 0.5, y: 0.5, time: 0), screenSize: size) == CGPoint(x: 1280, y: 360))
}
```

- [ ] **Step 2: Run** `swift test --filter TouchReportTests`. Expected: build failure, `TouchReport` not found.
- [ ] **Step 3: Implement** `TouchSample`, `TouchReport.parse` and `TouchMapping.point` in `Sources/EdgeCore/TouchReport.swift`.
- [ ] **Step 4: Run** `swift test --filter TouchReportTests`. Expected: all pass.
- [ ] **Step 5: Commit** `Add the touch report parser and the map to the Edge`.

### Task 2: Gesture interpreter

**Files:**
- Create: `Sources/EdgeCore/TouchInterpreter.swift`
- Test: `Tests/EdgeCoreTests/TouchInterpreterTests.swift`

**Interfaces:**
- Consumes: nothing from Task 1. The input point is already in points.
- Produces:
  - `public enum TouchTuning { public static let slop: CGFloat = 10; public static let holdSeconds: TimeInterval = 0.5; public static let swipeDistance: CGFloat = 120; public static let axisRatio: CGFloat = 1.5 }`
  - `public enum ScrollPhase: Sendable, Equatable { case began, changed, ended }`
  - `public enum TouchOutput: Sendable, Equatable { case press(CGPoint); case release(CGPoint); case cancelPress; case scroll(dy: CGFloat, phase: ScrollPhase); case page(PageTarget) }`
  - `public struct TouchInterpreter { public init(unit: CGFloat); public mutating func handle(down: Bool, point: CGPoint, time: TimeInterval) -> [TouchOutput]; public mutating func reset() -> [TouchOutput] }`. Points are top-left origin. `unit` multiplies slop and swipe distance.

The rules are §5.3 of the spec. The states are idle, pressing, locked (still for the hold time), undecided (moved, no axis yet), swiping and scrolling.
- Pressing: movement past the slop after the hold time does not matter, because the touch locks at the first sample at or after the hold time while within the slop.
- Scroll gives only `dy`. The first scroll output is `.began` with the `dy` from the start point. Each later sample gives `.changed` with the `dy` from the last sample, and no output when the `dy` is 0.
- Swiping uses the release point: `dx = release.x - start.x`. `dx <= -swipe` gives `.page(.next)`, and `dx >= swipe` gives `.page(.previous)`.
- A release in the idle state gives nothing.
- `reset()` gives `[.cancelPress]` from pressing or locked, `[.scroll(dy: 0, phase: .ended)]` from scrolling, and `[]` otherwise. Then the state is idle.

- [ ] **Step 1: Write the failing tests.** Use `unit: 1` and a helper that feeds samples each 0.008 s. One test for each:
  - `tap`: down at (100,100), 5 samples within 3 points, release. Expected: `[.press((100,100))]`, then nothing, then `[.release((100,100))]`.
  - `holdLocksAgainstDrag`: down, still for 0.6 s, then move 200 points to the left, release. Expected: no `cancelPress`, no `page`, and `.release` at the start point.
  - `swipeLeftGivesNext`: down at (1000,300), move to (850,305) within 0.2 s, release there. Expected: `.cancelPress` once after the movement passes 10 points, and `[.page(.next)]` at release.
  - `swipeRightGivesPrevious`: the same to the right. Expected: `.page(.previous)`.
  - `shortSwipeGivesNothing`: move 60 points to the left. Expected: `.cancelPress`, and `[]` at release.
  - `verticalScroll`: down at (500,200), move down in steps of 5 to (500,260), release. Expected: `.cancelPress`, then `.scroll(dy: d, .began)` where `d` is the distance from the start at the first sample past the slop, then `.changed` with 5 for each later step, then `.scroll(dy: 0, .ended)` at release.
  - `jitterStaysTap`: samples within ±9 points for 0.3 s. Expected: a press and a release, no `cancelPress`.
  - `diagonalWaitsForAxis`: move (+20,+20), then (+20,+80). Expected: no scroll output at (+20,+20). Scroll begins at (+20,+80).
  - `twoFastTaps`: two taps 0.1 s apart. Expected: two press and release pairs.
  - `resetCancels`: `reset()` while pressing gives `[.cancelPress]`. While scrolling it gives `[.scroll(dy: 0, phase: .ended)]`. While idle it gives `[]`.
  - `unitScalesSlop`: with `unit: 0.5`, a move of 6 points cancels the press.
- [ ] **Step 2: Run** `swift test --filter TouchInterpreterTests`. Expected: build failure.
- [ ] **Step 3: Implement** `TouchInterpreter` in `Sources/EdgeCore/TouchInterpreter.swift`.
- [ ] **Step 4: Run** `swift test --filter TouchInterpreterTests`. Expected: all pass.
- [ ] **Step 5: Commit** `Add the touch gesture interpreter`.

### Task 3: Gate for the locked screen, and the launch mode flag

**Files:**
- Create: `Sources/EdgeCore/TouchGate.swift`
- Modify: `Sources/EdgeCore/LaunchMode.swift` (add the flag)
- Test: `Tests/EdgeCoreTests/TouchGateTests.swift`, `Tests/EdgeCoreTests/LaunchModeTests.swift`

**Interfaces:**
- Produces:
  - `public struct SessionConditions: Sendable, Equatable { public var screenLocked = false; public var screenSaver = false; public var sessionInactive = false; public var displaysAsleep = false; public var panelOnEdge = false }`
  - `public enum TouchDecision: Sendable, Equatable { case deliver, drop, wakeAndDrop }`
  - `public struct TouchGate { public init(); public var conditions: SessionConditions; public mutating func decide(down: Bool) -> TouchDecision }`. The first `down` sample of a touch decides, and later samples of the same touch get the same answer until the release sample, which also gets it. Order: `displaysAsleep` gives `.wakeAndDrop`. Locked, screen saver, inactive session or `!panelOnEdge` gives `.drop`. Otherwise `.deliver`. A `.wakeAndDrop` touch gives `.drop` for its later samples, so the wake happens once.
  - `LaunchMode.usesTouchDevice: Bool { !isPrivate }`

- [ ] **Step 1: Write the failing tests:**
  - `deliversWhenClear`
  - `dropsForEachCondition`: one `#expect` for each of the four conditions and for `panelOnEdge == false`.
  - `asleepWakesOnce`
  - `latchesUntilRelease`: deliver at down, then set `screenLocked` during the touch. Expected: `.deliver` up to and with the release. The next touch gives `.drop`.
  - `LaunchModeTests`: private mode gives `usesTouchDevice == false`, and the normal mode gives `true`.
- [ ] **Step 2: Run** `swift test --filter "TouchGateTests|LaunchModeTests"`. Expected: build failure.
- [ ] **Step 3: Implement** `TouchGate` and the flag.
- [ ] **Step 4: Run** the same filter. Expected: all pass.
- [ ] **Step 5: Commit** `Add the touch gate for the locked screen`.

### Task 4: `holdAction` on `core.button`

**Files:**
- Modify: `Sources/EdgeWidgets/ButtonWidget.swift` (`Config`, `ButtonTile`, `TileStyle`)
- Test: `Tests/EdgeWidgetsTests/ButtonWidgetTests.swift`

**Interfaces:**
- Consumes: `TouchTuning.holdSeconds` (Task 2).
- Produces:
  - `ButtonWidget.Config.holdAction: Action?`, decoded with `decodeIfPresent`, and added to the memberwise `init` with the default `nil`.
  - `enum ButtonWidget.PressOutcome: Equatable { case tap, hold, none }`
  - `static func ButtonWidget.outcome(pressSeconds: TimeInterval, hasHoldAction: Bool, holdFired: Bool, endedInside: Bool) -> PressOutcome`. This is the rule at release: `holdFired` gives `.none`. Not inside gives `.none`. Otherwise `.tap`. A button with no `holdAction` gives `.tap` for each duration.
  - `static func ButtonWidget.holdIsDue(pressSeconds: TimeInterval, hasHoldAction: Bool) -> Bool`, which is true when `hasHoldAction` and `pressSeconds >= TouchTuning.holdSeconds`.

View: a button with no `holdAction` keeps the current `Button` and `TileStyle`. A button with a `holdAction` tracks the press itself, with `DragGesture(minimumDistance: 0)` and a task that waits `holdSeconds`. It draws the same pressed look, and runs `holdAction` through the same `run` path as `tap()`, with the guard on `running` and the red flash on failure. At the hold it gives a short pulse: a scale of 1.04 and back in 0.2 s. A release outside the tile runs nothing. `needsAccessibility` already finds kinds in nested config objects, so `holdAction` needs no change there.

- [ ] **Step 1: Write the failing tests:**
  - `decodesHoldAction`: a config with `"holdAction":{"kind":"page","to":"next"}` gives `.page(.next)`. A config without it gives `nil`.
  - `rejectsBadHoldAction`: a `holdAction` with no `kind` fails to decode, as `action` does.
  - `outcomeRules`: a short press with a hold action gives `.tap`. `holdFired` gives `.none`. A press that ends outside gives `.none`. A press of 2 s with no hold action gives `.tap`.
  - `holdIsDueAtHoldTime`: 0.49 gives `false`, and 0.5 gives `true`. No hold action gives `false` always.
  - `needsAccessibilityFromHoldAction`: a layout whose only keystroke is in a `holdAction` gives `needsAccessibility == true`.
- [ ] **Step 2: Run** `swift test --filter ButtonWidgetTests`. Expected: build failure.
- [ ] **Step 3: Implement** the config field, the two static rules, and the view change.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings. Then run `EDGE_SNAPSHOT_DIR=$(mktemp -d) swift test --filter SnapshotTests`, and check that the button tiles look the same as before.
- [ ] **Step 5: Commit** `Add holdAction to the button`.

### Task 5: HID touch device and the Input Monitoring permission

**Files:**
- Create: `Sources/EdgeServices/HIDTouchInput.swift`, `Sources/EdgeServices/InputMonitoringPermission.swift`
- Modify: `Sources/EdgeServices/EdgeLog.swift` (add `touch`)

**Interfaces:**
- Consumes: `TouchReport.parse` (Task 1).
- Produces:
  - `@MainActor public protocol TouchService: AnyObject { var onSample: ((TouchSample) -> Void)? { get set }; var onDeviceRemoved: (() -> Void)? { get set }; func start(); func stop() }`
  - `@MainActor public final class HIDTouchInput: TouchService`, with `public init()`. `start()` checks the permission and opens the manager with `kIOHIDOptionsTypeSeizeDevice` only when it is granted. It registers the input-report callback on each matched device, with a 64-byte buffer. It gives `onSample` with `ProcessInfo.processInfo.systemUptime` as the time. A device removal gives `onDeviceRemoved`. Calling `start()` again when it is running does nothing, and when it is not running it tries again. This is the retry after a grant. `stop()` closes the manager.
  - `public enum InputMonitoringPermission { public enum Status { case granted, denied, undetermined }; public static var status: Status; public static func request(); public static let settingsURL: URL }`. Status uses `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)`. `request()` uses `IOHIDRequestAccess`. `settingsURL` is `x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent`.
  - `EdgeLog.touch`

The first-start prompt (§5.7 of the spec): `start()` calls `request()` only when the status is `.undetermined` and `IOHIDManagerCopyDevices` shows the device before the open. Logs: match, removal, seize result as an `IOReturn` code, and the permission status. No coordinates.

- [ ] **Step 1: Build:** `swift build`. Expected: 0 warnings. No automatic test, because the HID system type is checked by build and review only (§13 of `design.md`).
- [ ] **Step 2: Manual check in a throwaway runner.** It must not touch the owner's app. Make a scratch `main.swift` that makes `HIDTouchInput`, prints each sample, and runs for 20 s. Let the owner tap. Expected: samples print, the cursor does not move, and the seize ends when the runner stops.
- [ ] **Step 3: Commit** `Add the HID touch input with the seize`.

### Task 6: Injector and wiring

**Files:**
- Create: `Sources/EdgeShell/TouchInjector.swift`, `Sources/EdgeShell/SessionConditionsMonitor.swift`
- Modify: `Sources/EdgeShell/AppDelegate.swift` (make and start these after `displayManager.start()`, only when `mode.usesTouchDevice`), `Sources/EdgeShell/StatusItemController.swift` (the menu item), `Sources/EdgeShell/DisplayManager.swift` (expose the screen that the panel is on)

**Interfaces:**
- Consumes: `TouchService` and `InputMonitoringPermission` (Task 5), `TouchInterpreter` and `TouchOutput` (Task 2), `TouchGate` and `SessionConditions` (Task 3), `TouchMapping` (Task 1), `DashboardModel.switchPage` (existing).
- Produces:
  - `@MainActor final class TouchInjector`, with `init(service: any TouchService, panel: DashboardPanel, pages: any PageSwitching, conditions: SessionConditionsMonitor)`, `func start()`, and `func screenChanged(_ screen: NSScreen?)`. `DisplayManager.refresh()` calls `screenChanged` with the screen of the target, or with nil.
  - `@MainActor final class SessionConditionsMonitor { var conditions: SessionConditions { get }; func start() }`. It observes the distributed notifications `com.apple.screenIsLocked`, `com.apple.screenIsUnlocked`, `com.apple.screensaver.didstart` and `com.apple.screensaver.didstop`, and the `NSWorkspace` notifications `sessionDidResignActive`, `sessionDidBecomeActive`, `screensDidSleep` and `screensDidWake`.

Behaviour:
- `panelOnEdge` is true when the screen of the target has a `localizedName` that contains `XENEON EDGE`.
- For each sample: the gate decides. `.wakeAndDrop` calls `IOPMAssertionDeclareUserActivity` with `kIOPMUserActiveLocal`. `.deliver` maps the sample with `TouchMapping.point` and the size of the screen, and gives it to the interpreter. The interpreter uses `unit` = screen height / 720, and is made again when the screen changes.
- `onDeviceRemoved` sends the outputs of `reset()`.
- Log each gesture kind (`tap`, `page`, `scroll`, `drop`, `wake`) to `EdgeLog.touch` at the info level, and each point at the debug level only.
- Output to events. Window point: `x` stays, and `y = height - point.y`.
  - `.press` and `.release` give `leftMouseDown` and `leftMouseUp` from `NSEvent.mouseEvent`, with the panel `windowNumber` and a click count of 1.
  - `.cancelPress` gives `leftMouseUp` at the window point (-10000, -10000).
  - `.scroll` gives `CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy.rounded()), wheel2: 0, wheel3: 0)`. Its `scrollWheelEventScrollPhase` field is 1, 2 or 4 for began, changed and ended. Its location is the global point of the finger, in Quartz coordinates with the top-left origin. It becomes an `NSEvent(cgEvent:)`.
  - `.page(t)` gives `try? pages.switchPage(t)`.
- Injection path: first try `NSApp.postEvent(event, atStart: false)`, so that the local monitor of `WebPageCoordinator` sees the event. If a manual check shows that it does not reach the panel, use `NSApp.sendEvent`, and then `panel.sendEvent`. Record the result in the deviations log.
- Menu: when `InputMonitoringPermission.status != .granted` and the touch device is in use, add "Grant Input Monitoring Permission…" above the Accessibility item, with its own separator, to open `settingsURL`. Each menu open calls `touchService.start()`, as a retry.

- [ ] **Step 1: Build:** `swift build` and `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 2: Check private mode.** Run `EDGE_DASHBOARD_HOME=$(mktemp -d)/home .build/debug/EdgeShell` in the background, and stop it by its process id. Expected: the log has no `touch` category entry, and no permission prompt shows.
- [ ] **Step 3: Commit** `Send touch on the Edge to the dashboard`.

### Task 7: Hardware checks, README and spec

**Files:**
- Modify: `README.md` (manual checklist; `holdAction` in the button docs)
- Modify on `alan/design-docs`: `docs/edge-dashboard/specs/design.md` (§6.5, §10.2, §11.1, §12, §14, with a decision log line), `docs/edge-dashboard/specs/m4-touch.md` (status), and a new `docs/edge-dashboard/plans/m4-deviations.md`

- [ ] **Step 1: Ask the owner to quit the app.** Then build with `CODESIGN_IDENTITY="Edge Dashboard Signing" make app` and open `build/EdgeDashboard.app`.
- [ ] **Step 2: Run each manual check of §7 of the spec with the owner.** Write each result (pass, fail, or the value tuned) in `m4-deviations.md`, with the final injection path and the corner offsets.
- [ ] **Step 3: Update the README and the spec sections.** Commit the README change on `main` as `Document touch`. Commit the docs on `alan/design-docs` as `Record milestone 4 as built`.
