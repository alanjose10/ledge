# Ledge: Page Change with the Mouse — Design

Status: Approved by the owner on 2026-12-14. Not built.
Items that the lead decided without the owner have the mark **[call]**.

## 1. Intent

Today only a touch swipe on the Edge changes the page.
The owner also wants to change the page from the mouse:

- a horizontal drag with the mouse on the dashboard,
- a horizontal scroll from the thumb wheel of a Logitech MX Master 3S.

This is a quality-of-life change. It helps when the hand is on the mouse and not on the Edge.

## 2. Goals, non-goals, anti-goals

### Goals

- A horizontal mouse drag of at least 120 points × `unit` changes the page. The rule is the same as the touch swipe.
- One horizontal scroll gesture changes the page one time.
- A two-finger swipe on a trackpad also changes the page. This comes free, because it sends the same scroll events.
- The feature works in `DashboardPanel` and in `SimulatorWindow`.
- After each page change, a pill shows how many pages there are and which page shows (§7).

### Non-goals

- A setting to turn the feature off.
- Sideways scroll in web tiles. The owner parked it on 2026-12-12 (M7 handoff).
- The feature in the "Open Web Tile" window (`EditKeysWindow`).
- A pill that follows the finger while a swipe is in progress.

### Anti-goals

The design fails when one of these occurs:

- A drag that changes the page also fires a button or a link.
- One touch swipe changes two pages.
- One thumb-wheel move or one trackpad swipe changes more than one page.
- The dashboard takes keyboard focus. The feature reads mouse events only.
- A drag on a slider changes the page.
- The pill blocks a tap, a drag or a scroll to the widget below it.

## 3. Rules (decided by the owner)

- A mouse drag changes the page everywhere on the page, also on a web tile. The one exception is a slider.
- On a web tile, a horizontal drag replaces text selection. A horizontal scroll changes the page and does not scroll the web page.

## 4. Approaches

1. **Override `sendEvent(_:)` in the dashboard windows. Picked.**
   The window sees each event before the hit test, also the events for WebKit subviews.
   It can keep a horizontal drag away from a web page, and it does not touch the other windows.
2. **An app-wide local event monitor**, as `WebWidget` uses. It can do the same,
   but it must filter by window, and the order of the monitors becomes important.
3. **A SwiftUI `DragGesture` on the grid.** Rejected. A web tile takes the mouse drag before SwiftUI sees it.
   SwiftUI on macOS 15 has no hook for a horizontal wheel scroll.

## 5. Design

### 5.1 `PointerPager` in `LedgeCore`

A pure state machine. It gets mouse and scroll samples with a time, and it gives a decision for each event:
pass the event, drop the event, or change the page and cancel the press.
The shell injects the time. The pager never reads the clock.

**Mouse drag:**

- At mouse-down on a slider (`DragTargets.contains`), the pager passes the full drag.
- Up to the slop (`TouchTuning.slop` × `unit`), each event passes.
- Past the slop, the pager decides the axis with `TouchTuning.axisRatio`, as `TouchInterpreter` does.
  - Vertical: the rest of the drag passes.
  - Horizontal: the pager cancels the press, and drops the rest of the drag.
- At mouse-up of a horizontal drag, a distance of at least `TouchTuning.swipeDistance` × `unit` changes the page.
  A shorter drag changes nothing.
- The direction is the same as touch: a drag to the left shows the next page.
- Cancel the press in the same way as `PanelTouchSink` does for `.cancelPress`: a mouse-up far outside each widget.

**Horizontal scroll:**

- A scroll event is horizontal when `|dx| ≥ axisRatio × |dy|`. A vertical scroll passes.
- The pager drops each horizontal scroll event, also momentum events.
- One gesture changes the page at most one time:
  - With a gesture phase (trackpad, smooth wheel): the gesture runs from `began` to `ended`. Momentum events do nothing.
  - With no phase (a plain wheel): a pause of 0.3 s ends the gesture. **[call]**
- The page changes when the sum of `dx` in the gesture passes a limit:
  - precise deltas: 60 points **[call]**,
  - line deltas: one step **[call]**.
  The builder can tune these values on the hardware. Record changes in the deviations log.
- Direction: the content moves with the fingers. With natural scroll, a two-finger move to the left shows the next page.
  Use the `scrollingDeltaX` sign that AppKit gives after the system setting. **[call]**

### 5.2 Shell

- `DashboardPanel` and `SimulatorWindow` override `sendEvent(_:)`. They send each mouse and scroll event to one shared pager.
- The page change goes through `PageSwitching.switchPage`, as touch does.
- Touch posts its own mouse events into the panel (`PanelTouchSink`). The pager must ignore these events.
  Otherwise a touch swipe can change two pages. The builder selects how to mark or detect them.
- Log each page change from the mouse at info level in the `touch` category, with a fixed text.

## 6. Tests

- `PointerPager` tests in `LedgeCoreTests`: the boundaries of the slop and the swipe distance,
  the axis ratio, a drag that starts on a slider, both directions, and scaled `unit`.
- Scroll tests: one gesture gives one page, momentum gives no page,
  a plain wheel burst with and without a 0.3 s pause, and a vertical scroll that passes.
- Manual panel checklist items in the README: the mouse drag, the MX Master 3S thumb wheel,
  a trackpad swipe, a drag on a button and on a web tile, a drag on a slider, and a touch swipe that changes one page only.

## 7. Page indicator

The owner wants to see how many pages there are, and which page shows, after a page change.

- **What:** a pill at the bottom center of the canvas, over the widgets. It has one dot for each page, with the current page filled, and the page name next to the dots.
- **When:** at each page change from each source (touch, mouse, wheel, `ledgectl page`, an action, the menu). It shows for 1.5 s, then fades out. A new page change during that time starts the 1.5 s again.
- **Not shown:** with one page or no layout, and at the start of the app.
- **Input:** the pill takes no taps, drags or scrolls. Each event goes to the widget below it. It never takes the focus.
- **Look:** `WidgetTheme.tileColor` for the pill, `primary` for the current dot and the name, `tertiary` for the other dots, `secondary` for the page count. Each size scales by `metrics.unit`.
- **Many pages [call]:** up to 10 pages show dots. More pages show the text "3 / 12" in place of the dots.
- **Untrusted name [call]:** the layout gives the page name. Cut it with `BoundedText.cut` to 40 characters.
- **Where:** in `GridView`, so the panel and the simulator both show it. The rules (shown or not, dots or count, the cut name, the 1.5 s value) are pure logic in `LedgeCore`.

## 8. Left to the builder

- How to mark or detect the mouse events that touch posts.
- The final scroll limits, after a check on the hardware.
- The README text for the new input.

## Decision log

- 2026-12-14: The owner approved the page change by mouse drag and horizontal scroll, everywhere except on sliders, with approach 1.
- 2026-12-14: The owner approved a page indicator pill with dots and the page name, 1.5 s at each page change, in the same branch (§7).
