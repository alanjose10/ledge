# Idle Mode Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ledge stops its tiles and feeds while nobody can see the dashboard, and unloads the web tiles after 10 minutes.

**Architecture:** A pure `IdleTracker` in `LedgeCore` turns display facts and a time into a `DashboardActivity`.
`IdleController` in `LedgeShell` feeds it and puts the result in `DashboardModel`. `GridView` draws from it, and `AppDelegate` starts and stops the feeds from it.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI, AppKit, Swift Testing.

**Spec:** `docs/ledge/specs/idle-mode.md` (branch `alan/design-docs`).

## Global Constraints

- Branch `alan/idle-mode`, worktree `.worktrees/idle-mode`, from `origin/main`.
- Ask the owner before each commit and each push. Subagents leave their work uncommitted. No AI co-author lines.
- The full `swift test` passes with 0 warnings before each proposed commit.
- Swift Testing only. One plain comment line above each test says what it checks. Each test needs a red run first.
- `LedgeCore` never reads a clock. `now` comes in as system uptime (`TimeInterval`).
- Unload delay: 600 s. Correction poll while idle: 30 s.
- Never order the panel out for display sleep. Never change `canBecomeKey` or `canBecomeMain`.
- Do not stop or replace the app that runs without the owner's agreement.
- Comments, commits and PR text in ASD-STE100. The README and guides in plain English.

## Review Focus

1. A missed wake notification. Expected: the dashboard comes back in 30 s or less. Test: `wakeWithoutNotificationEndsIdle` (Task 4), and the panel check.
2. The displays sleep and wake fast, many times. Expected: the feeds end in the state of the last change. Test: `restartAfterStopRefreshes` for weather and calendar (Task 3); the serial task chain in Task 4.
3. The owner signs in to a site in an "Open Web Tile" window while the Edge is unplugged. Expected: the window stays open. Test: `openWebWindowPreventsUnload` (Task 1).
4. The app starts while the displays already sleep. Expected: idle starts with no notification. Test: `startWithSleepingDisplaysPauses` (Task 4).
5. The app quits just after a wake. Expected: no weather loop starts again during the quit. Code order in Task 4, Step 5; checked by review.

---

### Task 1: `IdleTracker` and the widget list for each state

**Files:**
- Create: `Sources/LedgeCore/IdleTracker.swift`, `Tests/LedgeCoreTests/IdleTrackerTests.swift`
- Modify: `Sources/LedgeCore/RenderedWidget.swift`
- Test: `Tests/LedgeCoreTests/RenderedWidgetsTests.swift`

**Interfaces — Produces:**

```swift
public enum DashboardActivity: Sendable, Equatable { case active, paused, unloaded }

public struct IdleTracker: Sendable {
    public static let unloadAfter: TimeInterval = 600
    public struct Inputs: Sendable, Equatable {
        public var displaysAsleep = false
        public var hasTarget = false
        public var simulatorShown = false
        public var webWindowOpen = false
        public init(displaysAsleep: Bool = false, hasTarget: Bool = false, simulatorShown: Bool = false, webWindowOpen: Bool = false)
    }
    public private(set) var activity: DashboardActivity   // starts as .active
    public init()
    public mutating func update(_ inputs: Inputs, now: TimeInterval) -> DashboardActivity
}
// RenderedWidget.swift: new parameter, default .active
renderedWidgets(pageIndex:leavingPageIndex:activity:keepsLoaded:)
```

- [ ] **Step 1: Write the failing tests**

