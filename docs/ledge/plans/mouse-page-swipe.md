# Page Change with the Mouse — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A horizontal mouse drag, a thumb-wheel scroll and a trackpad swipe change the dashboard page, as a touch swipe does.

**Architecture:** A pure `PointerPager` state machine in `LedgeCore` decides, for each mouse or scroll event, to pass it, drop it, cancel the press or change the page.
A thin `PointerPagerHost` in `LedgeShell` converts `NSEvent`s for the pager. `DashboardPanel` and `SimulatorWindow` call it from `sendEvent(_:)`.
Touch marks its posted mouse events with high event numbers, so that the pager passes them.

**Tech Stack:** Swift 6 (strict concurrency), AppKit, Swift Testing.

**Spec:** `docs/ledge/specs/mouse-page-swipe.md` (branch `alan/design-docs`).

## Global Constraints

- Work on the branch `alan/mouse-page-swipe`, in the worktree `.worktrees/mouse-page-swipe`, from `origin/main`.
- Ask the owner before each commit and each push. Subagents leave their work uncommitted. The lead commits.
- Commit messages: short, imperative, sentence case, no prefix. No AI co-author lines.
- `swift test` passes with 0 warnings before each proposed commit.
- Swift Testing only. One plain comment line above each test says what it checks.
- `LedgeCore` never calls `Date()` or reads a clock. Times come in with the event.
- The dashboard never takes keyboard focus. Do not change `canBecomeKey` or `canBecomeMain`.
- Do not stop or replace the app that runs. Check the shell work with `LEDGE_HOME=<temp> LEDGE_SIMULATOR=1 .build/debug/LedgeShell`.
- Swipe rule from touch: slop `TouchTuning.slop` (10), axis ratio `TouchTuning.axisRatio` (1.5), distance `TouchTuning.swipeDistance` (120). Multiply each by `unit`.
- Drag to the left (negative dx) gives `.next`. Drag to the right gives `.previous`. Scroll uses the same sign of `scrollingDeltaX`.
- Scroll limits **[call]**: precise deltas 60 points, line deltas 1 line. Plain-wheel gesture gap 0.3 s.
- Prose in ASD-STE100 Simplified Technical English (README, comments, commits, PR).

## Review Focus

1. A SwiftUI button that runs its own mouse tracking loop would not send its drag through `sendEvent`. Expected: a drag that starts on a button still changes the page. Check by hand in Task 3, on a button and on a web tile.
2. A touch swipe on the Edge. Expected: one page change, not two. Test: `touchEventNumbersPass` (Task 1) and the manual check in Task 3.
3. A vertical trackpad scroll with a small sideways noise in a web tile. Expected: the web page scrolls, and no page changes. Test: `verticalScrollPasses` and `noisyVerticalGesturePasses` (Task 2).
4. A fast thumb-wheel spin for 2 s with no pause. Expected: one page change only. Test: `wheelBurstChangesOnePage` (Task 2).
5. The simulator window at a small size. Expected: the swipe distance scales with `unit`, so a short drag in the simulator still changes the page. Test: `distanceScalesWithUnit` (Task 1).

---

### Task 1: `PointerPager` mouse drag, and the touch event mark

**Files:**
- Create: `Sources/LedgeCore/PointerPager.swift`
- Test: `Tests/LedgeCoreTests/PointerPagerTests.swift`

**Interfaces:**
- Produces:

```swift
public struct PointerDecision: Sendable, Equatable {
    public var forward: Bool          // false: the window drops the event
    public var cancelPress: Bool      // true: send a mouse-up far outside each widget first
    public var page: PageTarget?      // .next or .previous
    public static let pass: PointerDecision      // forward: true
    public static let drop: PointerDecision      // forward: false
}

public enum TouchEventNumbers {
    /// Event numbers at or above this value come from `PanelTouchSink`.
    public static let base = 1 << 40
    public static func isTouch(_ eventNumber: Int) -> Bool
}

public struct PointerPager {
    public init()
    /// `point` has a top-left origin in the window content.
    public mutating func mouseDown(at point: CGPoint, unit: CGFloat, onDragTarget: Bool) -> PointerDecision
    public mutating func mouseDragged(to point: CGPoint) -> PointerDecision
    public mutating func mouseUp(at point: CGPoint) -> PointerDecision
}
```

States: idle, passing (slider or vertical drag), pending(start), swiping(start).
At the slop, horizontal gives `cancelPress: true, forward: false` and the state `swiping`. Each later drag event is `.drop`.
The mouse-up of a swipe is never forwarded. It carries `page` when `|dx| ≥ 120 × unit`.
A mouse-up past the slop with no drag sample in between follows the same rule as `TouchInterpreter` `.pressing`: horizontal gives cancel and the page.

