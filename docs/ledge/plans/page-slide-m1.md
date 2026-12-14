# Page Slide M1 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** At each page change, the old page slides out and the new page slides in, in 0.3 s.

**Architecture:** A pure `PageSlide` value type in `LedgeCore` gives the slide direction and the target x offset of each page that shows.
`renderedWidgets` also gives the widgets of the old page until the slide ends. `DashboardModel` records the direction of each change.
`GridView` puts an x offset on each widget and empty cell in the one `ForEach`, animates the offsets, and clips to the canvas.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI, Swift Testing.

**Spec:** `docs/ledge/specs/page-slide.md` §4 (branch `alan/design-docs`).

## Global Constraints

- Work on the branch `alan/page-slide`, in the worktree `.worktrees/page-slide`, from `origin/main`.
- Ask the owner before each commit and each push. Subagents leave their work uncommitted. The lead commits.
- Commit messages: short, imperative, sentence case, no prefix. No AI co-author lines.
- `swift test` passes with 0 warnings before each proposed commit.
- Swift Testing only. One plain comment line above each test says what it checks.
- Each widget stays in the one `ForEach` of `GridView`, keyed by `widget.viewIdentity`. Do not add a parent container for each page: a web tile then reloads.
- The motion: `.spring(duration: 0.3, bounce: 0)`.
- Direction: `.next` is forward, `.previous` is backward, also at the wrap. `.index` and `.name`: a higher index is forward.
- Forward: the new page comes in from the right (start offset +1) and the old page goes to −1. Backward: the opposite. Offsets are in canvas widths.
- No slide at a layout reload, and no slide with "Reduce motion" on.
- In a second change during a slide, the direction of the new change wins (spec §4.1).
- The dashboard never takes keyboard focus. Do not change `canBecomeKey` or `canBecomeMain`.
- Do not stop or replace the app that runs. Check the UI with `LEDGE_HOME=<temp> LEDGE_SIMULATOR=1 .build/debug/LedgeShell`.
- Prose in ASD-STE100 Simplified Technical English (README, comments, commits, PR).

## Review Focus

1. A layout reload during a slide that removes pages. Expected: no crash, and the slide ends at once. Test: `leavingPageOutOfRangeIsIgnored` (Task 2) and `reloadDuringSlideEndsIt` (Task 1).
2. Two fast `.next` swipes on a two-page layout. Expected: the first page jumps to the right edge and comes in from the right. Test: `doubleNextOnTwoPagesJumps` (Task 1).
3. A page change to the page that shows now (`ledgectl page Main` on Main). Expected: no slide and no state change. Test: `changeToCurrentPageDoesNothing` (Task 1).
4. A late "slide ended" from an earlier slide, after a second change. Expected: it does not remove the old page of the new slide. Test: `staleEndIsIgnored` (Task 1).
5. A kept web tile on a page that is not in the slide. Expected: it stays hidden (`shown` false) during the slide. Test: `keptTileOnThirdPageStaysHidden` (Task 2).

---

### Task 1: `PageSlide` in `LedgeCore`

**Files:**
- Create: `Sources/LedgeCore/PageSlide.swift`
- Test: `Tests/LedgeCoreTests/PageSlideTests.swift`

**Interfaces:**
- Produces:

```swift
public enum SlideDirection: Sendable, Equatable {
    case forward, backward
    /// The offset where a new page starts, in canvas widths: +1 (right) for forward, −1 (left) for backward.
    public var entrySide: Double { get }
}

public struct PageSlide: Sendable, Equatable {
    /// Nil when no slide is necessary: the same index, or a change with no direction.
    public static func direction(from: Int, to: Int, target: PageTarget) -> SlideDirection?

    public private(set) var current: Int
    /// The page that goes out, until the slide ends.
    public private(set) var leaving: Int?
    /// The end offset of each page that shows: 0 for `current`, −entrySide for `leaving`.
    public private(set) var targets: [Int: Double]
    /// A new value for each change. `end(token:)` with an older value does nothing.
    public private(set) var token: Int

    public init(current: Int)
    /// Starts a slide to `page`. Returns the offsets to set with no animation before the animation to `targets`.
    /// With a nil direction, the change is at once: `leaving` becomes nil and the result is empty.
    public mutating func change(to page: Int, direction: SlideDirection?) -> [Int: Double]
    public mutating func end(token: Int)
}
```

The spec gives the page count to the direction function. The count is not necessary, because `.next` and `.previous` give the direction and the wrap needs no count.

- [ ] **Step 1: Write the failing tests**

Use pages A = 0, B = 1, C = 2. Each test below has one comment line above it.

