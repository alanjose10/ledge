# Ledge: Sideways Scroll in Web Tiles — Design

Status: approved for build on 2026-12-14. Branch `alan/side-scroll`. Issue #29.

## 1. Intent

The owner wants to scroll sideways inside a web tile, for example the rows of YouTube.
Now a sideways touch swipe, mouse drag, wheel scroll or trackpad scroll on a web tile changes the page.
The page change on web tiles came from the mouse page swipe (PR #13). Touch always changed the page.

## 2. Approaches

- **A per-tile switch `sideScroll` (chosen by the owner).** The owner sets it on the tiles that need it.
  It is simple and predictable. It does not depend on how a site builds its rows.
- **Ask the page.** A JavaScript check at the start of each gesture finds whether the content under the point
  can scroll sideways. Rejected: a round trip at each gesture, and it can fail on sites such as YouTube.

## 3. Design

### 3.1 Config

- `core.web` gets the field `sideScroll`, a Bool. The default is `false`.
- A wrong type gives a config error, as for the other Bool fields of `core.web`.

### 3.2 Targets

- A side-scroll target is a web tile with `sideScroll: true` and no problem, on the current page.
- LedgeCore gets a test for each point: inside, outside, other page, tile with a problem, `sideScroll: false`.
  It works as `DragTargets` (`Sources/LedgeCore/Slider.swift`) does for sliders.
- The decision is made one time, at the start of each gesture. A gesture that leaves the tile keeps the decision.

### 3.3 Touch

- On a side-scroll target, the axis is locked at the first move past the slop, as now.
- A vertical drag scrolls as now.
- A horizontal drag scrolls the web page sideways: began, changed and ended phases, then momentum, with the
  same curve and the same rules as the vertical scroll. It never gives a page change.
- A tap and a hold on the tile do not change.
- "Touch Other Apps" does not change. It has no side-scroll targets.

### 3.4 Mouse and trackpad

- A mouse drag that starts on a side-scroll target goes to the web page and never changes the page.
- A horizontal wheel or trackpad scroll that starts over a side-scroll target goes to the web page,
  with its momentum events. It never changes the page.
- A horizontal scroll that starts outside a side-scroll target changes the page as now, also if it moves
  over the tile later.

### 3.5 Other parts

- The README gets the field, the behavior and checklist items for touch, mouse drag, wheel and trackpad.
- Sliders, the Open Web Tile window and typing mode do not change.

## 4. Non-goals

- No change of the page from a gesture on a side-scroll tile.
- No free two-axis touch scroll. The axis lock stays.

## 5. Decision log

- 2026-12-14: The owner chose the per-tile switch over the page check.
- 2026-12-14: Builder calls: a mouse drag on the tile goes to the page (browser behavior); the decision is
  made at the gesture start.