- [ ] **Step 1: Write the failing tests**

Tests (assertions with `unit: 1` unless stated):
- `shortDragPasses`: down (100,100), drag (105,100), up (105,100) → each `.pass`.
- `horizontalDragCancelsAndDrops`: down (500,100), drag (489,100) → `forward == false, cancelPress == true`; drag (300,100) → `.drop`.
- `leftSwipeGivesNext`: down (500,100), drag (489,100), up (380,100) → `forward == false, page == .next`.
- `rightSwipeGivesPrevious`: down (100,100), drag (111,100), up (220,100) → `page == .previous`.
- `shortSwipeChangesNothing`: down (500,100), drag (489,100), up (381,100) → `forward == false, page == nil`.
- `verticalDragPasses`: down (100,100), drag (100,120), drag (300,125), up (300,125) → each `.pass`.
- `diagonalUnderRatioIsVertical`: down (100,100), drag (114,110) → `.pass` (14 < 1.5 × 10).
- `sliderDragPasses`: down with `onDragTarget: true` at (500,100), drag (300,100), up (300,100) → each `.pass`.
- `fastFlickWithNoDragSample`: down (500,100), up (370,100) → `forward == false, cancelPress == true, page == .next`.
- `distanceScalesWithUnit`: `unit: 0.5`, down (500,100), drag (494,100), up (439,100) → `page == .next`. With `unit: 1` the same points give `.pass`, `.pass`, then `forward == false, cancelPress == true, page == nil` (61 < 120).
- `newDownResetsState`: a swipe, then a down and up at one point → `.pass`, `.pass`.
- `touchEventNumbersPass`: `isTouch(base)` and `isTouch(base + 5)` are true; `isTouch(base - 1)` and `isTouch(0)` are false.

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter PointerPagerTests`
Expected: build failure, `cannot find 'PointerPager' in scope`.

- [ ] **Step 3: Implement `PointerPager` drag handling and `TouchEventNumbers` in `Sources/LedgeCore/PointerPager.swift`**

Reuse `TouchTuning` for the slop, the axis ratio and the distance. Do not copy the values.

- [ ] **Step 4: Run the tests and make sure they pass**

Run: `swift test --filter PointerPagerTests`
Expected: all pass, 0 warnings.

- [ ] **Step 5: Propose the commit to the owner**

`Add the pointer pager for a page change with a mouse drag`

### Task 2: `PointerPager` horizontal scroll

**Files:**
- Modify: `Sources/LedgeCore/PointerPager.swift`
- Test: `Tests/LedgeCoreTests/PointerPagerTests.swift`

**Interfaces:**
- Consumes: `PointerPager`, `PointerDecision` from Task 1.
- Produces:

```swift
public enum ScrollGesturePhase: Sendable, Equatable { case none, began, changed, ended }

public struct ScrollSample: Sendable, Equatable {
    public var dx: CGFloat, dy: CGFloat
    public var precise: Bool                 // NSEvent.hasPreciseScrollingDeltas
    public var phase: ScrollGesturePhase     // from NSEvent.phase; .none when empty
    public var momentum: Bool                // NSEvent.momentumPhase is not empty
    public var time: TimeInterval            // NSEvent.timestamp
    public init(dx: CGFloat, dy: CGFloat, precise: Bool, phase: ScrollGesturePhase, momentum: Bool, time: TimeInterval)
}