```swift
// .next and .previous give their direction, also at the wrap.
@Test func nextAndPreviousGiveTheirDirection()
//   direction(from: 0, to: 1, target: .next) == .forward
//   direction(from: 2, to: 0, target: .next) == .forward      (wrap slides on)
//   direction(from: 0, to: 2, target: .previous) == .backward (wrap slides on)
//   direction(from: 1, to: 0, target: .previous) == .backward

// .index and .name use the page order.
@Test func indexAndNameUsePageOrder()
//   direction(from: 0, to: 2, target: .index(2)) == .forward
//   direction(from: 2, to: 0, target: .index(0)) == .backward
//   direction(from: 2, to: 1, target: .name("B")) == .backward

// The same index gives no slide, also for .next on a one-page layout.
@Test func sameIndexGivesNoDirection()
//   direction(from: 0, to: 0, target: .next) == nil

// A forward slide puts the new page at the right edge and sends the old page to the left.
@Test func forwardSlide()
//   var s = PageSlide(current: 0); s.targets == [0: 0]
//   s.change(to: 1, direction: .forward) == [1: 1]
//   s.current == 1, s.leaving == 0, s.targets == [1: 0, 0: -1]

// The end of the slide removes the old page.
@Test func endRemovesTheOldPage()
//   after forwardSlide: s.end(token: s.token) → s.leaving == nil, s.targets == [1: 0]

// A late end from an earlier slide does nothing.
@Test func staleEndIsIgnored()
//   A→B forward, let first = s.token, B→C forward, s.end(token: first)
//   → s.leaving == 1, s.targets == [2: 0, 1: -1]

// A second forward change sends the page that came in out, and the first old page goes away.
@Test func secondForwardChange()
//   A→B forward, then s.change(to: 2, direction: .forward) == [2: 1]
//   s.leaving == 1, s.targets == [2: 0, 1: -1]

// A reversed change brings the old page back from where it is, with no jump.
@Test func reversedChangeContinues()
//   A→B forward, then s.change(to: 0, direction: .backward) == [:]
//   s.current == 0, s.leaving == 1, s.targets == [0: 0, 1: 1]

// Two .next changes on two pages make the first page jump to the right edge.
@Test func doubleNextOnTwoPagesJumps()
//   A→B forward, then s.change(to: 0, direction: .forward) == [0: 1]
//   s.leaving == 1, s.targets == [0: 0, 1: -1]

// A change with no direction ends the slide at once.
@Test func reloadDuringSlideEndsIt()
//   A→B forward, then s.change(to: 2, direction: nil) == [:]
//   s.current == 2, s.leaving == nil, s.targets == [2: 0]

// A change to the page that shows now does nothing.
@Test func changeToCurrentPageDoesNothing()
//   A→B forward, let before = s; s.change(to: 1, direction: .forward) == [:]; s == before
```

- [ ] **Step 2: Run the tests and make sure that they fail**

Run: `swift test --filter PageSlideTests`
Expected: FAIL, `PageSlide` is not defined.

- [ ] **Step 3: Implement `PageSlide` in `Sources/LedgeCore/PageSlide.swift`**

The rule for `change(to:direction:)` with a direction `d` (spec §4.1):
1. If `page == current`, return `[:]` and change nothing.
2. The old `current` becomes `leaving`, with target `−d.entrySide`. It continues from where it is, so it is not in the result.
3. If `page` is the old `leaving` and its target has the same sign as `d.entrySide`, it continues: it is not in the result.
   Otherwise the result holds `[page: d.entrySide]`.
4. `targets` becomes `[page: 0, leaving: −d.entrySide]`. Each other page leaves `targets`. `token` increases by 1.

- [ ] **Step 4: Run the tests and make sure that they pass**

Run: `swift test --filter PageSlideTests`
Expected: PASS, 11 tests.

- [ ] **Step 5: Ask the owner, then commit**

`git add Sources/LedgeCore/PageSlide.swift Tests/LedgeCoreTests/PageSlideTests.swift`
Message: `Add the page slide state`

---

### Task 2: The old page in `renderedWidgets`

**Files:**
- Modify: `Sources/LedgeCore/RenderedWidget.swift`
- Modify: `Sources/LedgeWidgets/GridView.swift:70` (the call site only, so that the build passes)
- Test: `Tests/LedgeCoreTests/RenderedWidgetsTests.swift`

**Interfaces:**
- Consumes: nothing from Task 1.
- Produces:

```swift
public struct RenderedWidget: Sendable, Equatable {
    public var widget: PlacedWidget
    /// The index of the page that holds the widget.
    public var page: Int
    public var shown: Bool
    public init(widget: PlacedWidget, page: Int, shown: Bool)
}

extension ValidatedLayout {
    /// `leavingPageIndex` is the page that goes out in a slide. All its widgets show until the slide ends.
    /// A value out of range, or equal to `pageIndex`, is ignored.
    public func renderedWidgets(
        pageIndex: Int, leavingPageIndex: Int? = nil, keepsLoaded: (String) -> Bool
    ) -> [RenderedWidget]
}
```

