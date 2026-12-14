# Ledge: Page Slide — Design

Status: M1 built and merged (PR #14, 2026-12-14). M2 is deferred to `design.md` §14.1.

## 1. Intent

The owner wants a page change that moves like the iOS home screen.
The old page slides out, and the new page slides in beside it.

## 2. Milestones (decided by the owner)

- **M1: animated slide.** After the page changes, the old page slides out and the new page slides in, in about 0.3 s.
  The direction agrees with the swipe. It applies to each source: touch, mouse, wheel, trackpad, `ledgectl page`, actions and the menu.
- **M2: interactive slide.** The pages follow the finger, the mouse or the trackpad during the gesture.
  At the release, the page goes on or springs back, by distance and speed.
  The wheel, `ledgectl`, actions and the menu keep the M1 slide, because they have no gesture to follow.
- M1 comes first, on its own branch. PR #13 merged on 2026-12-14. The owner tests M1 on the Edge, then decides about M2.

## 3. Facts from the code (2026-12-14)

- `GridView` (`Sources/LedgeWidgets/GridView.swift`) draws one flat `ForEach` keyed by `widget.viewIdentity`.
  A page change only flips `shown` (opacity and hit testing). A kept view, for example a loaded web tile, is never rebuilt.
- `Layout.renderedWidgets(pageIndex:keepsLoaded:)` (`Sources/LedgeCore/RenderedWidget.swift`) gives the current page and the kept widgets of other pages.
  It removes each other widget of the old page at the page change.
- `GridView` draws the empty cells of the current page in a second `ForEach`, keyed by `GridFrame`.
  The old page and the new page can have empty cells with the same frame.
- A move of a widget into a different parent container changes its SwiftUI identity, and a web tile then reloads.
  A horizontal offset on each widget, in the same `ForEach`, keeps the identity.
- `shown` also goes into the environment value `tileIsShown`. A web tile sets `isHidden` on its `NSView` from it (`LiveWebTiles.swift`).
  WebKit treats a hidden web view as a background tab.
- `DashboardModel.switchPage` (`Sources/LedgeWidgets/DashboardModel.swift`) wraps: next from the last page goes to the first page.
  `DashboardModel.apply(layout:error:)` can also change `pageIndex`, at a layout reload.
- The sources give these targets: a touch swipe and the pointer pager give `.next` or `.previous`.
  The menu gives `.index`. `ledgectl page` and actions can give each of the four `PageTarget` cases.
- `TouchInterpreter` (`Sources/LedgeCore/TouchInterpreter.swift`) and `PointerPager` (`Sources/LedgeCore/PointerPager.swift`, PR #13)
  decide a swipe only at the release. They send no progress during the gesture. M2 must change this.
- A web tile on the next page that is not kept loaded starts to load when M2 draws that page during a drag.
- The page pill of PR #13 (`PageIndicatorView`) shows at each page change. It must stay above the sliding pages.

## 4. M1 design

### 4.1 What the owner sees

- At a page change, the old page moves out and the new page moves in. The two pages touch, as on the iOS home screen.
- The motion is a spring with no bounce and a duration of 0.3 s (SwiftUI `.spring(duration: 0.3, bounce: 0)`).
- The direction:
  - `.next`: the new page comes in from the right, and the old page goes out to the left.
    This is also true for the wrap from the last page to the first page (owner decision).
  - `.previous`: the opposite. This is also true for the wrap from the first page to the last page.
  - `.index` and `.name` use the page order. A higher index comes in from the right.
- A page change from a layout reload does not slide. The page changes at once, as today.
- With "Reduce motion" on in macOS, no page change slides. The page changes at once, as today (designer call).
- The page pill stays above the two pages, in the same position. It does not slide.
- The slide is clipped to the canvas. No tile shows in the black bars outside the canvas.
- Touch during a slide (designer call):
  - The new page takes taps and swipes at once.
  - The old page takes no input.
- A second page change during a slide. The direction of the new change always wins (owner decision):
  - The page that came in becomes the old page. It goes out from its present position, in the new direction.
  - The new page comes in from the edge that the new direction gives: the right for forward, the left for backward.
  - If the new page is on that side now, it comes in from its present position.
    Example: a forward slide A→B, then `.previous` back to A. A is on the left, so A comes back from where it is.
  - If the new page is on the other side now, it goes away at once and comes in from the correct edge.
    Example: two pages A and B, two fast `.next` swipes. The strip of A at the left edge goes away, and A comes in from the right.
  - Each other page in the slide goes away at once.
  - SwiftUI keeps the speed of each view that continues its motion.

### 4.2 Approaches

- **A. Offsets in the one `ForEach` (selected by the owner).**
  A pure `LedgeCore` function gives each page a role and an x offset. `GridView` animates the offsets and clips to the canvas.
  No widget changes its parent, so a web tile does not reload. Tests can reach the logic. M2 sets the same offsets from the drag.
- **B. A Core Animation push on the panel layer.** About 20 lines in the shell, but the pill slides with the pages.
  No test can reach it, and M2 cannot use it. Not selected.
- **C. A page container with `.transition(.move)`.** Each widget gets a new parent, so web tiles reload. Not possible.

### 4.3 Structure

- **`LedgeCore`: the direction.** A pure function gives the slide direction from the old index, the new index, the target and the page count.
  The direction is forward, backward or none. A layout reload gives none.
- **`LedgeCore`: the slide state.** A pure value type holds the pages in a slide and their offsets, in canvas widths.
  - The new page has the offset 0. The old page has −1 (forward) or +1 (backward).
  - A page that is not in the slide has no offset and does not show.
  - The start offset of the new page is +1 (forward) or −1 (backward).
    The exception is a page in the slide now, on the side of that edge: it starts from its present position, with no reset.
  - An event "slide ended" removes the old page from the state.
  - The rules of §4.1 for a second change are in this type, and tests reach them.
- **`LedgeCore`: the rendered widgets.** `renderedWidgets` gets a role for each widget: on the new page, on the old page, or hidden.
  A widget of the old page stays in the list until the slide ends, also when its type is not kept loaded.
  A kept web tile on the new page or the old page has `tileIsShown` true for the whole slide.
- **`DashboardModel`.** Each change of `pageIndex` also records the direction. `switchPage` gives it from its target.
  `apply(layout:error:)` gives none.
- **`GridView`.** It holds the slide state. At a page change with a direction, it does two steps:
  1. It puts the new page at its start offset, with no animation. This step also moves a page that must jump to the other edge (§4.1).
  2. In the next view update, it animates all offsets to their end values, with the spring.
  At the end of the animation (`withAnimation` completion), it sends "slide ended".
  Each widget and each empty cell gets `.offset(x: offset × canvas width)`. The content is clipped to the canvas rectangle.
  The pill overlay stays outside the clip and keeps its place.
- **Empty cells.** They move with their page. Their `ForEach` key holds the page index and the frame, so the two pages do not collide.

### 4.4 Tests

- Direction: each `PageTarget` case, the two wraps, a two-page layout, a one-page layout, and a reload.
- Slide state: a single slide, a slide end, a second change forward, a reversed second change, and a third change during a slide.
- Rendered widgets: a widget of the old page that is not kept stays in the list during the slide, and leaves at the slide end.
  A kept web tile shows on the new page and on the old page during the slide.
- `DashboardModel`: `switchPage` records the direction of each target. `apply` records none.
- The motion itself, the clip and the pill position are for the manual checklist and the snapshot tests.

### 4.5 README and checklist

- README: a page change slides. "Reduce motion" turns the slide off. Nothing new leaves the Mac. No new config field.
- Manual panel checklist items:
  - Each source slides in the correct direction: touch, mouse, wheel, trackpad, `ledgectl page`, an action and the menu.
  - The two wraps slide on.
  - Music in a kept web tile does not stop during a slide.
  - Three fast swipes give a smooth motion and end on the correct page. On two pages, the second swipe moves in the swipe direction.
  - The pill stays above the pages and does not move.
  - No tile shows outside the canvas during a slide.
  - With "Reduce motion" on, the page changes at once.

### 4.6 Risks and calls left to the builder

- An `NSView` in a SwiftUI view (the web tiles) can ignore a SwiftUI clip. If a web tile shows in the black bars, find a different clip.
  On the Edge, the canvas fills almost all of the screen, so the bars are thin.
- A hidden web view that shows again can be blank for one frame. If this shows on the Edge, record it in the deviations log.
- The builder can add a snapshot of a slide at a fixed offset, through an environment variable in `SnapshotTests`.
- The names of the new types and the file layout.
- How "slide ended" knows its slide, when a second change retargets the animation (for example, a token for each slide).
- When typing mode ends for a web tile on the old page: at the start or at the end of the slide.
- A layout reload during a slide. The reload gives no direction, so the simplest rule ends the slide at once.
- A fallback if the animation completion does not come, for example while the panel is not on screen.

## 5. Open decisions

- M2: a rubber-band stop at the first and last page, or a wrap-around during the drag.
- M2: the distance and speed limits for the release, and how they replace the 120 pt rule.

## Decision log

- 2026-12-14: The owner selected two milestones: M1 animated slide first, M2 interactive slide after a test of M1.
- 2026-12-14: M1: the wrap slides on. `.next` from the last page comes in from the right, as each other `.next`.
- 2026-12-14: M1: the owner accepted the proposed calls: a 0.3 s spring with no bounce, page order for `.index` and `.name`, and no slide at a layout reload.
- 2026-12-14: M1: the owner selected approach A, offsets in the one `ForEach`.
- 2026-12-14: M1: in a second change during a slide, the direction of the new change wins. A page on the wrong side jumps to the correct edge.
- 2026-12-14: The owner approved the M1 design.
- 2026-12-14: M1 built on `alan/page-slide`, draft PR #14. The owner tested it on the Edge. Departures are in `plans/page-slide-m1-deviations.md`.
- 2026-12-14: PR #14 merged. The owner deferred M2 as a later improvement (`design.md` §14.1).
