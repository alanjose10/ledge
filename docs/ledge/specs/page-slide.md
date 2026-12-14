# Ledge: Page Slide — Design

Status: Not designed. This file holds the direction that the owner gave on 2026-12-14, and the facts found in the code.
Do the full design with the owner before a plan.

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
- A move of a widget into a different parent container changes its SwiftUI identity, and a web tile then reloads.
  A horizontal offset on each widget, in the same `ForEach`, keeps the identity.
- `DashboardModel.switchPage` (`Sources/LedgeWidgets/DashboardModel.swift`) wraps: next from the last page goes to the first page.
- `TouchInterpreter` (`Sources/LedgeCore/TouchInterpreter.swift`) and `PointerPager` (`Sources/LedgeCore/PointerPager.swift`, PR #13)
  decide a swipe only at the release. They send no progress during the gesture. M2 must change this.
- A web tile on the next page that is not kept loaded starts to load when M2 draws that page during a drag.
- The page pill of PR #13 (`PageIndicatorView`) shows at each page change. It must stay above the sliding pages.

## 4. Open decisions

- M1: the slide time and curve. What a wrap from the last page to the first does (slide on, or slide back).
- M1: the slide direction for a source with no direction, for example `ledgectl page Work`.
- M2: a rubber-band stop at the first and last page, or a wrap-around during the drag.
- M2: the distance and speed limits for the release, and how they replace the 120 pt rule.

## Decision log

- 2026-12-14: The owner selected two milestones: M1 animated slide first, M2 interactive slide after a test of M1.