- [ ] **Step 1: Write the failing tests** (in `RenderedWidgetsTests`, with its `placed` and `layout` helpers)

```swift
// During a slide, each widget of the old page shows, also a widget that is not kept.
@Test func oldPageShowsDuringSlide()
//   pages: [[music (web), clock]], [[timer]]
//   renderedWidgets(pageIndex: 1, leavingPageIndex: 0, ...)
//   ids == ["music", "clock", "timer"], shown == [true, true, true], page == [0, 0, 1]

// A kept web tile on a page that is not in the slide stays hidden.
@Test func keptTileOnThirdPageStaysHidden()
//   pages: [[clock]], [[timer]], [[docs (web)]]
//   renderedWidgets(pageIndex: 1, leavingPageIndex: 0, ...)
//   docs: shown == false, page == 2

// A leaving page out of range, or equal to the current page, is ignored.
@Test func leavingPageOutOfRangeIsIgnored()
//   pages: [[clock]], [[timer]]
//   leavingPageIndex 5, -1 and 1 (with pageIndex 1) each give the same list as leavingPageIndex nil
```

Add `page` to the expectations of one existing test, `otherPagesGiveOnlyKeptWidgetsHidden`: `page == [0, 1, 1]`.

- [ ] **Step 2: Run the tests and make sure that they fail**

Run: `swift test --filter RenderedWidgetsTests`
Expected: FAIL, no argument `leavingPageIndex` and no member `page`.

- [ ] **Step 3: Implement the change in `RenderedWidget.swift`, and pass `leavingPageIndex: nil` at `GridView.swift:70`**

A widget on `pageIndex` or on a valid `leavingPageIndex` gets `shown: true`. The rule for other pages stays the same.

- [ ] **Step 4: Run the tests and make sure that they pass**

Run: `swift test`
Expected: all pass, 0 warnings.

- [ ] **Step 5: Ask the owner, then commit**

Message: `Keep the old page in the widget list during a slide`

---

### Task 3: The direction in `DashboardModel`

**Files:**
- Modify: `Sources/LedgeWidgets/DashboardModel.swift`
- Test: `Tests/LedgeWidgetsTests/DashboardModelTests.swift`

**Interfaces:**
- Consumes: `PageSlide.direction(from:to:target:)`, `SlideDirection` (Task 1).
- Produces:

```swift
/// The direction of the last change of `pageIndex`. Nil after a layout reload.
public private(set) var slideDirection: SlideDirection?
```

Set `slideDirection` before `pageIndex` changes, so that an observer of `pageIndex` reads the new value.

- [ ] **Step 1: Write the failing tests**

```swift
// Each switch records the direction of its target, also at the wrap.
@Test func switchRecordsTheDirection()
//   pages A, B, C. .next → .forward; .index(0) from 1 → .backward; .previous from 0 → .backward (to 2);
//   .next from 2 → .forward (to 0); .name("C") from 0 → .forward

// A reload that changes the page records no direction.
@Test func reloadRecordsNoDirection()
//   pages A, B, C; .next → .forward; apply(layout: pages ["X", "Y"]) → pageIndex == 0, slideDirection == nil
```

- [ ] **Step 2: Run the tests and make sure that they fail**

Run: `swift test --filter DashboardModelTests`
Expected: FAIL, no member `slideDirection`.

- [ ] **Step 3: Implement it in `DashboardModel.swift`**

`switchPage` computes the new index first, sets `slideDirection` from `PageSlide.direction(from:to:target:)`, then sets `pageIndex`. `apply(layout:error:)` sets `slideDirection = nil` before it changes `pageIndex`.

- [ ] **Step 4: Run the tests and make sure that they pass**

Run: `swift test`
Expected: all pass, 0 warnings.

- [ ] **Step 5: Ask the owner, then commit**

Message: `Record the slide direction of each page change`

---

### Task 4: The slide in `GridView`

**Files:**
- Modify: `Sources/LedgeWidgets/GridView.swift`

**Interfaces:**
- Consumes: `PageSlide`, `SlideDirection` (Task 1), `renderedWidgets(pageIndex:leavingPageIndex:keepsLoaded:)`, `RenderedWidget.page` (Task 2), `DashboardModel.slideDirection` (Task 3).

No automatic test can see the motion. The logic is in Tasks 1 to 3. This task is glue.

- [ ] **Step 1: Add the slide state to `GridView`**