```swift
private let edge = IdleTracker.Inputs(hasTarget: true)
private let asleep = IdleTracker.Inputs(displaysAsleep: true, hasTarget: true)

// A visible Edge is active. Sleeping displays pause it, also with an open simulator.
@Test func displaySleepPauses() {
    var t = IdleTracker()
    #expect(t.update(edge, now: 0) == .active)
    #expect(t.update(asleep, now: 1) == .paused)
    var s = IdleTracker()
    #expect(s.update(.init(displaysAsleep: true, simulatorShown: true), now: 0) == .paused)
}
// With no target display, only an open simulator keeps the dashboard active.
@Test func missingEdgePausesUnlessSimulatorShows() {
    var t = IdleTracker()
    #expect(t.update(.init(), now: 0) == .paused)
    #expect(t.update(.init(simulatorShown: true), now: 1) == .active)
}
// The unload comes at 600 s of idle, not before, and a change of the idle reason does not restart the time.
@Test func unloadsAfterTenMinutes() {
    var t = IdleTracker()
    _ = t.update(asleep, now: 100)
    #expect(t.update(.init(), now: 699.9) == .paused)
    #expect(t.update(asleep, now: 700) == .unloaded)
}
// A wake makes the dashboard active at once, and the next idle time starts from zero.
@Test func wakeEndsIdleAndResetsTheTime() {
    var t = IdleTracker()
    _ = t.update(asleep, now: 0)
    #expect(t.update(asleep, now: 600) == .unloaded)
    #expect(t.update(edge, now: 601) == .active)
    #expect(t.update(asleep, now: 602) == .paused)
}
// An open web tile window prevents the unload. After it closes, the unload comes at the next update.
@Test func openWebWindowPreventsUnload() {
    var t = IdleTracker()
    var inputs = asleep
    inputs.webWindowOpen = true
    _ = t.update(inputs, now: 0)
    #expect(t.update(inputs, now: 5000) == .paused)
    #expect(t.update(asleep, now: 5030) == .unloaded)
}
```

In `RenderedWidgetsTests`, with page 0 `[music (web), pet]` and page 1 `[docs (web), timer]`:

```swift
// A paused dashboard keeps only its web tiles, hidden, with the same identity. An unloaded one keeps nothing.
@Test func idleKeepsOnlyHiddenWebTilesThenNothing() {
    // `pages` is the layout above.
    let active = pages.renderedWidgets(pageIndex: 0, keepsLoaded: keepsWeb)
    let paused = pages.renderedWidgets(pageIndex: 0, leavingPageIndex: 1, activity: .paused, keepsLoaded: keepsWeb)
    #expect(paused.map(\.widget.spec.id) == ["music", "docs"])
    #expect(paused.allSatisfy { !$0.shown })
    #expect(paused[0].widget.viewIdentity == active[0].widget.viewIdentity)
    #expect(pages.renderedWidgets(pageIndex: 0, activity: .unloaded, keepsLoaded: keepsWeb).isEmpty)
}
```

- [ ] **Step 2: Run them.** `swift test --filter "IdleTrackerTests|RenderedWidgetsTests"`. Expected: a compile failure for the missing names.
- [ ] **Step 3: Implement** the two interfaces. A widget with a problem is not kept while paused.
- [ ] **Step 4: Run the same filter.** Expected: PASS. Then run the full `swift test`: PASS, 0 warnings.
- [ ] **Step 5: Propose the commit** `Add the idle tracker`.

---

### Task 2: The grid follows the activity

**Files:**
- Modify: `Sources/LedgeWidgets/DashboardModel.swift`, `Sources/LedgeWidgets/GridView.swift`, `Sources/LedgeWidgets/LiveWebTiles.swift`
- Test: `Tests/LedgeWidgetsTests/DashboardModelTests.swift`, `Tests/LedgeWidgetsTests/LiveWebTilesTests.swift`

**Interfaces:**
- Consumes: `DashboardActivity`, `renderedWidgets(…activity:…)`.
- Produces: `DashboardModel.activity: DashboardActivity` (`public var`, observed, default `.active`); `LiveWebTiles.hasOpenWindow: Bool` (`public`).

- [ ] **Step 1: Write the failing tests**
  - `hasOpenWindowFollowsTheWindow`: with the fixtures of `openMovesTheViewToTheWindow`, expect `false`, then `true` after `tile.open()`, then `false` after `tile.windowClosed()`.
  - `idleKeepsPageAndLayout`: a model on page "B" gets `activity = .unloaded`, then `.active`. Expect `pageIndex == 1` and the same `layout`. While unloaded, `switchPage(.next)` still changes the page.
  - `idleRemovesTileFromTheViewTree` (`DashboardModelTests`): host a `GridView` in an `NSHostingView` in an ordered-out window, with one registered test widget. Its view adds 1 to a counter in `onAppear` and subtracts 1 in `onDisappear`. Expect 1 for `.active`, 0 for `.paused`, 1 again for `.active`. Give each wait a limit with the wait helper of `Tests/LedgeWidgetsTests/TestSupport.swift`; add one there if none exists.
