# Page Change with the Mouse — Deviations Log

Plan: `mouse-page-swipe.md`. Spec: `../specs/mouse-page-swipe.md`.

- 2026-12-14: `TouchEventNumbers.base` is `1 << 30`, not `1 << 40`. An event number can go through a 32-bit field.
- 2026-12-14: Each window has its own `PointerPagerHost` and pager. The spec says one shared pager. A drag cannot cross two windows, so the result is the same.
- 2026-12-14: Scroll rules that the plan left open:
  - Each phase-less event updates the time for the 0.3 s gap, also a vertical one.
  - A `changed` event with no open gesture starts a gesture, so a lost `began` still gives one page.
  - A vertical momentum event passes. A horizontal momentum event drops.
- 2026-12-14: The interactive checks of Task 3 (drag, wheel, trackpad, touch) go to the owner. A subagent cannot move the real mouse.
- 2026-12-14: Final review changes to spec §5.1:
  - A mouse press that stays still for `TouchTuning.holdSeconds` does not swipe, as touch does. Without this, a hold action and a page change can both occur.
  - The pager drops drag events inside the slop, also on a web tile. Without this, WebKit starts a text selection or an image drag before the swipe.
  - A wheel with line deltas changes the page at the first horizontal step. macOS gives a slow wheel step as a fraction of a line.