- `@State private var slide = PageSlide(current: 0)` and `@State private var offsets: [Int: Double] = [:]`, the offsets that the views use.
- `@Environment(\.accessibilityReduceMotion) private var reduceMotion`.
- The current page is always `model.pageIndex`. The old page is `slide.leaving`.
- `.onAppear { slide = PageSlide(current: model.pageIndex) }`. Without it, a panel that opens on page 2 does not slide at its first change to page 0.

- [ ] **Step 2: Start a slide at each page change**

In the existing `.onChange(of: model.pageIndex)`, before the pill code:
1. `let direction = reduceMotion ? nil : model.slideDirection`.
2. `let jumps = slide.change(to: model.pageIndex, direction: direction)`.
3. With no animation (`Transaction` with `disablesAnimations = true`): keep the entries of `offsets` whose page is in `slide.targets`, then merge `jumps` into them.
4. If `direction` is nil: set `offsets = slide.targets` with no animation, and stop.
5. Otherwise, in the next main-actor turn (`Task { @MainActor in ... }`), so that step 3 draws first:
   `withAnimation(.spring(duration: 0.3, bounce: 0), completionCriteria: .logicallyComplete) { offsets = slide.targets } completion: { endSlide(token) }`.
   `endSlide(_:)` calls `slide.end(token:)` and sets `offsets = slide.targets`.
6. Fallback: a `.task(id: slide.token)` that waits 1 s, then calls `endSlide(slide.token)`. The token makes a second end harmless.

Also add `.onChange(of: model.layout)`: `slide.change(to: model.pageIndex, direction: nil)` and `offsets = slide.targets`, with no animation.

- [ ] **Step 3: Draw the two pages with offsets, and clip**

- Call `renderedWidgets(pageIndex: model.pageIndex, leavingPageIndex: slide.leaving, ...)`.
- On each widget, after `.placed(in:)`: `.offset(x: CGFloat(offsets[entry.page] ?? 0) * metrics.canvas.width)`.
- `allowsHitTesting` is true only for `entry.shown && entry.page == model.pageIndex`. `tileIsShown` stays `entry.shown`.
- Empty cells: draw them for the current page and for `slide.leaving`. Key each one by a `Hashable` struct of the page index and the `GridFrame`. Give each the offset of its page.
- Clip the widgets and the empty cells to `metrics.canvas`, for example with `.clipShape` of a `Shape` that gives `Path(metrics.canvas)`. The pill overlay stays outside the clip.

- [ ] **Step 4: Build and run the tests**

Run: `swift build 2>&1 | grep -c 'warning:'` → `0`. Then `swift test` → all pass, 0 warnings.
Run: `LEDGE_SNAPSHOT_DIR=$(mktemp -d) swift test --filter SnapshotTests`. Open each PNG. Each page looks as on `main`.

- [ ] **Step 5: Check the slide in the simulator**

Run `LEDGE_HOME=$(mktemp -d) LEDGE_SIMULATOR=1 .build/debug/LedgeShell` with a layout of three pages and one web tile.
Use `LEDGE_HOME=<same> .build/debug/ledgectl page next`, `page previous`, `page <name>`, and a mouse drag.
Expected: each change slides in the correct direction. The web tile does not reload. The pill does not move. No tile shows outside the canvas.
Do not stop the owner's app.

- [ ] **Step 6: Ask the owner, then commit**

Message: `Slide the pages at a page change`

---

### Task 5: README and checklist

**Files:**
- Modify: `README.md` (section "Page indicator" or a new section "Page slide" after it, and "Manual panel checklist")

- [ ] **Step 1: Write the README text**

- A page change slides: the old page goes out and the new page comes in, in 0.3 s. Each source slides.
- `.next` comes in from the right, also from the last page to the first page. `.previous` comes in from the left. A page name or index uses the page order.
- A layout reload does not slide. With "Reduce motion" on in macOS, no page change slides.
- Nothing new leaves the Mac. No new config field.

- [ ] **Step 2: Add the checklist items of spec §4.5 to "Manual panel checklist"**

- [ ] **Step 3: Run `swift test`**

Expected: all pass, 0 warnings.

- [ ] **Step 4: Ask the owner, then commit**

Message: `Describe the page slide in the README`

---

### After the tasks

- Run the full `swift test` and put the test count and the warning count in the PR body.
- Push `alan/page-slide` and open a draft PR, after the owner agrees:
  `GH_TOKEN="$(gh auth token --user alanjose10)" gh pr create --draft --repo alanjose10/ledge`
- Ask the owner before the app that runs is replaced. Then the owner does the checklist on the Edge.
- Record each departure from this plan in `docs/ledge/plans/page-slide-m1-deviations.md`.