- [ ] **Step 2: Run** `swift test --filter "DashboardModelTests|LiveWebTilesTests"`. Expected: a compile failure for `activity` and `hasOpenWindow`.
- [ ] **Step 3: Implement.** In `GridView.content`, pass `model.activity` to `renderedWidgets`, and draw no `EmptyCell` and no error text unless it is `.active`. In `body`, set `timerMenu = nil` in `.onChange(of: model.activity)`.
  Do not put the `ForEach` of the widgets in an `if`: a different branch gives new views, and a paused web tile then loads again.
- [ ] **Step 4: Run** the filter, then the full `swift test`. Expected: PASS, 0 warnings.
- [ ] **Step 5: Propose the commit** `Remove the tiles while the dashboard is idle`.

---

### Task 3: Feeds that can stop and start again

**Files:**
- Modify: `Sources/LedgeServices/CalendarService.swift`, `Sources/LedgeServices/AttentionReader.swift`
- Test: `Tests/LedgeServicesTests/CalendarServiceTests.swift`, `Tests/LedgeServicesTests/WeatherServiceTests.swift`

**Interfaces — Produces:** `CalendarService.start()` works again after `stop()`. A second `start()` with no `stop()` still does nothing. `WeatherService.start()` and `stop()` keep their signatures.

- [ ] **Step 1: Write the tests**
  - Calendar `restartAfterStopRefreshes`: start, wait for the first read, stop, post the change notification, and expect no new read. Change the fake items, start again, and expect the new value in `calendar.today` and no second access request.
  - Weather `restartAfterStopRefreshes`: start with one city, wait for its value, `await stop()`, call `didWake()`, and expect no new request. Start again, and expect one new forecast request.
- [ ] **Step 2: Run** `swift test --filter "CalendarServiceTests|WeatherServiceTests"`. Expected: the calendar test fails at the second start. The weather test can pass at once; then prove it with a mutation (remove `stopped = false` in `start()`), and restore the code.
- [ ] **Step 3: Implement.** In `CalendarService`, replace the `started` flag with `guard loop == nil`. In `AttentionReader.monitor`, return from the `catch` when `Task.isCancelled`, before the delete: an old task must not delete the topic of a new one. `GitHubService.monitor` already does this.
- [ ] **Step 4: Run** the filter, then the full `swift test`. Expected: PASS, 0 warnings.
- [ ] **Step 5: Propose the commit** `Let the calendar service start again after a stop`.

---

### Task 4: `IdleController`, the wiring and the guides

**Files:**
- Create: `Sources/LedgeCore/IdleMonitor.swift`, `Sources/LedgeShell/IdleController.swift`, `Tests/LedgeCoreTests/IdleMonitorTests.swift`
- Modify: `Sources/LedgeShell/AppDelegate.swift`, `Sources/LedgeShell/DisplayManager.swift`, `Sources/LedgeShell/SessionConditionsMonitor.swift`, `Sources/LedgeServices/LedgeLog.swift`, `README.md`, `guides/panel-checks.md`, `guides/web.md`

**Interfaces:**
- Consumes: all of Tasks 1 to 3.
- Produces:

```swift
/// LedgeCore. Joins the notifications with direct reads, so that a missed notification cannot hold the idle state.
public struct IdleMonitor: Sendable {
    public static let pollInterval: Duration = .seconds(30)
    public init()
    /// A sleep or wake notification.
    public mutating func displaysChanged(asleep: Bool)
    /// A direct read of the displays, at the start and at each poll. Nil when no display could be read: keep the last value.
    public mutating func displaysRead(asleep: Bool?)
    public mutating func update(hasTarget: Bool, simulatorShown: Bool, webWindowOpen: Bool, now: TimeInterval) -> DashboardActivity
}

/// LedgeShell.
@MainActor final class IdleController {
    var onChange: ((DashboardActivity) -> Void)?
    init(model: DashboardModel, hasTarget: @escaping () -> Bool, simulatorShown: @escaping () -> Bool, webWindowOpen: @escaping () -> Bool)
    func start()
    func refresh()
    func displaysChanged(asleep: Bool)
    func stop()
}
// DisplayManager:           var onTargetChange: (@MainActor () -> Void)?   // at the end of refresh()
// SessionConditionsMonitor: var onDisplaysAsleep: (@MainActor (Bool) -> Void)?   // from its two display observers
```

