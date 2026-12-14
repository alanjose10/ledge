# Page Slide M1 — Deviations Log

Departures of the build from `page-slide-m1.md`. The spec is `docs/ledge/specs/page-slide.md` §4.

## 2026-12-14

- **Task 1: `PageSlide.direction` has no page-count parameter.**
  The spec gives the page count to the direction function. The count is not necessary.
  `.next` and `.previous` give the direction, and the wrap needs no count.

- **Task 4: the grid draws `slide.current`, not `model.pageIndex`.**
  The plan said "The current page is always `model.pageIndex`". That is not correct.
  SwiftUI evaluates `body` with the new `pageIndex` before the `onChange` action starts the slide.
  In that update, the old page was not in the slide yet. Its widgets that are not kept left the `ForEach`, and its web tile hid for one update.
  Now the grid draws `slide.current`. It uses `model.pageIndex` only when `slide.current` is out of range.
  Do not change the grid back to `model.pageIndex`.

- **Task 4: `GridView.init` sets the slide from `model.pageIndex`.**
  `.onAppear` changes the slide only when `slide.current` differs from `model.pageIndex`.
  It uses `change(to:direction: nil)`, so the token always increases. A token that goes back to 0 can let an old completion end a new slide.

- **Task 4: a layout reload calls `slide.end(token:)` before `change(to:direction: nil)`.**
  `change(to:)` does nothing when the page index stays the same. Without `end`, the old page stays in a slide after a reload.

- **Task 4: `endSlide` ignores an old token.**
  The plan did not say this. Without the guard, a late completion of an earlier slide stopped a second slide, and the page jumped.

- **Task 4: `startSlide` stops when `change` did nothing.**
  Thus no empty animation starts, and its completion cannot end a slide in progress.

- **Task 5: two more checklist items.**
  "A web tile does not show outside the canvas during a slide" and "The text of a tile moves together with its tile background during a slide".
  A snapshot 100 ms into a slide showed the text of a tile at its end position. This can be an artifact of the snapshot.
  The final review added two more items: input on a web tile of the old page, and a blank web tile at the slide start.

## 2026-12-14, after the test on the Edge

- **`GridView`: each tile has `.geometryGroup()`.**
  The owner saw that the tiles moved, but their content did not.
  SwiftUI applies the animated offset to each small view. A view that appears or changes during the slide gets no animation and goes to its end position.
  `.geometryGroup()` makes each tile move as one unit.

- **`GridView`: each widget is in a `ZStack`.**
  The owner saw that the usage tile did not slide. Its body is a `Group` with the tile modifiers on it.
  When its data arrived during the slide, SwiftUI made the whole tile again, and the new tile did not join the slide.
  The `ZStack` makes each widget one view. The now playing, progress, status list, timer and weather widgets use the same `Group` form.

- **`SnapshotTests.drawSlide`.**
  It writes frames at 40, 90 and 140 ms of a slide, with a text tile and a usage tile on the new page.
  Without the two fixes, the images show each fault.