extension PointerPager {
    public static let wheelGap: TimeInterval = 0.3
    public static let preciseLimit: CGFloat = 60
    public static let lineLimit: CGFloat = 1
    public mutating func scroll(_ sample: ScrollSample) -> PointerDecision
}
```

Rules:
- An event is horizontal when `|dx| ≥ 1.5 × |dy|` and `dx != 0`.
- Pass each event with phase `.began` or `.ended`, also when horizontal. WebKit then sees each gesture start and end.
- Drop a horizontal `.changed`, `.none` or momentum event. Pass each vertical event.
- A gesture starts at `.began`, or at a `.none` event more than `wheelGap` after the last `.none` event. It ends at `.ended`.
- Momentum events never add to the sum, and never start a gesture.
- Sum the `dx` of the dropped horizontal events. At the first time that `|sum| ≥` the limit, the decision carries `page` (negative sum gives `.next`). The gesture then gives no other page.

- [ ] **Step 1: Write the failing tests**

- `trackpadSwipeChangesOnePage`: began (0,0), then 10 changed events of dx −10, then ended → `.began` and `.ended` give `.pass`; the 6th changed gives `page == .next`; no other event gives a page; each changed is `forward == false`.
- `trackpadRightGivesPrevious`: began, 7 changed of dx +10 → the 6th gives `.previous`.
- `momentumAfterSwipeDropsWithNoPage`: after `trackpadSwipeChangesOnePage`, 5 momentum events of dx −20 → each `.drop`, no page.
- `verticalScrollPasses`: began, changed (dx 2, dy −15) ×5, ended → each `.pass`, no page.
- `noisyVerticalGesturePasses`: changed (dx 4, dy 3) → `.pass` (4 < 4.5).
- `wheelStepChangesPage`: `.none`, precise false, dx −1, time 0 → `forward == false, page == .next`.
- `wheelBurstChangesOnePage`: 20 `.none` line events of dx −1 at 0.1 s steps → only the first gives a page.
- `wheelPauseStartsNewGesture`: dx −1 at 0, then dx −1 at 0.31 → both give `.next`. At 0.29 instead → the second gives no page.
- `smoothWheelUsesPreciseLimit`: `.none`, precise true, dx −20 at 0, 0.05, 0.10 → the third gives `.next`.
- `wheelRightGivesPrevious`: `.none`, line, dx +1 → `.previous`.

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter PointerPagerTests`
Expected: build failure, `cannot find 'ScrollSample' in scope`.

- [ ] **Step 3: Implement `scroll(_:)` in `Sources/LedgeCore/PointerPager.swift`**

- [ ] **Step 4: Run the tests and make sure they pass**

Run: `swift test --filter PointerPagerTests`
Expected: all pass, 0 warnings.

- [ ] **Step 5: Propose the commit to the owner**

`Change the page with a horizontal scroll`

### Task 3: Shell wiring, README and manual check

**Files:**
- Create: `Sources/LedgeShell/PointerPagerHost.swift`
- Modify: `Sources/LedgeShell/DashboardPanel.swift`, `Sources/LedgeShell/SimulatorWindow.swift`
- Modify: `Sources/LedgeShell/PanelTouchSink.swift` (event numbers)
- Modify: `Sources/LedgeShell/AppDelegate.swift:255` and `:316`
- Modify: `README.md` (the "Swipe" text near line 576, and the "Manual panel checklist")

**Interfaces:**
- Consumes: `PointerPager`, `ScrollSample`, `TouchEventNumbers` (Tasks 1–2); `DragTargets.contains`, `GridMetrics`, `PageSwitching`; `DashboardModel.layout`, `.pageIndex`.
- Produces:

```swift
@MainActor final class PointerPagerHost {
    init(window: NSWindow, model: DashboardModel)
    /// Returns false when the window must drop the event.
    func filter(_ event: NSEvent) -> Bool
}
// In DashboardPanel and SimulatorWindow:
var pointerFilter: ((NSEvent) -> Bool)?
override func sendEvent(_ event: NSEvent)   // drops the event when pointerFilter returns false
```

Host rules:
- Handle `.leftMouseDown`, `.leftMouseDragged`, `.leftMouseUp` and `.scrollWheel`. Each other event type passes.
- An event with `TouchEventNumbers.isTouch(event.eventNumber)` passes, and does not go to the pager.
- Point: `locationInWindow` converted to a top-left origin in `contentView.bounds`.
  `unit` and the slider check come from `GridMetrics(container: contentView.bounds.size, grid: layout.grid)`.
- For `cancelPress`, build a `.leftMouseUp` at (−10000, −10000) with the next touch event number, and call `window.sendEvent` with it at once.
- For `page`, call `try? model.switchPage(target)`, and log `LedgeLog.touch.info("pointer page")`.
- `PanelTouchSink.eventNumber` starts at `TouchEventNumbers.base`.
- One host for each window. The spec says one shared pager. Record this departure in `docs/ledge/plans/mouse-page-swipe-deviations.md`, because a drag cannot cross two windows.

- [ ] **Step 1: Implement the host, the two `sendEvent` overrides, the event numbers and the wiring in `AppDelegate`**

- [ ] **Step 2: Run the full suite**

Run: `swift test`
Expected: all pass, 0 warnings. Put the count in the task report.

- [ ] **Step 3: Check by hand in an isolated simulator**