- [ ] **Step 1: Write the failing tests** in `IdleMonitorTests`, each with `hasTarget: true`:
  - `startWithSleepingDisplaysPauses`: `displaysRead(asleep: true)` with no notification gives `.paused`.
  - `wakeWithoutNotificationEndsIdle`: `displaysChanged(asleep: true)`, then `displaysRead(asleep: false)` gives `.active`.
  - `unknownReadKeepsTheState`: `displaysChanged(asleep: true)`, then `displaysRead(asleep: nil)` still gives `.paused`.
- [ ] **Step 2: Run** `swift test --filter IdleMonitorTests`. Expected: a compile failure. Implement `IdleMonitor` around `IdleTracker`, and run again. Expected: PASS.
- [ ] **Step 3: Implement `IdleController`.**
  - The direct read: `CGGetOnlineDisplayList`, then `CGDisplayIsAsleep`. The result is `true` when all online displays sleep, and nil for an empty list or an error.
  - `start()` reads and updates. While the activity is not `.active`, one task reads and updates each 30 s. It ends at `.active`. This task also causes the unload at 600 s.
  - On a change only: set `model.activity`, log the state at info level in a new category `idle`, and call `onChange`.
- [ ] **Step 4: Wire the inputs in `AppDelegate`.** Make the controller only when `mode.makesPanel`. Call `refresh()` from `onTargetChange`, from `setSimulatorShown`, and after the close button of the simulator (on the next main-actor turn, because `isVisible` is still true in `windowWillClose`). Connect `onDisplaysAsleep`. Call `start()` after the simulator exists or is skipped.
- [ ] **Step 5: Wire the feeds in `AppDelegate`.** Move the GitHub, attention and calendar start code of the layout callback to `updateFeeds()`. It keeps the wanted state of the last layout, and runs a feed only when it is wanted and the activity is not idle. Call it from the layout callback and from `onChange`.
  - `.paused` and `.unloaded` are both idle for the feeds. Call `calendar.stop()` for idle.
  - Weather: put `start()` and `stop()` on the serial `weatherApply` chain, so that the last change wins.
  - In `applicationShouldTerminate`, call `idleController.stop()` first, and await the `weatherApply` chain before `weather.stop()`. Else a queued start can revive the loop.
- [ ] **Step 6: Update the guides.** README: a short "Idle mode" part with the three states, what stops, and what stays on; also that scripts read old `weather.` values while idle. `guides/web.md`, web tile: the page unloads after 10 minutes of idle, playback stops, and it loads again at wake; "Open Web Tile" is not available while the tile is unloaded. `guides/panel-checks.md`:
  - Let the displays sleep, then wake them after 1 minute: all tiles come back, and the web page did not load again.
  - Wake them after 11 minutes: the web page loads again and stays signed in.
  - Unplug the Edge, wait 1 minute, plug it in: the dashboard comes back.
  - With "Unlock Edge" on, sleep and wake: the panel is on the same Space.
  - During display sleep, a timer end still shows its notification, and a Claude hook still updates its session.
- [ ] **Step 7: Run the full `swift test`.** Expected: PASS, 0 warnings. Then propose the commit `Stop the dashboard while nobody can see it`.
- [ ] **Step 8: Measure, after the owner agrees to replace the app that runs.** Build with `CODESIGN_IDENTITY="Ledge Signing" make app`. With the displays asleep for 11 minutes, read `ps -o time=` of Ledge twice, 60 s apart. Expected: less than 1.2 s of CPU time. Expected also: the WebContent processes of the old start time are gone. Put the numbers in the PR body.