Run: `swift build && home=$(mktemp -d) && cp ~/.config/ledge/layout.json $home/ && LEDGE_HOME=$home LEDGE_SIMULATOR=1 .build/debug/LedgeShell & pid=$!`
Check each item, then `kill $pid`:
- A mouse drag to the left on empty space shows the next page. A drag to the right shows the previous page.
- A drag that starts on a button changes the page, and the button does not fire.
- A drag that starts on a web tile changes the page, and selects no text.
- A drag on a slider moves the slider, and does not change the page.
- One thumb-wheel move changes one page. A two-finger trackpad swipe changes one page.
- A vertical scroll in a web tile scrolls the web page.
- `/usr/bin/log show --last 5m --info --predicate 'subsystem == "io.github.alanjose10.Ledge" && category == "touch"'` shows `pointer page`.

Report each result. If the wheel limits feel wrong, change them, and record the new values in the deviations log.

- [ ] **Step 4: Update the README**

Add the mouse drag, the thumb wheel and the trackpad to the "Swipe" text. Add these checklist items: thumb wheel on the Edge, mouse drag on a button and on a web tile, slider drag, and a touch swipe that changes one page only.

- [ ] **Step 5: Propose the commit to the owner, then the draft PR**

Commit: `Change the page with a mouse drag on the dashboard`
PR: `GH_TOKEN="$(gh auth token --user alanjose10)" gh pr create --draft --repo alanjose10/ledge`, with the test count and the warning count in the body.

### Task 4: Page indicator pill (spec §7)

**Files:**
- Create: `Sources/LedgeCore/PageIndicator.swift`, `Tests/LedgeCoreTests/PageIndicatorTests.swift`
- Create: `Sources/LedgeWidgets/PageIndicatorView.swift`
- Modify: `Sources/LedgeWidgets/GridView.swift` (overlay at the bottom center of `metrics.canvas`)
- Modify: `Tests/LedgeWidgetsTests/SnapshotTests.swift` (one picture of the pill alone), `README.md`

**Interfaces:**
- Produces:

```swift
public struct PageIndicatorContent: Sendable, Equatable {
    public enum Marks: Sendable, Equatable {
        case dots(count: Int, current: Int)
        case count(String)          // "3 / 12"
    }
    public let marks: Marks
    public let name: String         // cut to nameLimit characters
}

public enum PageIndicator {
    public static let shownSeconds: TimeInterval = 1.5
    public static let maxDots = 10
    public static let nameLimit = 40
    /// nil when there are fewer than 2 pages, or `current` is not a page index.
    public static func content(pageNames: [String], current: Int) -> PageIndicatorContent?
}
```

View rules:
- `GridView` shows the pill when `model.pageIndex` changes (`onChange`), not at the first draw. A `.task(id:)` with a token hides it after `PageIndicator.shownSeconds`. A new change starts the time again. The fade out takes about 0.3 s.
- The pill has `allowsHitTesting(false)` and takes no focus. Colors: `WidgetTheme.tileColor` pill, `primary` current dot and name, `tertiary` other dots. Each size is a multiple of `metrics.unit`.

- [ ] **Step 1: Write the failing tests** in `PageIndicatorTests`:
  - `nilForOnePage`: `["A"]`, current 0 → nil. `[]` → nil.
  - `nilForBadIndex`: `["A","B"]`, current 2 → nil; current −1 → nil.
  - `dotsForTwoPages`: `["Work","Home"]`, current 1 → `.dots(count: 2, current: 1)`, name `"Home"`.
  - `dotsUpToTen`: 10 pages, current 9 → `.dots(count: 10, current: 9)`.
  - `countAboveTen`: 12 pages, current 2 → `.count("3 / 12")`.
  - `nameIsCut`: a name of 60 characters → a name of at most 40 characters that starts with the first 39 characters of the original.
- [ ] **Step 2: Run `swift test --filter PageIndicatorTests`.** Expected: build failure, `cannot find 'PageIndicator' in scope`.
- [ ] **Step 3: Implement `PageIndicator.content` in `Sources/LedgeCore/PageIndicator.swift`.** Use `BoundedText.cut(_:max:)`.
- [ ] **Step 4: Run the tests.** Expected: all pass.
- [ ] **Step 5: Add `PageIndicatorView` and the `GridView` overlay.** Add one snapshot of the pill alone (3 dots, current 2, name "Work", and a 12-page count case) to `SnapshotTests`, and name the PNG files in the report.
- [ ] **Step 6: Update the README** (the page text and one "Manual panel checklist" item: a page change shows the pill for about 1.5 s; a tap under the pill reaches the tile).
- [ ] **Step 7: Run the full `swift test`.** Expected: all pass, 0 warnings. Run `LEDGE_SNAPSHOT_DIR=$(mktemp -d) swift test --filter SnapshotTests` and give the PNG paths.
